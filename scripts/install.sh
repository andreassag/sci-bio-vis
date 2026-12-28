#!/usr/bin/env bash
# Self-contained installer for sci-bio-vis ("Scientific biology visualization")
# Configures Inkscape MCP + BioCartoon MCP + Antigravity plugin bundle.
# Supports Linux and macOS (Bash 3.2+). Extensible to future MCP clients.
set -euo pipefail

# ---------------------------------------------------------------------------
# Constants & defaults
# ---------------------------------------------------------------------------
readonly DEFAULT_CLIENT="antigravity"
readonly SUPPORTED_CLIENTS="antigravity"
readonly DEFAULT_REPO="andreassag/sci-bio-vis"
readonly DEFAULT_REF="main"
readonly DEFAULT_PLUGIN_NAME="sci-bio-vis"
readonly DEFAULT_NATIVE_METHOD="uvx"
readonly DEFAULT_INKSCAPE_NAME="inkscape-mcp"
readonly DEFAULT_BIOCARTOON_NAME="biocartoon-mcp"
readonly DEFAULT_INKSCAPE_GHCR="ghcr.io/andreassag/inkscape-mcp:latest"
readonly FALLBACK_INKSCAPE_DOCKERHUB="andreassag/inkscape-mcp:latest"
readonly DEFAULT_BIOCARTOON_GHCR="ghcr.io/andreassag/biocartoon-mcp:latest"
readonly FALLBACK_BIOCARTOON_DOCKERHUB="andreassag/biocartoon-mcp:latest"
readonly HOSTED_BIOCARTOON_URL="https://mcp.biocartoon.com/mcp"
readonly DEFAULT_BIOCARTOON_PORT="8080"
readonly MACOS_INKSCAPE_BIN="/Applications/Inkscape.app/Contents/MacOS/inkscape"

# ---------------------------------------------------------------------------
# Option state (seedable via SCI_BIO_VIS_* or legacy INKSCAPE_MCP_* env vars)
# ---------------------------------------------------------------------------
MODE="${SCI_BIO_VIS_MODE:-${INKSCAPE_MCP_MODE:-}}"
INKSCAPE_MODE="${SCI_BIO_VIS_INKSCAPE:-}"
BIOCARTOON_MODE="${SCI_BIO_VIS_BIOCARTOON:-}"
SKIP_PLUGIN="${SCI_BIO_VIS_SKIP_PLUGIN:-false}"

SCOPE="${SCI_BIO_VIS_SCOPE:-${INKSCAPE_MCP_SCOPE:-}}"
CLIENT="${SCI_BIO_VIS_CLIENT:-${INKSCAPE_MCP_CLIENT:-$DEFAULT_CLIENT}}"
NATIVE_METHOD="${SCI_BIO_VIS_NATIVE_METHOD:-${INKSCAPE_MCP_NATIVE_METHOD:-$DEFAULT_NATIVE_METHOD}}"
VENV_DIR="${SCI_BIO_VIS_VENV_DIR:-${INKSCAPE_MCP_VENV_DIR:-$HOME/.venvs/sci_bio_vis}}"
PROJECT_DIR="${SCI_BIO_VIS_PROJECT_DIR:-${INKSCAPE_MCP_PROJECT_DIR:-}}"
WORKSPACE_DIR="${SCI_BIO_VIS_WORKSPACE_DIR:-${INKSCAPE_MCP_WORKSPACE_DIR:-}}"
ASSET_CACHE_DIR="${SCI_BIO_VIS_ASSET_CACHE_DIR:-$HOME/.cache/sci-bio-vis/asset-cache}"
BIOCARTOON_PORT="${SCI_BIO_VIS_BIOCARTOON_PORT:-$DEFAULT_BIOCARTOON_PORT}"

INKSCAPE_IMAGE="${SCI_BIO_VIS_INKSCAPE_IMAGE:-${INKSCAPE_MCP_IMAGE:-$DEFAULT_INKSCAPE_GHCR}}"
INKSCAPE_IMAGE_CUSTOM=false
if [[ -n "${SCI_BIO_VIS_INKSCAPE_IMAGE:-}" || -n "${INKSCAPE_MCP_IMAGE:-}" ]]; then
  INKSCAPE_IMAGE_CUSTOM=true
fi

BIOCARTOON_IMAGE="${SCI_BIO_VIS_BIOCARTOON_IMAGE:-$DEFAULT_BIOCARTOON_GHCR}"
BIOCARTOON_IMAGE_CUSTOM=false
if [[ -n "${SCI_BIO_VIS_BIOCARTOON_IMAGE:-}" ]]; then
  BIOCARTOON_IMAGE_CUSTOM=true
fi

SYNC_ASSETS="${SCI_BIO_VIS_SYNC_ASSETS:-false}"
SYNC_LIMIT="${SCI_BIO_VIS_SYNC_LIMIT:-}"
REPO="${SCI_BIO_VIS_REPO:-$DEFAULT_REPO}"
REF="${SCI_BIO_VIS_REF:-$DEFAULT_REF}"
SOURCE_DIR="${SCI_BIO_VIS_SOURCE_DIR:-}"

ASSUME_YES="${SCI_BIO_VIS_YES:-${INKSCAPE_MCP_YES:-false}}"
NO_INSTALL_DEPS="${SCI_BIO_VIS_NO_INSTALL_DEPS:-${INKSCAPE_MCP_NO_INSTALL_DEPS:-false}}"
DRY_RUN="${SCI_BIO_VIS_DRY_RUN:-${INKSCAPE_MCP_DRY_RUN:-false}}"
UNINSTALL=false
SKIP_VERIFY="${SCI_BIO_VIS_SKIP_VERIFY:-${INKSCAPE_MCP_SKIP_VERIFY:-false}}"
FORCE=false

# ---------------------------------------------------------------------------
# Logging & helpers
# ---------------------------------------------------------------------------
log_info()  { printf '[INFO] %s\n' "$*"; }
log_ok()    { printf '[OK]   %s\n' "$*"; }
log_warn()  { printf '[WARN] %s\n' "$*" >&2; }
log_error() { printf '[ERR]  %s\n' "$*" >&2; }
die()       { log_error "$*"; exit 1; }

to_lower() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

is_true() {
  case "$(to_lower "${1:-false}")" in
    1|true|yes|y|on) return 0 ;;
    *) return 1 ;;
  esac
}

expand_home() {
  local p="$1"
  # shellcheck disable=SC2088
  case "$p" in
    "~") printf '%s\n' "$HOME" ;;
    "~/"*) printf '%s/%s\n' "$HOME" "${p#~/}" ;;
    *) printf '%s\n' "$p" ;;
  esac
}

abs_path() {
  local p
  p="$(expand_home "$1")"
  if [[ -d "$p" ]]; then
    (cd "$p" && pwd)
    return 0
  fi
  local dir base
  dir="$(dirname "$p")"
  base="$(basename "$p")"
  if [[ -d "$dir" ]]; then
    printf '%s/%s\n' "$(cd "$dir" && pwd)" "$base"
  else
    case "$p" in
      /*) printf '%s\n' "$p" ;;
      *) printf '%s/%s\n' "$(pwd)" "$p" ;;
    esac
  fi
}

has_tty() {
  [[ -r /dev/tty && -w /dev/tty ]]
}

prompt_line() {
  local prompt_msg="$1"
  local default_val="${2:-}"
  local reply=""

  if has_tty; then
    if [[ -n "$default_val" ]]; then
      printf '%s [%s]: ' "$prompt_msg" "$default_val" >/dev/tty
    else
      printf '%s: ' "$prompt_msg" >/dev/tty
    fi
    IFS= read -r reply </dev/tty || reply=""
  elif [[ -t 0 ]]; then
    if [[ -n "$default_val" ]]; then
      printf '%s [%s]: ' "$prompt_msg" "$default_val" >&2
    else
      printf '%s: ' "$prompt_msg" >&2
    fi
    IFS= read -r reply || reply=""
  else
    die "Interactive prompt required ('$prompt_msg') but no terminal is available. Pass explicit flags or --yes."
  fi

  if [[ -z "$reply" ]]; then
    printf '%s' "$default_val"
  else
    printf '%s' "$reply"
  fi
}

prompt_confirm() {
  local prompt_msg="$1"
  local default_ans="${2:-y}"
  local hint="[Y/n]"
  if [[ "$(to_lower "$default_ans")" == "n" ]]; then
    hint="[y/N]"
  fi

  local reply
  reply="$(prompt_line "$prompt_msg $hint" "$default_ans")"
  case "$(to_lower "$reply")" in
    y|yes) return 0 ;;
    *) return 1 ;;
  esac
}

prompt_choice() {
  local header="$1"
  shift
  local default_idx="$1"
  shift
  local options=("$@")

  local i=1
  if has_tty; then
    printf '\n%s\n' "$header" >/dev/tty
    for opt in "${options[@]}"; do
      printf '  %d) %s\n' "$i" "$opt" >/dev/tty
      i=$((i + 1))
    done
  elif [[ -t 0 ]]; then
    printf '\n%s\n' "$header" >&2
    for opt in "${options[@]}"; do
      printf '  %d) %s\n' "$i" "$opt" >&2
      i=$((i + 1))
    done
  else
    die "Interactive selection required ('$header') but no terminal is available. Pass explicit flags or --yes."
  fi

  local reply
  while true; do
    reply="$(prompt_line "Select option" "$default_idx")"
    if [[ "$reply" =~ ^[0-9]+$ ]] && (( reply >= 1 && reply <= ${#options[@]} )); then
      printf '%s' "$reply"
      return 0
    fi
    log_warn "Please enter a number between 1 and ${#options[@]}."
  done
}

# ---------------------------------------------------------------------------
# Usage
# ---------------------------------------------------------------------------
show_help() {
  cat <<'EOF'
Scientific Biology Visualization (sci-bio-vis) Installer (Linux & macOS)

Usage:
  install.sh [OPTIONS]
  curl -fsSL https://raw.githubusercontent.com/andreassag/sci-bio-vis/main/scripts/install.sh | bash
  curl -fsSL https://raw.githubusercontent.com/andreassag/sci-bio-vis/main/scripts/install.sh | bash -s -- [OPTIONS]

Options:
  --mode <native|hybrid|container>
                                 Preset mode:
                                   native    = Inkscape native + BioCartoon native (default with --yes)
                                   hybrid    = Inkscape native + BioCartoon container (recommended interactive)
                                   container = Both Inkscape & BioCartoon in Docker Compose
  --inkscape <native|container|skip>
                                 Override Inkscape MCP mode
  --biocartoon <container|native|hosted|skip>
                                 Override BioCartoon MCP mode
  --skip-plugin                  Skip installing the sci-bio-vis Antigravity plugin
  --scope <global|project>       Config scope: global user config or project-local
  --client <name>                Target MCP client (default: antigravity)
  --native-method <uvx|venv>     Native Python runner (default: uvx)
  --venv-dir <path>              Venv location for --native-method venv (default: ~/.venvs/sci_bio_vis)
  --project-dir <path>           Project root for --scope project (default: cwd)
  --workspace-dir <path>         Host dir mounted to /workspace in container mode
                                 (project: project root; global: ~/sci-bio-vis-workspace)
  --asset-cache-dir <path>       Shared BioCartoon SVG cache (default: ~/.cache/sci-bio-vis/asset-cache)
  --biocartoon-port <port>       Localhost port for BioCartoon HTTP MCP (default: 8080)
  --inkscape-image, --image <ref>
                                 Inkscape container image (default: ghcr.io/andreassag/inkscape-mcp:latest)
  --biocartoon-image <ref>       BioCartoon container image (default: ghcr.io/andreassag/biocartoon-mcp:latest)
  --sync-assets                  Opt-in: run biocartoon-sync to mirror SVGs into asset-cache
  --sync-limit <N>               Optional --limit N for biocartoon-sync warmup
  --repo <owner/repo>            GitHub repository for plugin archive (default: andreassag/sci-bio-vis)
  --ref <branch|tag>             Git ref for plugin archive (default: main)
  --source-dir <path>            Install plugin/ from a local repo directory instead of downloading
  -y, --yes                      Non-interactive: accept defaults & install native deps
  --no-install-deps              Check prerequisites only; never run package managers
  --dry-run                      Preview planned changes without writing files
  --uninstall                    Remove MCP entries, plugin, and compose dir (never deletes workspace/cache)
  --skip-verify                  Skip post-install pull / --help / HTTP verification
  --force                        Overwrite existing entries without prompting
  -h, --help                     Show this help message and exit
EOF
}

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
require_arg() {
  if [[ $# -lt 2 || -z "${2:-}" ]]; then
    die "Option '$1' requires a value."
  fi
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --mode) require_arg "$1" "${2:-}"; MODE="$(to_lower "$2")"; shift 2 ;;
      --mode=*) MODE="$(to_lower "${1#*=}")"; shift ;;
      --inkscape) require_arg "$1" "${2:-}"; INKSCAPE_MODE="$(to_lower "$2")"; shift 2 ;;
      --inkscape=*) INKSCAPE_MODE="$(to_lower "${1#*=}")"; shift ;;
      --biocartoon) require_arg "$1" "${2:-}"; BIOCARTOON_MODE="$(to_lower "$2")"; shift 2 ;;
      --biocartoon=*) BIOCARTOON_MODE="$(to_lower "${1#*=}")"; shift ;;
      --skip-plugin) SKIP_PLUGIN=true; shift ;;
      --scope) require_arg "$1" "${2:-}"; SCOPE="$(to_lower "$2")"; shift 2 ;;
      --scope=*) SCOPE="$(to_lower "${1#*=}")"; shift ;;
      --client) require_arg "$1" "${2:-}"; CLIENT="$(to_lower "$2")"; shift 2 ;;
      --client=*) CLIENT="$(to_lower "${1#*=}")"; shift ;;
      --native-method) require_arg "$1" "${2:-}"; NATIVE_METHOD="$(to_lower "$2")"; shift 2 ;;
      --native-method=*) NATIVE_METHOD="$(to_lower "${1#*=}")"; shift ;;
      --venv-dir) require_arg "$1" "${2:-}"; VENV_DIR="$2"; shift 2 ;;
      --venv-dir=*) VENV_DIR="${1#*=}"; shift ;;
      --project-dir) require_arg "$1" "${2:-}"; PROJECT_DIR="$2"; shift 2 ;;
      --project-dir=*) PROJECT_DIR="${1#*=}"; shift ;;
      --workspace-dir) require_arg "$1" "${2:-}"; WORKSPACE_DIR="$2"; shift 2 ;;
      --workspace-dir=*) WORKSPACE_DIR="${1#*=}"; shift ;;
      --asset-cache-dir) require_arg "$1" "${2:-}"; ASSET_CACHE_DIR="$2"; shift 2 ;;
      --asset-cache-dir=*) ASSET_CACHE_DIR="${1#*=}"; shift ;;
      --biocartoon-port) require_arg "$1" "${2:-}"; BIOCARTOON_PORT="$2"; shift 2 ;;
      --biocartoon-port=*) BIOCARTOON_PORT="${1#*=}"; shift ;;
      --inkscape-image|--image) require_arg "$1" "${2:-}"; INKSCAPE_IMAGE="$2"; INKSCAPE_IMAGE_CUSTOM=true; shift 2 ;;
      --inkscape-image=*|--image=*) INKSCAPE_IMAGE="${1#*=}"; INKSCAPE_IMAGE_CUSTOM=true; shift ;;
      --biocartoon-image) require_arg "$1" "${2:-}"; BIOCARTOON_IMAGE="$2"; BIOCARTOON_IMAGE_CUSTOM=true; shift 2 ;;
      --biocartoon-image=*) BIOCARTOON_IMAGE="${1#*=}"; BIOCARTOON_IMAGE_CUSTOM=true; shift ;;
      --sync-assets) SYNC_ASSETS=true; shift ;;
      --sync-limit) require_arg "$1" "${2:-}"; SYNC_LIMIT="$2"; shift 2 ;;
      --sync-limit=*) SYNC_LIMIT="${1#*=}"; shift ;;
      --repo) require_arg "$1" "${2:-}"; REPO="$2"; shift 2 ;;
      --repo=*) REPO="${1#*=}"; shift ;;
      --ref) require_arg "$1" "${2:-}"; REF="$2"; shift 2 ;;
      --ref=*) REF="${1#*=}"; shift ;;
      --source-dir) require_arg "$1" "${2:-}"; SOURCE_DIR="$2"; shift 2 ;;
      --source-dir=*) SOURCE_DIR="${1#*=}"; shift ;;
      -y|--yes) ASSUME_YES=true; shift ;;
      --no-install-deps) NO_INSTALL_DEPS=true; shift ;;
      --dry-run) DRY_RUN=true; shift ;;
      --uninstall) UNINSTALL=true; shift ;;
      --skip-verify) SKIP_VERIFY=true; shift ;;
      --force) FORCE=true; shift ;;
      -h|--help) show_help; exit 0 ;;
      --) shift; break ;;
      *) die "Unknown option: $1 (use --help for usage)" ;;
    esac
  done
}

# ---------------------------------------------------------------------------
# Client adapter layer (extend here for future MCP clients)
# ---------------------------------------------------------------------------
validate_client() {
  local c="$1"
  local candidate
  for candidate in $SUPPORTED_CLIENTS; do
    if [[ "$c" == "$candidate" ]]; then
      return 0
    fi
  done
  die "Unsupported client '$c'. Supported clients: $SUPPORTED_CLIENTS"
}

client_config_path() {
  local c="$1"
  local scope="$2"
  local project_dir="$3"
  case "$c" in
    antigravity)
      if [[ "$scope" == "global" ]]; then
        printf '%s/.gemini/config/mcp_config.json\n' "$HOME"
      else
        printf '%s/.agents/mcp_config.json\n' "$project_dir"
      fi
      ;;
    *)
      die "No config path handler implemented for client '$c'."
      ;;
  esac
}

client_plugin_dir() {
  local c="$1"
  local scope="$2"
  local project_dir="$3"
  case "$c" in
    antigravity)
      if [[ "$scope" == "global" ]]; then
        printf '%s/.gemini/config/plugins/%s\n' "$HOME" "$DEFAULT_PLUGIN_NAME"
      else
        printf '%s/.agents/plugins/%s\n' "$project_dir" "$DEFAULT_PLUGIN_NAME"
      fi
      ;;
    *)
      printf ''
      ;;
  esac
}

client_post_install_notes() {
  local c="$1"
  local scope="$2"
  local cfg_path="$3"
  local plugin_dir="$4"
  case "$c" in
    antigravity)
      log_info "Antigravity MCP config : $cfg_path"
      if [[ -n "$plugin_dir" ]] && ! is_true "$SKIP_PLUGIN"; then
        log_info "Antigravity plugin     : $plugin_dir"
      fi
      log_info "Reload/restart Antigravity App, IDE, or run '/mcp' in Antigravity CLI to connect."
      if [[ "$scope" == "project" ]]; then
        log_info "Note: Workspace-level .agents/ requires Workspace Trust in Restricted Mode."
      fi
      ;;
  esac
}

# ---------------------------------------------------------------------------
# OS & tool detection
# ---------------------------------------------------------------------------
OS_TYPE=""
LINUX_DISTRO=""
LINUX_ID_LIKE=""

detect_os() {
  local uname_s
  uname_s="$(uname -s)"
  case "$uname_s" in
    Darwin) OS_TYPE="macos" ;;
    Linux)
      OS_TYPE="linux"
      if [[ -f /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        LINUX_DISTRO="$(to_lower "${ID:-}")"
        LINUX_ID_LIKE="$(to_lower "${ID_LIKE:-}")"
      fi
      ;;
    *)
      die "Unsupported operating system: $uname_s. Use scripts/install.ps1 on Windows."
      ;;
  esac
}

find_inkscape_bin() {
  if command -v inkscape >/dev/null 2>&1; then
    command -v inkscape
    return 0
  fi
  if [[ "$OS_TYPE" == "macos" && -x "$MACOS_INKSCAPE_BIN" ]]; then
    printf '%s\n' "$MACOS_INKSCAPE_BIN"
    return 0
  fi
  return 1
}

check_inkscape_version() {
  local bin="$1"
  local out ver major minor
  out="$("$bin" --version 2>/dev/null || true)"
  if [[ -z "$out" ]]; then
    log_warn "Could not determine Inkscape version from '$bin'."
    return 0
  fi
  ver="$(printf '%s\n' "$out" | grep -oE '[0-9]+\.[0-9]+' | head -n 1 || true)"
  if [[ -n "$ver" ]]; then
    major="${ver%%.*}"
    minor="${ver#*.}"
    if (( major < 1 || (major == 1 && minor < 4) )); then
      log_warn "Detected Inkscape $ver ($bin). Inkscape 1.4+ is recommended."
    else
      log_ok "Detected Inkscape $ver ($bin)"
    fi
  else
    log_ok "Detected Inkscape: $out"
  fi
}

find_uvx_bin() {
  if command -v uvx >/dev/null 2>&1; then
    command -v uvx
    return 0
  fi
  local candidate
  for candidate in "$HOME/.local/bin/uvx" "$HOME/.cargo/bin/uvx" "${CARGO_HOME:-$HOME/.cargo}/bin/uvx"; do
    if [[ -x "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

find_docker_bin() {
  if command -v docker >/dev/null 2>&1; then
    command -v docker
    return 0
  fi
  return 1
}

resolve_mcp_command() {
  local name="$1"
  local resolved="$2"
  if [[ "$SCOPE" == "project" ]]; then
    printf '%s\n' "$name"
    return 0
  fi
  printf '%s\n' "$resolved"
}

run_sudo() {
  if [[ "$(id -u)" -eq 0 ]]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    sudo "$@"
  else
    die "Root privileges required to run '$*', and 'sudo' is not installed."
  fi
}

should_install_deps() {
  local label="$1"
  if is_true "$NO_INSTALL_DEPS"; then
    return 1
  fi
  if is_true "$DRY_RUN"; then
    log_info "[dry-run] Would offer to install: $label"
    return 1
  fi
  if is_true "$ASSUME_YES"; then
    return 0
  fi
  prompt_confirm "Install $label now?" "y"
}

install_native_inkscape_deps() {
  local ink_bin=""
  ink_bin="$(find_inkscape_bin || true)"

  if [[ "$OS_TYPE" == "macos" ]]; then
    if [[ -z "$ink_bin" ]]; then
      log_warn "Inkscape was not found."
      if command -v brew >/dev/null 2>&1; then
        if should_install_deps "Inkscape via Homebrew (brew install --cask inkscape)"; then
          brew install --cask inkscape
        else
          log_info "Install manually with: brew install --cask inkscape"
        fi
      else
        log_info "Install Homebrew (https://brew.sh) and run: brew install --cask inkscape"
      fi
    else
      check_inkscape_version "$ink_bin"
    fi
    return 0
  fi

  if [[ -n "$ink_bin" ]]; then
    check_inkscape_version "$ink_bin"
    return 0
  fi

  case "$LINUX_DISTRO" in
    ubuntu)
      if should_install_deps "Inkscape 1.4+ and system dependencies via apt"; then
        run_sudo apt-get update
        run_sudo apt-get install -y --no-install-recommends software-properties-common
        run_sudo add-apt-repository -y ppa:inkscape.dev/stable
        run_sudo apt-get update
        run_sudo apt-get install -y --no-install-recommends \
          inkscape libcairo2-dev libgirepository-2.0-dev libgirepository1.0-dev \
          pkg-config python3-dev xclip wl-clipboard
      else
        log_info "Install manually: sudo add-apt-repository ppa:inkscape.dev/stable && sudo apt update && sudo apt install inkscape libcairo2-dev libgirepository-2.0-dev libgirepository1.0-dev pkg-config python3-dev xclip wl-clipboard"
      fi
      ;;
    debian)
      if should_install_deps "Inkscape and system dependencies via apt"; then
        run_sudo apt-get update
        run_sudo apt-get install -y --no-install-recommends \
          inkscape libcairo2-dev libgirepository1.0-dev pkg-config python3-dev xclip wl-clipboard
      else
        log_info "Install manually: sudo apt update && sudo apt install inkscape libcairo2-dev libgirepository1.0-dev pkg-config python3-dev xclip wl-clipboard"
      fi
      ;;
    fedora)
      if should_install_deps "Inkscape and system dependencies via dnf"; then
        run_sudo dnf install -y inkscape cairo-devel gobject-introspection-devel pkgconf-pkg-config python3-devel wl-clipboard xclip
      else
        log_info "Install manually: sudo dnf install inkscape cairo-devel gobject-introspection-devel pkgconf-pkg-config python3-devel wl-clipboard xclip"
      fi
      ;;
    arch|manjaro|endeavouros)
      if should_install_deps "Inkscape and system dependencies via pacman"; then
        run_sudo pacman -S --needed --noconfirm inkscape cairo gobject-introspection pkgconf python wl-clipboard xclip
      else
        log_info "Install manually: sudo pacman -S inkscape cairo gobject-introspection pkgconf python wl-clipboard xclip"
      fi
      ;;
    *)
      if [[ " $LINUX_ID_LIKE " == *" ubuntu "* ]]; then
        if should_install_deps "Inkscape 1.4+ and system dependencies via apt"; then
          run_sudo apt-get update
          run_sudo apt-get install -y --no-install-recommends software-properties-common
          run_sudo add-apt-repository -y ppa:inkscape.dev/stable
          run_sudo apt-get update
          run_sudo apt-get install -y --no-install-recommends \
            inkscape libcairo2-dev libgirepository-2.0-dev libgirepository1.0-dev \
            pkg-config python3-dev xclip wl-clipboard
        fi
      else
        log_warn "Inkscape is missing and automatic install is not configured for '$LINUX_DISTRO'."
      fi
      ;;
  esac
}

install_uv_if_needed() {
  local uvx_bin
  uvx_bin="$(find_uvx_bin || true)"
  if [[ -n "$uvx_bin" ]]; then
    log_ok "Found uvx: $uvx_bin"
    return 0
  fi

  log_warn "Astral uv / uvx was not found."
  if should_install_deps "Astral uv (curl -LsSf https://astral.sh/uv/install.sh | sh)"; then
    command -v curl >/dev/null 2>&1 || die "curl is required to install uv."
    curl -LsSf https://astral.sh/uv/install.sh | sh
    uvx_bin="$(find_uvx_bin || true)"
    [[ -n "$uvx_bin" ]] && log_ok "Installed uvx: $uvx_bin"
  else
    log_info "Install uv manually with: curl -LsSf https://astral.sh/uv/install.sh | sh"
  fi
}

VENV_PREPARED=false
setup_python_venv() {
  local packages="$1" # space-separated packages
  if [[ "$VENV_PREPARED" == "true" ]]; then
    if ! is_true "$DRY_RUN"; then
      # shellcheck disable=SC2086
      "$VENV_DIR/bin/pip" install $packages
    fi
    return 0
  fi

  local py_bin=""
  command -v python3 >/dev/null 2>&1 && py_bin="$(command -v python3)"
  [[ -n "$py_bin" ]] || die "python3 is required for --native-method venv."

  local py_ver py_major py_minor
  py_ver="$("$py_bin" -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')"
  py_major="${py_ver%%.*}"
  py_minor="${py_ver#*.}"
  if (( py_major < 3 || (py_major == 3 && py_minor < 10) )); then
    die "Python $py_ver found ($py_bin), but Python 3.10+ (3.12+ recommended) is required."
  fi

  if is_true "$DRY_RUN"; then
    log_info "[dry-run] Would create/update venv at '$VENV_DIR' with: $packages"
    VENV_PREPARED=true
    return 0
  fi

  mkdir -p "$(dirname "$VENV_DIR")"
  if [[ ! -d "$VENV_DIR" ]]; then
    if [[ "$OS_TYPE" == "linux" ]]; then
      "$py_bin" -m venv --system-site-packages "$VENV_DIR"
    else
      "$py_bin" -m venv "$VENV_DIR"
    fi
    "$VENV_DIR/bin/pip" install --upgrade pip
  fi
  # shellcheck disable=SC2086
  "$VENV_DIR/bin/pip" install $packages
  VENV_PREPARED=true
  log_ok "Installed ($packages) into $VENV_DIR"
}

# ---------------------------------------------------------------------------
# JSON config merge / read / remove (python3 primary, jq fallback)
# ---------------------------------------------------------------------------
json_escape_string() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  printf '"%s"' "$s"
}

build_json_array() {
  local out="["
  local first=true
  local item
  for item in "$@"; do
    if [[ "$first" == "true" ]]; then
      first=false
    else
      out+=", "
    fi
    out+="$(json_escape_string "$item")"
  done
  out+="]"
  printf '%s' "$out"
}

has_server_entry() {
  local cfg_path="$1"
  local name="$2"
  [[ -f "$cfg_path" ]] || return 1

  if command -v python3 >/dev/null 2>&1; then
    CFG_PATH="$cfg_path" CFG_SERVER_NAME="$name" python3 - <<'PY'
import json, os, sys
with open(os.environ["CFG_PATH"], "r", encoding="utf-8") as f:
    data = json.load(f)
servers = data.get("mcpServers", {})
sys.exit(0 if isinstance(servers, dict) and os.environ["CFG_SERVER_NAME"] in servers else 1)
PY
    return $?
  elif command -v jq >/dev/null 2>&1; then
    jq -e --arg name "$name" '.mcpServers | type == "object" and has($name)' "$cfg_path" >/dev/null 2>&1
    return $?
  fi
  return 1
}

backup_config_file() {
  local cfg_path="$1"
  if [[ -f "$cfg_path" ]]; then
    local ts backup_path
    ts="$(date +%Y%m%d%H%M%S)"
    backup_path="${cfg_path}.bak.${ts}"
    cp -p "$cfg_path" "$backup_path"
    log_ok "Backed up existing config to $backup_path"
  fi
}

# Applies a JSON operations batch (lines of: set_stdio|set_http|remove <name> ...)
# Takes current JSON on stdin and prints merged JSON on stdout.
apply_json_ops() {
  local ops_file="$1"
  local cfg_path="$2"
  if command -v python3 >/dev/null 2>&1; then
    OPS_FILE="$ops_file" CFG_PATH="$cfg_path" python3 - <<'PY'
import json, os, sys

path = os.environ["CFG_PATH"]
if os.path.exists(path):
    with open(path, "r", encoding="utf-8") as f:
        raw = f.read().strip()
    data = json.loads(raw) if raw else {}
else:
    data = {}
if not isinstance(data, dict):
    print("Existing config root must be a JSON object", file=sys.stderr)
    sys.exit(2)

servers = data.get("mcpServers")
if servers is None:
    servers = {}
    data["mcpServers"] = servers
elif not isinstance(servers, dict):
    print("Existing 'mcpServers' field must be a JSON object", file=sys.stderr)
    sys.exit(2)

with open(os.environ["OPS_FILE"], "r", encoding="utf-8") as f:
    for line in f:
        line = line.rstrip("\n")
        if not line:
            continue
        op = json.loads(line)
        kind = op["op"]
        name = op["name"]
        if kind == "set_stdio":
            entry = {"command": op["command"], "args": op["args"]}
            if op.get("env"):
                entry["env"] = op["env"]
            servers[name] = entry
        elif kind == "set_http":
            servers[name] = {"serverUrl": op["url"]}
        elif kind == "remove":
            servers.pop(name, None)

print(json.dumps(data, indent=2))
PY
    return $?
  fi

  if command -v jq >/dev/null 2>&1; then
    local cur_json="{}"
    if [[ -f "$cfg_path" && -n "$(tr -d '[:space:]' < "$cfg_path")" ]]; then
      cur_json="$(cat "$cfg_path")"
    fi
    while IFS= read -r line; do
      [[ -z "$line" ]] && continue
      local kind name
      kind="$(printf '%s' "$line" | jq -r '.op')"
      name="$(printf '%s' "$line" | jq -r '.name')"
      if [[ "$kind" == "set_stdio" ]]; then
        local cmd args_j env_j
        cmd="$(printf '%s' "$line" | jq -r '.command')"
        args_j="$(printf '%s' "$line" | jq -c '.args')"
        env_j="$(printf '%s' "$line" | jq -c '.env // empty')"
        if [[ -n "$env_j" ]]; then
          cur_json="$(printf '%s' "$cur_json" | jq --arg n "$name" --arg c "$cmd" --argjson a "$args_j" --argjson e "$env_j" \
            '.mcpServers = ((.mcpServers // {}) + {($n): {command: $c, args: $a, env: $e}})')"
        else
          cur_json="$(printf '%s' "$cur_json" | jq --arg n "$name" --arg c "$cmd" --argjson a "$args_j" \
            '.mcpServers = ((.mcpServers // {}) + {($n): {command: $c, args: $a}})')"
        fi
      elif [[ "$kind" == "set_http" ]]; then
        local url
        url="$(printf '%s' "$line" | jq -r '.url')"
        cur_json="$(printf '%s' "$cur_json" | jq --arg n "$name" --arg u "$url" \
          '.mcpServers = ((.mcpServers // {}) + {($n): {serverUrl: $u}})')"
      elif [[ "$kind" == "remove" ]]; then
        cur_json="$(printf '%s' "$cur_json" | jq --arg n "$name" \
          'if (.mcpServers | type) == "object" then .mcpServers |= del(.[$n]) else . end')"
      fi
    done < "$ops_file"
    printf '%s\n' "$cur_json"
    return 0
  fi

  die "Neither python3 nor jq is available to merge JSON config."
}

write_atomic_file() {
  local target_path="$1"
  local content="$2"
  local target_dir tmp_file
  target_dir="$(dirname "$target_path")"
  mkdir -p "$target_dir"
  tmp_file="$(mktemp "${target_dir}/.tmp.XXXXXX")"
  printf '%s\n' "$content" > "$tmp_file"
  mv -f "$tmp_file" "$target_path"
}

# ---------------------------------------------------------------------------
# Plugin installation (from --source-dir or GitHub archive)
# ---------------------------------------------------------------------------
resolve_local_source_dir() {
  if [[ -n "$SOURCE_DIR" ]]; then
    local abs_src
    abs_src="$(abs_path "$SOURCE_DIR")"
    [[ -f "$abs_src/plugin/plugin.json" ]] || die "--source-dir '$abs_src' does not contain plugin/plugin.json."
    printf '%s\n' "$abs_src"
    return 0
  fi
  if [[ -f "./plugin/plugin.json" ]]; then
    abs_path "."
    return 0
  fi
  return 1
}

install_plugin_bundle() {
  local target_dir="$1"
  local src_root=""
  src_root="$(resolve_local_source_dir || true)"

  if is_true "$DRY_RUN"; then
    if [[ -n "$src_root" ]]; then
      log_info "[dry-run] Would copy plugin from '$src_root/plugin' to '$target_dir'"
    else
      log_info "[dry-run] Would download archive 'https://github.com/${REPO}/archive/refs/heads/${REF}.tar.gz' and extract plugin/ to '$target_dir'"
    fi
    return 0
  fi

  local stage_tmp
  stage_tmp="$(mktemp -d)"
  # shellcheck disable=SC2064
  trap "rm -rf '$stage_tmp'" RETURN

  if [[ -n "$src_root" ]]; then
    cp -R "$src_root/plugin" "$stage_tmp/plugin"
  else
    command -v curl >/dev/null 2>&1 || die "curl is required to download the plugin archive."
    command -v tar >/dev/null 2>&1 || die "tar is required to extract the plugin archive."
    local url="https://github.com/${REPO}/archive/refs/heads/${REF}.tar.gz"
    log_info "Downloading plugin bundle from $url..."
    curl -fsSL "$url" -o "$stage_tmp/repo.tar.gz" || die "Failed to download plugin archive from $url"
    tar -xzf "$stage_tmp/repo.tar.gz" -C "$stage_tmp" --strip-components=1 --wildcards '*/plugin/*' 2>/dev/null \
      || tar -xzf "$stage_tmp/repo.tar.gz" -C "$stage_tmp" --strip-components=1
  fi

  [[ -f "$stage_tmp/plugin/plugin.json" ]] || die "Extracted archive did not contain plugin/plugin.json."

  mkdir -p "$(dirname "$target_dir")"
  rm -rf "$target_dir"
  mv "$stage_tmp/plugin" "$target_dir"
  if [[ -f "$target_dir/skills/sci-bio-illustration/scripts/check_credits_and_bbox.py" ]]; then
    chmod +x "$target_dir/skills/sci-bio-illustration/scripts/check_credits_and_bbox.py"
  fi
  log_ok "Installed Antigravity plugin '$DEFAULT_PLUGIN_NAME' to $target_dir"
}

# ---------------------------------------------------------------------------
# Container helpers
# ---------------------------------------------------------------------------
compose_dir_for_scope() {
  if [[ "$SCOPE" == "global" ]]; then
    printf '%s/.mcp/sci-bio-vis\n' "$HOME"
  else
    printf '%s/.mcp/sci-bio-vis\n' "$PROJECT_DIR"
  fi
}

render_docker_compose() {
  cat <<'EOF'
services:
  inkscape-mcp:
    image: ${INKSCAPE_MCP_IMAGE:-ghcr.io/andreassag/inkscape-mcp:latest}
    stdin_open: true
    tty: false
    user: "${UID:-1000}:${GID:-1000}"
    environment:
      - HOME=/tmp
    volumes:
      - "${WORKSPACE_DIR:-.}:/workspace:rw"
      - "${ASSET_CACHE_DIR:-./asset-cache}:/data/assets:ro"
    command: ["--mode", "stdio"]

  biocartoon-mcp:
    image: ${BIOCARTOON_MCP_IMAGE:-ghcr.io/andreassag/biocartoon-mcp:latest}
    restart: unless-stopped
    user: "${UID:-1000}:${GID:-1000}"
    ports:
      - "127.0.0.1:${BIOCARTOON_PORT:-8080}:8080"
    volumes:
      - biocartoon_state:/data/cache
      - "${ASSET_CACHE_DIR:-./asset-cache}:/data/assets:rw"
      - "${WORKSPACE_DIR:-.}:/workspace:rw"
    command: ["mcp", "--http", "--listen", "0.0.0.0:8080"]

  biocartoon-sync:
    image: ${BIOCARTOON_MCP_IMAGE:-ghcr.io/andreassag/biocartoon-mcp:latest}
    profiles: ["sync"]
    user: "${UID:-1000}:${GID:-1000}"
    volumes:
      - biocartoon_state:/data/cache
      - "${ASSET_CACHE_DIR:-./asset-cache}:/data/assets:rw"
    entrypoint: ["/bin/sh", "-c"]
    command:
      - "biocartoon sync && biocartoon bulk-download --files icons,metadata --icons-ext svg --output-dir /data/assets ${BIOCARTOON_SYNC_ARGS:-}"

volumes:
  biocartoon_state:
EOF
}

render_env_file() {
  local ink_img="$1"
  local bio_img="$2"
  local bio_port="$3"
  local host_uid="$4"
  local host_gid="$5"
  local ws_dir="$6"
  local cache_dir="$7"
  local sync_args="${8:-}"

  local ws_esc cache_esc
  ws_esc="${ws_dir//\\/\\\\}"; ws_esc="${ws_esc//\"/\\\"}"
  cache_esc="${cache_dir//\\/\\\\}"; cache_esc="${cache_esc//\"/\\\"}"

  cat <<EOF
# Container images (default: GHCR; Docker Hub fallbacks: ${FALLBACK_INKSCAPE_DOCKERHUB}, ${FALLBACK_BIOCARTOON_DOCKERHUB})
INKSCAPE_MCP_IMAGE=${ink_img}
BIOCARTOON_MCP_IMAGE=${bio_img}

# Localhost port for BioCartoon Streamable HTTP MCP (127.0.0.1:${bio_port}/mcp)
BIOCARTOON_PORT=${bio_port}

# Host UID/GID for mounted /workspace and /data/assets file ownership
UID=${host_uid}
GID=${host_gid}

# Host figure workspace and shared BioCartoon SVG cache
WORKSPACE_DIR="${ws_esc}"
ASSET_CACHE_DIR="${cache_esc}"

# Optional flags for biocartoon-sync (e.g. --limit 50)
BIOCARTOON_SYNC_ARGS="${sync_args}"
EOF
}

check_docker_prereqs() {
  local docker_bin
  docker_bin="$(find_docker_bin || true)"
  if [[ -z "$docker_bin" ]]; then
    log_error "Docker was not found on PATH."
    if [[ "$OS_TYPE" == "macos" ]]; then
      log_info "Install Docker Desktop for Mac: https://docs.docker.com/desktop/setup/install/mac-install/"
    else
      log_info "Install Docker Engine & Compose plugin: https://docs.docker.com/engine/install/"
    fi
    return 1
  fi
  if ! "$docker_bin" compose version >/dev/null 2>&1; then
    log_error "'docker compose' (v2) is not available."
    return 1
  fi
  log_ok "Found Docker and Docker Compose v2 ($docker_bin)"
  return 0
}

# ---------------------------------------------------------------------------
# Uninstall flow
# ---------------------------------------------------------------------------
run_uninstall() {
  if [[ -z "$SCOPE" ]]; then
    if is_true "$ASSUME_YES"; then
      SCOPE="global"
    else
      local choice
      choice="$(prompt_choice "Which scope do you want to uninstall from?" "1" \
        "Global ($HOME/.gemini/config/...)" \
        "Project-specific (<project>/.agents/...)")"
      if [[ "$choice" == "1" ]]; then SCOPE="global"; else SCOPE="project"; fi
    fi
  fi
  case "$SCOPE" in
    global|project) ;;
    *) die "Invalid --scope '$SCOPE'. Must be 'global' or 'project'." ;;
  esac

  if [[ "$SCOPE" == "project" ]]; then
    if [[ -z "$PROJECT_DIR" ]]; then
      if is_true "$ASSUME_YES"; then
        PROJECT_DIR="$(pwd)"
      else
        PROJECT_DIR="$(prompt_line "Project directory" "$(pwd)")"
      fi
    fi
    PROJECT_DIR="$(abs_path "$PROJECT_DIR")"
  else
    PROJECT_DIR=""
  fi

  local cfg_path plugin_dir compose_dir
  cfg_path="$(client_config_path "$CLIENT" "$SCOPE" "$PROJECT_DIR")"
  plugin_dir="$(client_plugin_dir "$CLIENT" "$SCOPE" "$PROJECT_DIR")"
  compose_dir="$(compose_dir_for_scope)"

  log_info "Uninstall plan:"
  log_info "  Client  : $CLIENT ($SCOPE)"
  log_info "  Config  : $cfg_path (remove '$DEFAULT_INKSCAPE_NAME' & '$DEFAULT_BIOCARTOON_NAME')"
  log_info "  Plugin  : $plugin_dir"
  log_info "  Compose : $compose_dir (WORKSPACE_DIR & ASSET_CACHE_DIR are NEVER deleted)"

  if [[ -f "$cfg_path" ]]; then
    local ops_tmp
    ops_tmp="$(mktemp)"
    printf '{"op":"remove","name":%s}\n' "$(json_escape_string "$DEFAULT_INKSCAPE_NAME")" >> "$ops_tmp"
    printf '{"op":"remove","name":%s}\n' "$(json_escape_string "$DEFAULT_BIOCARTOON_NAME")" >> "$ops_tmp"
    local updated_json
    updated_json="$(apply_json_ops "$ops_tmp" "$cfg_path")"
    rm -f "$ops_tmp"

    if is_true "$DRY_RUN"; then
      log_info "[dry-run] Would update $cfg_path:"
      printf '%s\n' "$updated_json"
    else
      backup_config_file "$cfg_path"
      write_atomic_file "$cfg_path" "$updated_json"
      log_ok "Removed '$DEFAULT_INKSCAPE_NAME' and '$DEFAULT_BIOCARTOON_NAME' from $cfg_path"
    fi
  fi

  if [[ -n "$plugin_dir" && -d "$plugin_dir" ]]; then
    if is_true "$DRY_RUN"; then
      log_info "[dry-run] Would remove plugin directory: $plugin_dir"
    elif is_true "$ASSUME_YES" || is_true "$FORCE" || prompt_confirm "Remove plugin directory '$plugin_dir'?" "y"; then
      rm -rf "$plugin_dir"
      log_ok "Removed $plugin_dir"
    fi
  fi

  if [[ -d "$compose_dir" && -f "$compose_dir/docker-compose.yml" ]]; then
    if is_true "$DRY_RUN"; then
      log_info "[dry-run] Would stop & remove compose directory: $compose_dir"
    elif is_true "$ASSUME_YES" || is_true "$FORCE" || prompt_confirm "Stop & remove Docker Compose directory '$compose_dir'?" "y"; then
      local docker_bin
      docker_bin="$(find_docker_bin || true)"
      if [[ -n "$docker_bin" ]]; then
        "$docker_bin" compose -f "$compose_dir/docker-compose.yml" down >/dev/null 2>&1 || true
      fi
      rm -rf "$compose_dir"
      log_ok "Removed $compose_dir"
    fi
  fi

  log_ok "Uninstall complete."
}

# ---------------------------------------------------------------------------
# Main install flow
# ---------------------------------------------------------------------------
main() {
  parse_args "$@"
  detect_os
  validate_client "$CLIENT"

  if [[ "$UNINSTALL" == "true" ]]; then
    run_uninstall
    return 0
  fi

  # Resolve preset mode if neither per-server override was fully given
  if [[ -z "$MODE" && ( -z "$INKSCAPE_MODE" || -z "$BIOCARTOON_MODE" ) ]]; then
    if is_true "$ASSUME_YES"; then
      MODE="native"
    else
      local mode_choice
      mode_choice="$(prompt_choice "Choose installation preset:" "2" \
        "Native (both Inkscape & BioCartoon local via uvx/venv)" \
        "Hybrid (recommended: Native Inkscape Live GUI + Containerized BioCartoon HTTP cache)" \
        "Containerized (both Inkscape & BioCartoon in Docker Compose)")"
      case "$mode_choice" in
        1) MODE="native" ;;
        2) MODE="hybrid" ;;
        3) MODE="container" ;;
      esac
    fi
  fi

  if [[ -n "$MODE" ]]; then
    case "$MODE" in
      native)
        [[ -n "$INKSCAPE_MODE" ]] || INKSCAPE_MODE="native"
        [[ -n "$BIOCARTOON_MODE" ]] || BIOCARTOON_MODE="native"
        ;;
      hybrid)
        [[ -n "$INKSCAPE_MODE" ]] || INKSCAPE_MODE="native"
        [[ -n "$BIOCARTOON_MODE" ]] || BIOCARTOON_MODE="container"
        ;;
      container)
        [[ -n "$INKSCAPE_MODE" ]] || INKSCAPE_MODE="container"
        [[ -n "$BIOCARTOON_MODE" ]] || BIOCARTOON_MODE="container"
        ;;
      *)
        die "Invalid --mode '$MODE'. Must be 'native', 'hybrid', or 'container'."
        ;;
    esac
  fi

  case "$INKSCAPE_MODE" in
    native|container|skip) ;;
    *) die "Invalid --inkscape '$INKSCAPE_MODE'. Must be 'native', 'container', or 'skip'." ;;
  esac
  case "$BIOCARTOON_MODE" in
    container|native|hosted|skip) ;;
    *) die "Invalid --biocartoon '$BIOCARTOON_MODE'. Must be 'container', 'native', 'hosted', or 'skip'." ;;
  esac

  if [[ -z "$SCOPE" ]]; then
    if is_true "$ASSUME_YES"; then
      SCOPE="global"
    else
      local scope_choice
      scope_choice="$(prompt_choice "Choose Antigravity configuration scope:" "1" \
        "Global ($HOME/.gemini/config/...)" \
        "Project-specific (<project>/.agents/...)")"
      if [[ "$scope_choice" == "1" ]]; then SCOPE="global"; else SCOPE="project"; fi
    fi
  fi
  case "$SCOPE" in
    global|project) ;;
    *) die "Invalid --scope '$SCOPE'. Must be 'global' or 'project'." ;;
  esac

  case "$NATIVE_METHOD" in
    uvx|venv) ;;
    *) die "Invalid --native-method '$NATIVE_METHOD'. Must be 'uvx' or 'venv'." ;;
  esac

  if [[ "$SCOPE" == "project" ]]; then
    if [[ -z "$PROJECT_DIR" ]]; then
      if is_true "$ASSUME_YES"; then
        PROJECT_DIR="$(pwd)"
      else
        PROJECT_DIR="$(prompt_line "Project directory" "$(pwd)")"
      fi
    fi
    PROJECT_DIR="$(abs_path "$PROJECT_DIR")"
  else
    PROJECT_DIR=""
  fi

  VENV_DIR="$(abs_path "$VENV_DIR")"
  ASSET_CACHE_DIR="$(abs_path "$ASSET_CACHE_DIR")"

  local cfg_path plugin_dir
  cfg_path="$(client_config_path "$CLIENT" "$SCOPE" "$PROJECT_DIR")"
  plugin_dir="$(client_plugin_dir "$CLIENT" "$SCOPE" "$PROJECT_DIR")"

  log_info "sci-bio-vis Installer"
  log_info "  OS         : $OS_TYPE${LINUX_DISTRO:+ ($LINUX_DISTRO)}"
  log_info "  Client     : $CLIENT ($SCOPE)"
  log_info "  Inkscape   : $INKSCAPE_MODE"
  log_info "  BioCartoon : $BIOCARTOON_MODE"
  log_info "  Plugin     : $(is_true "$SKIP_PLUGIN" && echo "skipped" || echo "$plugin_dir")"
  log_info "  MCP Config : $cfg_path"
  if is_true "$DRY_RUN"; then
    log_info "  DRY RUN    : no files will be written and no packages will be installed"
  fi

  local need_docker=false
  if [[ "$INKSCAPE_MODE" == "container" || "$BIOCARTOON_MODE" == "container" ]]; then
    need_docker=true
  fi

  local docker_bin="" compose_dir="" compose_file="" env_file="" compose_yaml="" env_content=""
  if [[ "$need_docker" == "true" ]]; then
    if ! check_docker_prereqs; then
      if is_true "$DRY_RUN"; then
        log_warn "[dry-run] Continuing preview even though Docker/Compose was not found."
      else
        die "Docker and Docker Compose v2 are required for container mode."
      fi
    fi
    docker_bin="$(find_docker_bin || true)"
    compose_dir="$(compose_dir_for_scope)"
    compose_file="${compose_dir}/docker-compose.yml"
    env_file="${compose_dir}/.env"

    if [[ -z "$WORKSPACE_DIR" ]]; then
      if [[ "$SCOPE" == "project" ]]; then
        WORKSPACE_DIR="$PROJECT_DIR"
      elif is_true "$ASSUME_YES"; then
        WORKSPACE_DIR="$HOME/sci-bio-vis-workspace"
      else
        WORKSPACE_DIR="$(prompt_line "Host directory to mount as /workspace" "$HOME/sci-bio-vis-workspace")"
      fi
    fi
    WORKSPACE_DIR="$(abs_path "$WORKSPACE_DIR")"

    local sync_args=""
    if [[ -n "$SYNC_LIMIT" ]]; then
      sync_args="--limit $SYNC_LIMIT"
    fi
    compose_yaml="$(render_docker_compose)"
    env_content="$(render_env_file "$INKSCAPE_IMAGE" "$BIOCARTOON_IMAGE" "$BIOCARTOON_PORT" "$(id -u)" "$(id -g)" "$WORKSPACE_DIR" "$ASSET_CACHE_DIR" "$sync_args")"
  fi

  # Native prerequisites
  local ink_bin="" uvx_bin="" venv_pkgs=""
  if [[ "$INKSCAPE_MODE" == "native" ]]; then
    install_native_inkscape_deps
    ink_bin="$(find_inkscape_bin || true)"
    if [[ "$NATIVE_METHOD" == "uvx" ]]; then
      install_uv_if_needed
    else
      venv_pkgs="inkscape-mcp"
    fi
  fi
  if [[ "$BIOCARTOON_MODE" == "native" ]]; then
    if [[ "$NATIVE_METHOD" == "uvx" ]]; then
      install_uv_if_needed
    else
      venv_pkgs="${venv_pkgs:+$venv_pkgs }biocartoon"
    fi
  fi
  if [[ -n "$venv_pkgs" ]]; then
    setup_python_venv "$venv_pkgs"
  fi
  uvx_bin="$(find_uvx_bin || true)"

  # Build JSON operations
  local ops_tmp
  ops_tmp="$(mktemp)"
  # shellcheck disable=SC2064
  trap "rm -f '$ops_tmp'" EXIT

  if [[ "$INKSCAPE_MODE" == "native" ]]; then
    local ink_cmd ink_args ink_env=""
    if [[ "$NATIVE_METHOD" == "uvx" ]]; then
      ink_cmd="$(resolve_mcp_command "uvx" "${uvx_bin:-uvx}")"
      ink_args="$(build_json_array "inkscape-mcp")"
    else
      ink_cmd="$VENV_DIR/bin/inkscape-mcp"
      ink_args="[]"
    fi
    if [[ "$OS_TYPE" == "macos" ]] && ! command -v inkscape >/dev/null 2>&1 && [[ -x "$MACOS_INKSCAPE_BIN" ]]; then
      ink_env="{\"INKSCAPE_BIN\": $(json_escape_string "$MACOS_INKSCAPE_BIN")}"
    fi
    if [[ -n "$ink_env" ]]; then
      printf '{"op":"set_stdio","name":%s,"command":%s,"args":%s,"env":%s}\n' \
        "$(json_escape_string "$DEFAULT_INKSCAPE_NAME")" "$(json_escape_string "$ink_cmd")" "$ink_args" "$ink_env" >> "$ops_tmp"
    else
      printf '{"op":"set_stdio","name":%s,"command":%s,"args":%s}\n' \
        "$(json_escape_string "$DEFAULT_INKSCAPE_NAME")" "$(json_escape_string "$ink_cmd")" "$ink_args" >> "$ops_tmp"
    fi
  elif [[ "$INKSCAPE_MODE" == "container" ]]; then
    local d_cmd d_args
    d_cmd="$(resolve_mcp_command "docker" "${docker_bin:-docker}")"
    d_args="$(build_json_array "compose" "-f" "$compose_file" "--env-file" "$env_file" "run" "--rm" "-i" "-T" "inkscape-mcp")"
    printf '{"op":"set_stdio","name":%s,"command":%s,"args":%s}\n' \
      "$(json_escape_string "$DEFAULT_INKSCAPE_NAME")" "$(json_escape_string "$d_cmd")" "$d_args" >> "$ops_tmp"
  fi

  if [[ "$BIOCARTOON_MODE" == "container" ]]; then
    printf '{"op":"set_http","name":%s,"url":%s}\n' \
      "$(json_escape_string "$DEFAULT_BIOCARTOON_NAME")" "$(json_escape_string "http://127.0.0.1:${BIOCARTOON_PORT}/mcp")" >> "$ops_tmp"
  elif [[ "$BIOCARTOON_MODE" == "hosted" ]]; then
    printf '{"op":"set_http","name":%s,"url":%s}\n' \
      "$(json_escape_string "$DEFAULT_BIOCARTOON_NAME")" "$(json_escape_string "$HOSTED_BIOCARTOON_URL")" >> "$ops_tmp"
  elif [[ "$BIOCARTOON_MODE" == "native" ]]; then
    local bio_cmd bio_args
    if [[ "$NATIVE_METHOD" == "uvx" ]]; then
      bio_cmd="$(resolve_mcp_command "uvx" "${uvx_bin:-uvx}")"
      bio_args="$(build_json_array "biocartoon" "mcp")"
    else
      bio_cmd="$VENV_DIR/bin/biocartoon"
      bio_args="$(build_json_array "mcp")"
    fi
    printf '{"op":"set_stdio","name":%s,"command":%s,"args":%s}\n' \
      "$(json_escape_string "$DEFAULT_BIOCARTOON_NAME")" "$(json_escape_string "$bio_cmd")" "$bio_args" >> "$ops_tmp"
  fi

  local merged_json
  merged_json="$(apply_json_ops "$ops_tmp" "$cfg_path")"

  if is_true "$DRY_RUN"; then
    if ! is_true "$SKIP_PLUGIN" && [[ -n "$plugin_dir" ]]; then
      install_plugin_bundle "$plugin_dir"
    fi
    if [[ "$need_docker" == "true" ]]; then
      printf '\n--- [dry-run] %s ---\n%s\n' "$compose_file" "$compose_yaml"
      printf '\n--- [dry-run] %s ---\n%s\n' "$env_file" "$env_content"
    fi
    printf '\n--- [dry-run] %s ---\n%s\n\n' "$cfg_path" "$merged_json"
    log_ok "Dry run complete (no files written)."
    return 0
  fi

  # Install plugin
  if ! is_true "$SKIP_PLUGIN" && [[ -n "$plugin_dir" ]]; then
    install_plugin_bundle "$plugin_dir"
  fi

  # Write container compose & env
  if [[ "$need_docker" == "true" ]]; then
    mkdir -p "$WORKSPACE_DIR" "$ASSET_CACHE_DIR"
    write_atomic_file "$compose_file" "$compose_yaml"
    write_atomic_file "$env_file" "$env_content"
    log_ok "Wrote $compose_file and $env_file"
  fi

  # Backup & write MCP config
  backup_config_file "$cfg_path"
  write_atomic_file "$cfg_path" "$merged_json"
  log_ok "Updated $cfg_path"

  if [[ "$SCOPE" == "project" && ( "$need_docker" == "true" || "$NATIVE_METHOD" == "venv" ) ]]; then
    log_warn "Project config contains machine-specific absolute paths. Consider adding '.agents/mcp_config.json' and '.mcp/' to .gitignore."
  fi

  # Post-install verification & container startup
  if ! is_true "$SKIP_VERIFY"; then
    log_info "Running post-install verification..."
    if [[ "$INKSCAPE_MODE" == "native" && "$NATIVE_METHOD" == "uvx" && -n "$uvx_bin" ]]; then
      if "$uvx_bin" inkscape-mcp --help >/dev/null 2>&1; then
        log_ok "Verified: inkscape-mcp --help"
      else
        log_warn "inkscape-mcp --help check failed."
      fi
    fi
    if [[ "$BIOCARTOON_MODE" == "native" && "$NATIVE_METHOD" == "uvx" && -n "$uvx_bin" ]]; then
      if "$uvx_bin" biocartoon --version >/dev/null 2>&1; then
        log_ok "Verified: biocartoon --version"
      else
        log_warn "biocartoon --version check failed."
      fi
    fi
    if [[ "$INKSCAPE_MODE" == "container" ]]; then
      if ! "$docker_bin" compose -f "$compose_file" --env-file "$env_file" pull inkscape-mcp; then
        if [[ "$INKSCAPE_IMAGE_CUSTOM" == "false" ]] && (is_true "$ASSUME_YES" || prompt_confirm "Fall back to Docker Hub '$FALLBACK_INKSCAPE_DOCKERHUB'?" "y"); then
          INKSCAPE_IMAGE="$FALLBACK_INKSCAPE_DOCKERHUB"
          env_content="$(render_env_file "$INKSCAPE_IMAGE" "$BIOCARTOON_IMAGE" "$BIOCARTOON_PORT" "$(id -u)" "$(id -g)" "$WORKSPACE_DIR" "$ASSET_CACHE_DIR" "${SYNC_LIMIT:+--limit $SYNC_LIMIT}")"
          write_atomic_file "$env_file" "$env_content"
          "$docker_bin" compose -f "$compose_file" --env-file "$env_file" pull inkscape-mcp || true
        fi
      fi
      if "$docker_bin" compose -f "$compose_file" --env-file "$env_file" run --rm -T inkscape-mcp --help >/dev/null 2>&1; then
        log_ok "Verified: inkscape-mcp container responds to --help"
      else
        log_warn "inkscape-mcp container check failed."
      fi
    fi
    if [[ "$BIOCARTOON_MODE" == "container" ]]; then
      if ! "$docker_bin" compose -f "$compose_file" --env-file "$env_file" pull biocartoon-mcp; then
        if [[ "$BIOCARTOON_IMAGE_CUSTOM" == "false" ]] && (is_true "$ASSUME_YES" || prompt_confirm "Fall back to Docker Hub '$FALLBACK_BIOCARTOON_DOCKERHUB'?" "y"); then
          BIOCARTOON_IMAGE="$FALLBACK_BIOCARTOON_DOCKERHUB"
          env_content="$(render_env_file "$INKSCAPE_IMAGE" "$BIOCARTOON_IMAGE" "$BIOCARTOON_PORT" "$(id -u)" "$(id -g)" "$WORKSPACE_DIR" "$ASSET_CACHE_DIR" "${SYNC_LIMIT:+--limit $SYNC_LIMIT}")"
          write_atomic_file "$env_file" "$env_content"
          "$docker_bin" compose -f "$compose_file" --env-file "$env_file" pull biocartoon-mcp || true
        fi
      fi
      "$docker_bin" compose -f "$compose_file" --env-file "$env_file" up -d biocartoon-mcp
      if "$docker_bin" compose -f "$compose_file" --env-file "$env_file" exec -T biocartoon-mcp biocartoon sync >/dev/null 2>&1; then
        log_ok "BioCartoon SQLite catalog warmed (~3 MB)"
      else
        log_warn "BioCartoon SQLite warmup skipped/failed."
      fi
      if is_true "$SYNC_ASSETS"; then
        log_info "Mirroring BioCartoon SVGs into $ASSET_CACHE_DIR..."
        "$docker_bin" compose -f "$compose_file" --env-file "$env_file" --profile sync run --rm biocartoon-sync
      else
        log_info "Tip: Mirror BioCartoon SVGs locally anytime with:"
        log_info "  docker compose -f \"$compose_file\" --env-file \"$env_file\" --profile sync run --rm biocartoon-sync"
      fi
    fi
  fi

  printf '\n'
  log_ok "Installation complete!"
  client_post_install_notes "$CLIENT" "$SCOPE" "$cfg_path" "$plugin_dir"
}

main "$@"
