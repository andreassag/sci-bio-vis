# Scientific Biology Visualization (`sci-bio-vis`)

Publication-ready conceptual biology and bioinformatics illustration bundle for **Google Antigravity**.

## Included Components

- **Skill (`sci-bio-illustration`)**: 5-step dual-MCP workflow pairing **BioCartoon** (35,000+ open-licensed scientific icons) with **Inkscape MCP** (`inkscape-mcp`), complete with journal layout specs, Okabe-Ito colorblind-safe palette, reusable starter SVG (`bioinfo_template.svg`), and automated QA script (`check_credits_and_bbox.py`).
- **Agents**:
  - `sci-illustrator`: End-to-end conceptual illustrator (primary agent or background subagent).
  - `figure-qa-reviewer`: Read-only visual, bounding-box, typography, and license attribution reviewer.
- **Rules (`sci-bio-vis.md`)**: `model_decision`-triggered guardrails enforcing vetted SVG asset usage, style-family consistency, cache-first lookup, and mandatory visual QA.

## Companion MCP Servers

This plugin is designed to work alongside:
1. **`biocartoon-mcp`** — Search, preview, license-filter, and fetch open-licensed scientific SVGs/PNGs.
2. **`inkscape-mcp`** — Assemble, align, recolor, layer, rasterize, and export publication-grade SVG/PDF/PNG figures.
