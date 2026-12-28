#!/usr/bin/env bash
# Self-contained installer for Inkscape MCP (aravindev/inkscape_mcp)
# Supports Linux and macOS (Bash 3.2+).
# Currently targets Google Antigravity, with an extensible client adapter layer.
set -euo pipefail

# ---------------------------------------------------------------------------
# Constants & defaults
# ---------------------------------------------------------------------------
readonly DEFAULT_CLIENT="antigravity"
readonly SUPPORTED_CLIENTS="antigravity"
readonly DEFAULT_NATIVE_METHOD="uvx"
readonly DEFAULT_SERVER_NAME="inkscape-mcp"
readonly DEFAULT_GHCR_IMAGE="ghcr.io/andreassag/inkscape-mcp:latest"
readonly FALLBACK_DOCKERHUB_IMAGE="andreassag/inkscape-mcp:latest"
readonly MACOS_INKSCAPE_BIN="/Applications/Inkscape.app/Contents/MacOS/inkscape"

# ---------------------------------------------------------------------------
# Option state (can be seeded via INKSCAPE_MCP_* environment variables)
# ---------------------------------------------------------------------------
MODE="${INKSCAPE_MCP_MODE:-}"
SCOPE="${INKSCAPE_MCP_SCOPE:-}"
CLIENT="${INKSCAPE_MCP_CLIENT:-$DEFAULT_CLIENT}"
NATIVE_METHOD="${INKSCAPE_MCP_NATIVE_METHOD:-$DEFAULT_NATIVE_METHOD}"
VENV_DIR="${INKSCAPE_MCP_VENV_DIR:-$HOME/.venvs/inkscape_mcp}"
PROJECT_DIR="${INKSCAPE_MCP_PROJECT_DIR:-}"
WORKSPACE_DIR="${INKSCAPE_MCP_WORKSPACE_DIR:-}"
IMAGE="${INKSCAPE_MCP_IMAGE:-$DEFAULT_GHCR_IMAGE}"
IMAGE_CUSTOM=false
if [[ -n "${INKSCAPE_MCP_IMAGE:-}" ]]; then
  IMAGE_CUSTOM=true
fi
SERVER_NAME="${INKSCAPE_MCP_SERVER_NAME:-$DEFAULT_SERVER_NAME}"
ASSUME_YES="${INKSCAPE_MCP_YES:-false}"
NO_INSTALL_DEPS="${INKSCAPE_MCP_NO_INSTALL_DEPS:-false}"
DRY_RUN="${INKSCAPE_MCP_DRY_RUN:-false}"
UNINSTALL=false
SKIP_VERIFY="${INKSCAPE_MCP_SKIP_VERIFY:-false}"
FORCE=false

# ---------------------------------------------------------------------------
# Logging & error helpers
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

# Portable absolute path resolver (no GNU readlink -f needed on macOS)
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

# Check if we can interact with the user (works even when piped: curl | bash)
has_tty() {
  [[ -r /dev/tty && -w /dev/tty ]]
}

# Read a single line from /dev/tty (or stdin fallback when stdin is a terminal)
prompt_line() {
  local prompt_msg="$1"
  local default_val="${2:-}"
  local reply=""

  if [[ -r /dev/tty && -w /dev/tty ]]; then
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
Inkscape MCP Installer (Linux & macOS)

Usage:
  install.sh [OPTIONS]
  curl -fsSL <raw-url>/scripts/install.sh | bash
  curl -fsSL <raw-url>/scripts/install.sh | bash -s -- [OPTIONS]

Options:
  --mode <native|container>      Install mode: native host or Docker Compose container
  --scope <global|project>       Config scope: global user config or project-local
  --client <name>                Target MCP client (default: antigravity)
  --native-method <uvx|venv>     Native Python runner (default: uvx)
  --venv-dir <path>              Venv location for --native-method venv
                                 (default: ~/.venvs/inkscape_mcp)
  --project-dir <path>           Project root for --scope project (default: cwd)
  --workspace-dir <path>         Host dir mounted to /workspace in container mode
                                 (project: project root; global: ~/inkscape-workspace)
  --image <ref>                  Container image reference
                                 (default: ghcr.io/andreassag/inkscape-mcp:latest)
  --server-name <name>           MCP server key under mcpServers (default: inkscape-mcp)
  -y, --yes                      Non-interactive: accept defaults & install native deps
  --no-install-deps              Check prerequisites only; never run package managers
  --dry-run                      Preview planned changes without writing files
  --uninstall                    Remove MCP config entry and optionally compose/venv dir
  --skip-verify                  Skip post-install pull / --help verification
  --force                        Overwrite existing server entry without prompting
  -h, --help                     Show this help message and exit

Environment variable equivalents:
  INKSCAPE_MCP_MODE, INKSCAPE_MCP_SCOPE, INKSCAPE_MCP_CLIENT,
  INKSCAPE_MCP_NATIVE_METHOD, INKSCAPE_MCP_VENV_DIR, INKSCAPE_MCP_PROJECT_DIR,
  INKSCAPE_MCP_WORKSPACE_DIR, INKSCAPE_MCP_IMAGE, INKSCAPE_MCP_SERVER_NAME,
  INKSCAPE_MCP_YES, INKSCAPE_MCP_NO_INSTALL_DEPS, INKSCAPE_MCP_DRY_RUN,
  INKSCAPE_MCP_SKIP_VERIFY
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
      --image) require_arg "$1" "${2:-}"; IMAGE="$2"; IMAGE_CUSTOM=true; shift 2 ;;
      --image=*) IMAGE="${1#*=}"; IMAGE_CUSTOM=true; shift ;;
      --server-name) require_arg "$1" "${2:-}"; SERVER_NAME="$2"; shift 2 ;;
      --server-name=*) SERVER_NAME="${1#*=}"; shift ;;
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
# To add a new client (e.g., claude-desktop, cursor, windsurf, vscode):
#   1. Add its identifier to SUPPORTED_CLIENTS above.
#   2. Add a case branch in client_config_path() and client_post_install_notes().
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

client_post_install_notes() {
  local c="$1"
  local scope="$2"
  local cfg_path="$3"
  case "$c" in
    antigravity)
      log_info "Antigravity config: $cfg_path"
      log_info "Reload/restart Antigravity App, IDE, or run '/mcp' in Antigravity CLI to connect."
      if [[ "$scope" == "project" ]]; then
        log_info "Note: Workspace-level .agents/mcp_config.json requires Workspace Trust in Restricted Mode."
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

# For global configs, resolve absolute path when outside standard system PATH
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

install_native_system_deps() {
  local ink_bin=""
  ink_bin="$(find_inkscape_bin || true)"

  if [[ "$OS_TYPE" == "macos" ]]; then
    if [[ -z "$ink_bin" ]]; then
      log_warn "Inkscape was not found."
      if command -v brew >/dev/null 2>&1; then
        if should_install_deps "Inkscape via Homebrew (brew install --cask inkscape)"; then
          brew install --cask inkscape
          ink_bin="$(find_inkscape_bin || true)"
        else
          log_info "Install manually with: brew install --cask inkscape"
        fi
      else
        log_info "Install Homebrew (https://brew.sh) and run: brew install --cask inkscape"
        log_info "Or download Inkscape directly from: https://inkscape.org/release/"
      fi
    else
      check_inkscape_version "$ink_bin"
    fi
    return 0
  fi

  # Linux
  if [[ -n "$ink_bin" ]]; then
    check_inkscape_version "$ink_bin"
  fi

  local need_install=false
  if [[ -z "$ink_bin" ]]; then
    need_install=true
  fi

  if [[ "$need_install" == "false" ]]; then
    return 0
  fi

  case "$LINUX_DISTRO" in
    ubuntu)
      log_info "Detected Ubuntu. Recommended packages: inkscape (PPA 1.4+), libcairo2-dev, libgirepository-2.0-dev, libgirepository1.0-dev, pkg-config, python3-dev, xclip, wl-clipboard."
      if should_install_deps "Inkscape 1.4+ and system dependencies via apt"; then
        run_sudo apt-get update
        run_sudo apt-get install -y --no-install-recommends software-properties-common
        run_sudo add-apt-repository -y ppa:inkscape.dev/stable
        run_sudo apt-get update
        run_sudo apt-get install -y --no-install-recommends \
          inkscape libcairo2-dev libgirepository-2.0-dev libgirepository1.0-dev \
          pkg-config python3-dev xclip wl-clipboard
      else
        log_info "Install manually with:"
        log_info "  sudo add-apt-repository ppa:inkscape.dev/stable && sudo apt update"
        log_info "  sudo apt install inkscape libcairo2-dev libgirepository-2.0-dev libgirepository1.0-dev pkg-config python3-dev xclip wl-clipboard"
      fi
      ;;
    debian)
      log_info "Detected Debian. Inkscape and dev/clipboard packages can be installed via apt (note: Ubuntu PPA is skipped on Debian)."
      if should_install_deps "Inkscape and system dependencies via apt"; then
        run_sudo apt-get update
        run_sudo apt-get install -y --no-install-recommends \
          inkscape libcairo2-dev libgirepository1.0-dev \
          pkg-config python3-dev xclip wl-clipboard
        ink_bin="$(find_inkscape_bin || true)"
        if [[ -n "$ink_bin" ]]; then
          check_inkscape_version "$ink_bin"
        fi
      else
        log_info "Install manually with:"
        log_info "  sudo apt update && sudo apt install inkscape libcairo2-dev libgirepository1.0-dev pkg-config python3-dev xclip wl-clipboard"
      fi
      ;;
    fedora)
      if should_install_deps "Inkscape and system dependencies via dnf"; then
        run_sudo dnf install -y \
          inkscape cairo-devel gobject-introspection-devel pkgconf-pkg-config \
          python3-devel wl-clipboard xclip
      else
        log_info "Install manually with:"
        log_info "  sudo dnf install inkscape cairo-devel gobject-introspection-devel pkgconf-pkg-config python3-devel wl-clipboard xclip"
      fi
      ;;
    arch|manjaro|endeavouros)
      if should_install_deps "Inkscape and system dependencies via pacman"; then
        run_sudo pacman -S --needed --noconfirm \
          inkscape cairo gobject-introspection pkgconf python wl-clipboard xclip
      else
        log_info "Install manually with:"
        log_info "  sudo pacman -S inkscape cairo gobject-introspection pkgconf python wl-clipboard xclip"
      fi
      ;;
    *)
      if [[ " $LINUX_ID_LIKE " == *" ubuntu "* ]]; then
        log_info "Detected Ubuntu-based Linux ($LINUX_DISTRO)."
        if should_install_deps "Inkscape 1.4+ and system dependencies via apt"; then
          run_sudo apt-get update
          run_sudo apt-get install -y --no-install-recommends software-properties-common
          run_sudo add-apt-repository -y ppa:inkscape.dev/stable
          run_sudo apt-get update
          run_sudo apt-get install -y --no-install-recommends \
            inkscape libcairo2-dev libgirepository-2.0-dev libgirepository1.0-dev \
            pkg-config python3-dev xclip wl-clipboard
        else
          log_info "Install manually via apt (see README.md Prerequisites)."
        fi
      else
        log_warn "Inkscape is missing and automatic install is not configured for '$LINUX_DISTRO'."
        log_info "Please install Inkscape 1.4+, cairo/gobject-introspection dev headers, python3-dev, and xclip/wl-clipboard."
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
    if ! command -v curl >/dev/null 2>&1; then
      die "curl is required to install uv. Install curl or install uv manually: https://docs.astral.sh/uv/"
    fi
    curl -LsSf https://astral.sh/uv/install.sh | sh
    uvx_bin="$(find_uvx_bin || true)"
    if [[ -n "$uvx_bin" ]]; then
      log_ok "Installed uvx: $uvx_bin"
    else
      log_warn "uv installed, but uvx was not found in expected paths. You may need to reopen your shell."
    fi
  else
    log_info "Install uv manually with: curl -LsSf https://astral.sh/uv/install.sh | sh"
  fi
}

setup_python_venv() {
  local py_bin=""
  if command -v python3 >/dev/null 2>&1; then
    py_bin="$(command -v python3)"
  fi
  if [[ -z "$py_bin" ]]; then
    die "python3 is required for --native-method venv. Install Python 3.12+ or use --native-method uvx."
  fi

  local py_ver py_major py_minor
  py_ver="$("$py_bin" -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')"
  py_major="${py_ver%%.*}"
  py_minor="${py_ver#*.}"
  if (( py_major < 3 || (py_major == 3 && py_minor < 10) )); then
    die "Python $py_ver found ($py_bin), but Python 3.10+ (3.12+ recommended) is required."
  elif (( py_major == 3 && py_minor < 12 )); then
    log_warn "Python $py_ver found ($py_bin). Python 3.12+ is recommended."
  else
    log_ok "Found Python $py_ver ($py_bin)"
  fi

  if is_true "$DRY_RUN"; then
    log_info "[dry-run] Would create venv at '$VENV_DIR' and install 'inkscape-mcp'."
    return 0
  fi

  local venv_flags=""
  if [[ "$OS_TYPE" == "linux" ]]; then
    venv_flags="--system-site-packages"
  fi

  log_info "Creating virtual environment at $VENV_DIR..."
  mkdir -p "$(dirname "$VENV_DIR")"
  if [[ -n "$venv_flags" ]]; then
    "$py_bin" -m venv "$venv_flags" "$VENV_DIR"
  else
    "$py_bin" -m venv "$VENV_DIR"
  fi
  "$VENV_DIR/bin/pip" install --upgrade pip
  "$VENV_DIR/bin/pip" install inkscape-mcp
  log_ok "Installed inkscape-mcp into $VENV_DIR"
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
path = os.environ["CFG_PATH"]
name = os.environ["CFG_SERVER_NAME"]
with open(path, "r", encoding="utf-8") as f:
    data = json.load(f)
servers = data.get("mcpServers", {})
sys.exit(0 if isinstance(servers, dict) and name in servers else 1)
PY
    return $?
  elif command -v jq >/dev/null 2>&1; then
    jq -e --arg name "$name" '.mcpServers | type == "object" and has($name)' "$cfg_path" >/dev/null 2>&1
    return $?
  else
    return 1
  fi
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

# Produces merged JSON on stdout (validates existing JSON)
compute_merged_json() {
  local cfg_path="$1"
  local op="$2"        # set | remove
  local name="$3"
  local cmd="${4:-}"
  local args_json="${5:-[]}"
  local env_json="${6:-}"

  if command -v python3 >/dev/null 2>&1; then
    CFG_PATH="$cfg_path" \
    CFG_OP="$op" \
    CFG_SERVER_NAME="$name" \
    CFG_COMMAND="$cmd" \
    CFG_ARGS_JSON="$args_json" \
    CFG_ENV_JSON="$env_json" \
    python3 - <<'PY'
import json, os, sys

path = os.environ["CFG_PATH"]
op = os.environ["CFG_OP"]
name = os.environ["CFG_SERVER_NAME"]

if os.path.exists(path):
    with open(path, "r", encoding="utf-8") as f:
        raw = f.read().strip()
    if raw:
        data = json.loads(raw)
        if not isinstance(data, dict):
            print("Existing config root must be a JSON object", file=sys.stderr)
            sys.exit(2)
    else:
        data = {}
else:
    data = {}

servers = data.get("mcpServers")
if servers is None:
    servers = {}
    data["mcpServers"] = servers
elif not isinstance(servers, dict):
    print("Existing 'mcpServers' field must be a JSON object", file=sys.stderr)
    sys.exit(2)

if op == "set":
    entry = {
        "command": os.environ["CFG_COMMAND"],
        "args": json.loads(os.environ["CFG_ARGS_JSON"]),
    }
    env_raw = os.environ.get("CFG_ENV_JSON", "").strip()
    if env_raw:
        env_obj = json.loads(env_raw)
        if env_obj:
            entry["env"] = env_obj
    servers[name] = entry
elif op == "remove":
    servers.pop(name, None)

print(json.dumps(data, indent=2))
PY
    return $?
  fi

  if command -v jq >/dev/null 2>&1; then
    local base_json="{}"
    if [[ -f "$cfg_path" && -n "$(tr -d '[:space:]' < "$cfg_path")" ]]; then
      base_json="$(cat "$cfg_path")"
    fi
    if [[ "$op" == "set" ]]; then
      if [[ -n "$env_json" && "$env_json" != "{}" ]]; then
        printf '%s' "$base_json" | jq \
          --arg name "$name" \
          --arg cmd "$cmd" \
          --argjson args "$args_json" \
          --argjson env "$env_json" \
          '.mcpServers = ((.mcpServers // {}) + {($name): {command: $cmd, args: $args, env: $env}})'
      else
        printf '%s' "$base_json" | jq \
          --arg name "$name" \
          --arg cmd "$cmd" \
          --argjson args "$args_json" \
          '.mcpServers = ((.mcpServers // {}) + {($name): {command: $cmd, args: $args}})'
      fi
    else
      printf '%s' "$base_json" | jq \
        --arg name "$name" \
        'if (.mcpServers | type) == "object" then .mcpServers |= del(.[$name]) else . end'
    fi
    return $?
  fi

  # Fallback with neither python3 nor jq: only safe for creating a brand-new file
  if [[ "$op" == "remove" ]]; then
    die "Neither python3 nor jq is available to update '$cfg_path'. Remove '$name' manually."
  fi
  if [[ -f "$cfg_path" && -s "$cfg_path" ]]; then
    die "Neither python3 nor jq is available to merge into existing '$cfg_path'. Install python3 or jq and re-run."
  fi
  local cmd_q
  cmd_q="$(json_escape_string "$cmd")"
  if [[ -n "$env_json" && "$env_json" != "{}" ]]; then
    printf '{\n  "mcpServers": {\n    %s: {\n      "command": %s,\n      "args": %s,\n      "env": %s\n    }\n  }\n}\n' \
      "$(json_escape_string "$name")" "$cmd_q" "$args_json" "$env_json"
  else
    printf '{\n  "mcpServers": {\n    %s: {\n      "command": %s,\n      "args": %s\n    }\n  }\n}\n' \
      "$(json_escape_string "$name")" "$cmd_q" "$args_json"
  fi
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
# Container helpers
# ---------------------------------------------------------------------------
compose_dir_for_scope() {
  if [[ "$SCOPE" == "global" ]]; then
    printf '%s/.mcp/inkscape-mcp\n' "$HOME"
  else
    printf '%s/.mcp/inkscape-mcp\n' "$PROJECT_DIR"
  fi
}

render_docker_compose() {
  cat <<'EOF'
services:
  mcp:
    image: ${INKSCAPE_MCP_IMAGE:-ghcr.io/andreassag/inkscape-mcp:latest}
    stdin_open: true
    tty: false
    user: "${UID:-1000}:${GID:-1000}"
    environment:
      - HOME=/tmp
    volumes:
      - "${WORKSPACE_DIR:-.}:/workspace:rw"
    command: ["--mode", "stdio"]
EOF
}

render_env_file() {
  local image_ref="$1"
  local host_uid="$2"
  local host_gid="$3"
  local ws_dir="$4"
  local ws_escaped
  ws_escaped="${ws_dir//\\/\\\\}"
  ws_escaped="${ws_escaped//\"/\\\"}"
  cat <<EOF
# Container image (default: GHCR; fallback: ${FALLBACK_DOCKERHUB_IMAGE})
INKSCAPE_MCP_IMAGE=${image_ref}

# Host UID/GID for mounted /workspace file ownership
UID=${host_uid}
GID=${host_gid}

# Host directory mounted to /workspace inside the container
WORKSPACE_DIR="${ws_escaped}"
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
    log_info "Install the Docker Compose v2 plugin: https://docs.docker.com/compose/install/"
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
        "Global ($HOME/.gemini/config/mcp_config.json)" \
        "Project-specific (<project>/.agents/mcp_config.json)")"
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

  local cfg_path
  cfg_path="$(client_config_path "$CLIENT" "$SCOPE" "$PROJECT_DIR")"

  log_info "Uninstall plan:"
  log_info "  Client : $CLIENT"
  log_info "  Scope  : $SCOPE"
  log_info "  Config : $cfg_path"
  log_info "  Server : $SERVER_NAME"

  if [[ -f "$cfg_path" ]]; then
    if has_server_entry "$cfg_path" "$SERVER_NAME"; then
      local updated_json
      updated_json="$(compute_merged_json "$cfg_path" "remove" "$SERVER_NAME")"
      if is_true "$DRY_RUN"; then
        log_info "[dry-run] Would remove '$SERVER_NAME' from $cfg_path. Resulting JSON:"
        printf '%s\n' "$updated_json"
      else
        backup_config_file "$cfg_path"
        write_atomic_file "$cfg_path" "$updated_json"
        log_ok "Removed '$SERVER_NAME' from $cfg_path"
      fi
    else
      log_info "Entry '$SERVER_NAME' was not found in $cfg_path."
    fi
  else
    log_info "Config file $cfg_path does not exist."
  fi

  # Optional cleanup of generated compose directory (NEVER deletes WORKSPACE_DIR)
  local c_dir
  c_dir="$(compose_dir_for_scope)"
  if [[ -d "$c_dir" && -f "$c_dir/docker-compose.yml" ]] && grep -q "inkscape-mcp" "$c_dir/docker-compose.yml" 2>/dev/null; then
    local remove_compose=false
    if is_true "$DRY_RUN"; then
      log_info "[dry-run] Would offer to remove generated compose directory: $c_dir (WORKSPACE_DIR is never deleted)."
    elif is_true "$ASSUME_YES" || is_true "$FORCE"; then
      remove_compose=true
    elif prompt_confirm "Remove generated Docker Compose directory '$c_dir'? (WORKSPACE_DIR is kept)" "n"; then
      remove_compose=true
    fi
    if [[ "$remove_compose" == "true" ]]; then
      rm -rf "$c_dir"
      log_ok "Removed $c_dir"
    fi
  fi

  # Optional cleanup of installer venv (only if it looks like an inkscape-mcp venv)
  local v_dir
  v_dir="$(abs_path "$VENV_DIR")"
  if [[ -d "$v_dir" && -x "$v_dir/bin/inkscape-mcp" ]]; then
    local remove_venv=false
    if is_true "$DRY_RUN"; then
      log_info "[dry-run] Would offer to remove Python virtual environment: $v_dir"
    elif is_true "$FORCE"; then
      remove_venv=true
    elif ! is_true "$ASSUME_YES" && prompt_confirm "Remove Python virtual environment '$v_dir'?" "n"; then
      remove_venv=true
    fi
    if [[ "$remove_venv" == "true" ]]; then
      rm -rf "$v_dir"
      log_ok "Removed $v_dir"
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

  # Prompt or apply defaults for --mode
  if [[ -z "$MODE" ]]; then
    if is_true "$ASSUME_YES"; then
      MODE="native"
    else
      local mode_choice
      mode_choice="$(prompt_choice "Choose installation mode:" "1" \
        "Native on this machine (recommended: live GUI + headless CLI)" \
        "Containerized via Docker Compose (isolated, headless only)")"
      if [[ "$mode_choice" == "1" ]]; then MODE="native"; else MODE="container"; fi
    fi
  fi
  case "$MODE" in
    native|container) ;;
    *) die "Invalid --mode '$MODE'. Must be 'native' or 'container'." ;;
  esac

  # Prompt or apply defaults for --scope
  if [[ -z "$SCOPE" ]]; then
    if is_true "$ASSUME_YES"; then
      SCOPE="global"
    else
      local scope_choice
      scope_choice="$(prompt_choice "Choose Antigravity configuration scope:" "1" \
        "Global ($HOME/.gemini/config/mcp_config.json)" \
        "Project-specific (<project>/.agents/mcp_config.json)")"
      if [[ "$scope_choice" == "1" ]]; then SCOPE="global"; else SCOPE="project"; fi
    fi
  fi
  case "$SCOPE" in
    global|project) ;;
    *) die "Invalid --scope '$SCOPE'. Must be 'global' or 'project'." ;;
  esac

  # Validate native method
  case "$NATIVE_METHOD" in
    uvx|venv) ;;
    *) die "Invalid --native-method '$NATIVE_METHOD'. Must be 'uvx' or 'venv'." ;;
  esac

  # Resolve project directory for project scope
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

  local cfg_path
  cfg_path="$(client_config_path "$CLIENT" "$SCOPE" "$PROJECT_DIR")"

  log_info "Inkscape MCP Installer"
  log_info "  OS     : $OS_TYPE${LINUX_DISTRO:+ ($LINUX_DISTRO)}"
  log_info "  Client : $CLIENT"
  log_info "  Mode   : $MODE"
  log_info "  Scope  : $SCOPE"
  log_info "  Config : $cfg_path"
  if is_true "$DRY_RUN"; then
    log_info "  DRY RUN: no files will be written and no packages will be installed"
  fi

  local mcp_cmd=""
  local mcp_args_json="[]"
  local mcp_env_json=""
  local compose_dir=""
  local compose_file=""
  local env_file=""
  local compose_yaml=""
  local env_content=""
  local docker_bin=""
  local uvx_bin=""
  local ink_bin=""

  if [[ "$MODE" == "native" ]]; then
    install_native_system_deps
    ink_bin="$(find_inkscape_bin || true)"

    if [[ "$NATIVE_METHOD" == "uvx" ]]; then
      install_uv_if_needed
      uvx_bin="$(find_uvx_bin || true)"
      if [[ -n "$uvx_bin" ]]; then
        mcp_cmd="$(resolve_mcp_command "uvx" "$uvx_bin")"
      else
        mcp_cmd="uvx"
      fi
      mcp_args_json="$(build_json_array "inkscape-mcp")"
    else
      setup_python_venv
      mcp_cmd="$VENV_DIR/bin/inkscape-mcp"
      mcp_args_json="[]"
    fi

    # On macOS, set INKSCAPE_BIN if inkscape is not on PATH
    if [[ "$OS_TYPE" == "macos" ]] && ! command -v inkscape >/dev/null 2>&1 && [[ -x "$MACOS_INKSCAPE_BIN" ]]; then
      mcp_env_json="{\"INKSCAPE_BIN\": $(json_escape_string "$MACOS_INKSCAPE_BIN")}"
    fi
  else
    # Containerized mode (Docker Compose, inline image-only)
    if ! check_docker_prereqs; then
      if is_true "$DRY_RUN"; then
        log_warn "[dry-run] Continuing preview even though Docker/Compose was not found."
      else
        die "Docker and Docker Compose v2 are required for --mode container."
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
        WORKSPACE_DIR="$HOME/inkscape-workspace"
      else
        WORKSPACE_DIR="$(prompt_line "Host directory to mount as /workspace" "$HOME/inkscape-workspace")"
      fi
    fi
    WORKSPACE_DIR="$(abs_path "$WORKSPACE_DIR")"

    local host_uid host_gid
    host_uid="$(id -u)"
    host_gid="$(id -g)"

    compose_yaml="$(render_docker_compose)"
    env_content="$(render_env_file "$IMAGE" "$host_uid" "$host_gid" "$WORKSPACE_DIR")"

    if [[ -n "$docker_bin" ]]; then
      mcp_cmd="$(resolve_mcp_command "docker" "$docker_bin")"
    else
      mcp_cmd="docker"
    fi
    mcp_args_json="$(build_json_array "compose" "-f" "$compose_file" "--env-file" "$env_file" "run" "--rm" "-i" "-T" "mcp")"
  fi

  # Check overwrite of existing server entry
  if [[ -f "$cfg_path" ]] && has_server_entry "$cfg_path" "$SERVER_NAME"; then
    if ! is_true "$FORCE" && ! is_true "$ASSUME_YES" && ! is_true "$DRY_RUN"; then
      if ! prompt_confirm "Server '$SERVER_NAME' already exists in $cfg_path. Overwrite?" "y"; then
        log_info "Aborted without modifying $cfg_path."
        return 0
      fi
    else
      log_info "Existing entry '$SERVER_NAME' in $cfg_path will be updated."
    fi
  fi

  local merged_json
  merged_json="$(compute_merged_json "$cfg_path" "set" "$SERVER_NAME" "$mcp_cmd" "$mcp_args_json" "$mcp_env_json")"

  if is_true "$DRY_RUN"; then
    if [[ "$MODE" == "container" ]]; then
      printf '\n--- [dry-run] %s ---\n%s\n' "$compose_file" "$compose_yaml"
      printf '\n--- [dry-run] %s ---\n%s\n' "$env_file" "$env_content"
      printf '\n[dry-run] Would ensure workspace directory exists: %s\n' "$WORKSPACE_DIR"
    fi
    printf '\n--- [dry-run] %s ---\n%s\n\n' "$cfg_path" "$merged_json"
    if ! is_true "$SKIP_VERIFY"; then
      if [[ "$MODE" == "native" ]]; then
        log_info "[dry-run] Would verify Inkscape version and '$mcp_cmd ${mcp_args_json} --help'."
      else
        log_info "[dry-run] Would run: docker compose -f \"$compose_file\" --env-file \"$env_file\" pull"
        log_info "[dry-run] Would run: docker compose -f \"$compose_file\" --env-file \"$env_file\" run --rm -T mcp --help"
      fi
    fi
    log_ok "Dry run complete (no files written)."
    return 0
  fi

  # Write container compose & env files
  if [[ "$MODE" == "container" ]]; then
    mkdir -p "$WORKSPACE_DIR"
    write_atomic_file "$compose_file" "$compose_yaml"
    write_atomic_file "$env_file" "$env_content"
    log_ok "Wrote $compose_file"
    log_ok "Wrote $env_file"
    log_ok "Ensured workspace directory: $WORKSPACE_DIR"
  fi

  # Backup and write MCP config
  backup_config_file "$cfg_path"
  write_atomic_file "$cfg_path" "$merged_json"
  log_ok "Updated $cfg_path"

  # Warn about machine-specific paths in project scope
  if [[ "$SCOPE" == "project" && ( "$MODE" == "container" || "$NATIVE_METHOD" == "venv" ) ]]; then
    log_warn "Project config contains machine-specific absolute paths. Consider adding '.agents/mcp_config.json' and '.mcp/' to .gitignore if you do not want to commit local paths."
  fi

  # Verification
  if ! is_true "$SKIP_VERIFY"; then
    log_info "Running post-install verification..."
    if [[ "$MODE" == "native" ]]; then
      if [[ -n "$ink_bin" ]]; then
        check_inkscape_version "$ink_bin"
      else
        log_warn "Inkscape binary not detected; skipping Inkscape version check."
      fi
      if [[ "$NATIVE_METHOD" == "uvx" ]]; then
        if [[ -n "$uvx_bin" ]]; then
          if "$uvx_bin" inkscape-mcp --help >/dev/null 2>&1; then
            log_ok "Verified: $uvx_bin inkscape-mcp --help"
          else
            log_warn "Verification failed for '$uvx_bin inkscape-mcp --help'. Check network access and prerequisites."
          fi
        else
          log_warn "uvx not available; skipping inkscape-mcp --help check."
        fi
      else
        if "$VENV_DIR/bin/inkscape-mcp" --help >/dev/null 2>&1; then
          log_ok "Verified: $VENV_DIR/bin/inkscape-mcp --help"
        else
          log_warn "Verification failed for '$VENV_DIR/bin/inkscape-mcp --help'."
        fi
      fi
    else
      if ! "$docker_bin" compose -f "$compose_file" --env-file "$env_file" pull; then
        if [[ "$IMAGE_CUSTOM" == "false" && "$IMAGE" == "$DEFAULT_GHCR_IMAGE" ]]; then
          local use_fallback=false
          log_warn "Failed to pull default image '$IMAGE'."
          if is_true "$ASSUME_YES"; then
            log_warn "Falling back to Docker Hub image '$FALLBACK_DOCKERHUB_IMAGE'."
            use_fallback=true
          elif prompt_confirm "Fall back to Docker Hub image '$FALLBACK_DOCKERHUB_IMAGE'?" "y"; then
            use_fallback=true
          fi
          if [[ "$use_fallback" == "true" ]]; then
            IMAGE="$FALLBACK_DOCKERHUB_IMAGE"
            env_content="$(render_env_file "$IMAGE" "$(id -u)" "$(id -g)" "$WORKSPACE_DIR")"
            write_atomic_file "$env_file" "$env_content"
            log_ok "Updated $env_file to use $IMAGE"
            if ! "$docker_bin" compose -f "$compose_file" --env-file "$env_file" pull; then
              log_warn "Pull of '$IMAGE' also failed. Run 'docker compose -f \"$compose_file\" --env-file \"$env_file\" pull' once Docker Hub/network is reachable."
            fi
          fi
        else
          log_warn "Failed to pull '$IMAGE'. Verify the image name and Docker connectivity."
        fi
      fi
      if "$docker_bin" compose -f "$compose_file" --env-file "$env_file" run --rm -T mcp --help >/dev/null 2>&1; then
        log_ok "Verified: container responds to --help"
      else
        log_warn "Container --help verification failed. Check Docker daemon status and image availability."
      fi
    fi
  fi

  printf '\n'
  log_ok "Installation complete!"
  client_post_install_notes "$CLIENT" "$SCOPE" "$cfg_path"
}

main "$@"
