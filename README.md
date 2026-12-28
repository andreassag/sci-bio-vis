# `sci-bio-vis` — Scientific Biology Visualization (Inkscape + BioCartoon MCP)

A unified, publication-focused **scientific biology & bioinformatics visualization** stack for **Google Antigravity** (extensible to other MCP clients). It pairs **BioCartoon** ([`josephrich98/biocartoon`](https://github.com/josephrich98/biocartoon), 35,000+ open-licensed scientific illustrations) with **Inkscape MCP** ([`aravindev/inkscape_mcp`](https://github.com/aravindev/inkscape_mcp), 8 portmanteau tools and 49+ vector operations), bundled with an Antigravity plugin (`sci-illustrator` agent, `figure-qa-reviewer` agent, `sci-bio-illustration` skill, and `model_decision` rules).

---

## Quick Install (One-Liner)

Run a single command — no manual file downloads required — to interactively install the **Antigravity plugin** (`Scientific biology visualization`) and configure both **`inkscape-mcp`** and **`biocartoon-mcp`** in **Native**, **Hybrid** (recommended: Native Inkscape Live GUI + Containerized BioCartoon HTTP cache), or **Containerized** mode, either **globally** or **per-project**.

> Prefer to audit before running? Inspect [`scripts/install.sh`](scripts/install.sh) or [`scripts/install.ps1`](scripts/install.ps1) first.

### Linux / macOS

```bash
curl -fsSL https://raw.githubusercontent.com/andreassag/sci-bio-vis/main/scripts/install.sh | bash
```

Non-interactive examples (flags follow `--`):
```bash
# Hybrid (Native Inkscape + Containerized BioCartoon HTTP cache), global
curl -fsSL https://raw.githubusercontent.com/andreassag/sci-bio-vis/main/scripts/install.sh | bash -s -- --mode hybrid --scope global --yes

# Fully containerized (both servers in Docker Compose), project-specific
curl -fsSL https://raw.githubusercontent.com/andreassag/sci-bio-vis/main/scripts/install.sh | bash -s -- --mode container --scope project --yes
```

### Windows (PowerShell)

```powershell
irm https://raw.githubusercontent.com/andreassag/sci-bio-vis/main/scripts/install.ps1 | iex
```

Non-interactive example:
```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/andreassag/sci-bio-vis/main/scripts/install.ps1))) -Mode hybrid -Scope global -Yes
```

### What the Installer Configures

- **Target client**: Google Antigravity (`--client antigravity`, default; structured for future clients).
  - **Global**: `~/.gemini/config/mcp_config.json` + `~/.gemini/config/plugins/sci-bio-vis/`
  - **Project-specific**: `<project>/.agents/mcp_config.json` + `<project>/.agents/plugins/sci-bio-vis/` *(requires Workspace Trust in Antigravity Restricted Mode)*
- **Server keys**: `inkscape-mcp` (stdio) and `biocartoon-mcp` (Streamable HTTP `http://127.0.0.1:8080/mcp` in container mode, `https://mcp.biocartoon.com/mcp` in hosted mode, or stdio in native mode).
- **Shared local cache**: `~/.cache/sci-bio-vis/asset-cache/` (`%LOCALAPPDATA%\sci-bio-vis\asset-cache\` on Windows), mounted to `/data/assets` so Inkscape imports cached SVGs by local path without streaming multi-KB XML through LLM context.
- **Safety**: Preserves existing `mcpServers`, creates timestamped `.bak.*` backups, writes UTF-8 without BOM on Windows, and supports `--dry-run`, `--uninstall` (never deletes your `WORKSPACE_DIR` or `ASSET_CACHE_DIR`), `--skip-verify`, `--no-install-deps`, and per-server overrides (`--inkscape`, `--biocartoon`, `--skip-plugin`).

---

## Architecture Overview

1. **BioCartoon MCP (`biocartoon-mcp`)**: Searches 35,300+ open-licensed illustrations across **BioIcons**, **NIAID BioArt**, **SciDraw**, **Reactome**, **DBCLS TogoTV**, **PhyloPic**, **Health Icons**, and **Servier SMART**, filters by license (`CC0-1.0`, `PD`, `CC-BY-4.0`), and stages SVGs locally.
2. **Inkscape MCP (`inkscape-mcp` v2.0+)**: Imports staged SVGs into a 4-layer publication template (`01_background`, `02_assets`, `03_connectors`, `04_labels`), applies colorblind-safe Okabe-Ito accents, rasterizes previews for visual QA, and exports editable `.svg`, print `.pdf` (`--export-text-to-path`), and `300 DPI` `.png`.
3. **Antigravity Plugin (`plugin/`)**:
   - **`sci-illustrator`**: End-to-end conceptual biology/bioinformatics illustrator agent.
   - **`figure-qa-reviewer`**: Read-only visual, bounding-box, typography, and license attribution QA reviewer.
   - **`sci-bio-illustration`**: 5-step skill with `references/`, `resources/bioinfo_template.svg`, and `scripts/check_credits_and_bbox.py`.
   - **`sci-bio-vis.md`**: `model_decision`-triggered rule (zero token overhead in unrelated coding chats).

---

## Setup Modes

| Mode | Inkscape MCP | BioCartoon MCP | Best For |
| :--- | :--- | :--- | :--- |
| **`hybrid`** *(recommended)* | Native (`uvx` / `venv`) | Container (`127.0.0.1:8080/mcp`) | Live Inkscape GUI canvas + persistent local BioCartoon SQLite & SVG cache |
| **`native`** | Native (`uvx` / `venv`) | Native (`uvx biocartoon mcp`) | Zero-Docker workstations |
| **`container`** | Container (`stdio`) | Container (`127.0.0.1:8080/mcp`) | Headless Linux servers, CI/CD, isolated environments |
| **Per-server mix** | `--inkscape native\|container\|skip` | `--biocartoon container\|native\|hosted\|skip` | Custom setups (e.g. hosted `https://mcp.biocartoon.com/mcp`) |

### Container Images (Docker Hub & GHCR)

Multi-arch images (`linux/amd64` and `linux/arm64`) are published to both registries:
- **BioCartoon MCP (`alpine:3.21`, ~20 MB)**: `ghcr.io/andreassag/biocartoon-mcp:latest` / `andreassag/biocartoon-mcp:latest`
- **Inkscape MCP (`debian:trixie-slim`, Inkscape 1.4+ / `inkscape-mcp` 2.0.0)**: `ghcr.io/andreassag/inkscape-mcp:latest` / `andreassag/inkscape-mcp:latest`

### Optional: Mirror BioCartoon SVGs Locally (`biocartoon-sync`)

By default, `biocartoon-mcp` warms only the ~3 MB SQLite catalog index. To mirror SVGs locally for offline/instant access:

```bash
# Test with the first 50 icons
make sync-sample
# Or full mirror (or pass --sync-assets to install.sh / install.ps1)
make sync
```

---

## Development & Debugging (`Makefile`)

```bash
make help            # List all targets
make test            # Run validate + test-plugin + test-installer
make build           # Build both local containers (docker/inkscape & docker/biocartoon)
make test-docker     # Build and smoke-test both containers + print image sizes
make up / make down  # Start/stop biocartoon-mcp HTTP server via docker/docker-compose.yml
make bake-print      # Preview multi-arch tags in docker/docker-bake.hcl
```

---

## License & Credits

- This repository, plugin, and scripts are dedicated to the public domain under the [Unlicense](LICENSE).
- **`inkscape_mcp`**: [aravindev/inkscape_mcp](https://github.com/aravindev/inkscape_mcp) (MIT License).
- **`biocartoon`**: [josephrich98/biocartoon](https://github.com/josephrich98/biocartoon) (BSD 2-Clause License); upstream icon collections retain their respective open licenses.
- Maintained by [Andreas Sagen](https://github.com/andreassag).
