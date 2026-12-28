---
trigger: model_decision
description: Guardrails for creating, editing, or reviewing conceptual scientific, biology, or bioinformatics figures using BioCartoon and Inkscape MCP.
---

# Scientific Biology Visualization Guardrails

Apply these rules whenever creating, editing, or reviewing conceptual scientific, biology, or bioinformatics figures:

1. **No Primitive Biology**: Never draw biological entities (cells, microbes, organelles, proteins, animals, labware, DNA helices) from raw Inkscape shapes (`rect`, `ellipse`, `path`). Always retrieve vetted open-licensed SVGs via `biocartoon-mcp` (or local BioCartoon cache) first. Restrict raw Inkscape geometry to arrows, connectors, brackets, panel borders, sequence/genome tracks, and background zone fills.
2. **One Style Family Per Figure**: Never mix flat schematic vectors (BioIcons / Reactome / SciDraw line art) with heavily shaded or 3D-style illustrations (NIAID BioArt shaded / Servier) in the same figure.
3. **Cache-First & Path Discipline**: Check the local BioCartoon asset cache (`~/.cache/sci-bio-vis/asset-cache`, `%LOCALAPPDATA%\sci-bio-vis\asset-cache`, or `/data/assets` in containers) before fetching remotely. Stage selected SVGs into `./assets/` next to the working SVG and import by file path in Inkscape rather than streaming raw multi-KB SVG markup through context.
4. **License & Credit Hygiene**: Prefer `CC0-1.0`, `Public Domain`, `MIT`, or `CC-BY-4.0`. Never include `CC BY-SA` icons unless the user explicitly approves share-alike licensing. Log every imported asset in `<figure>_credits.txt`.
5. **Mandatory Visual QA**: Always render a preview PNG and run `check_credits_and_bbox.py` (or delegate to `figure-qa-reviewer`) before delivering a figure.
6. **Scope Boundary**: Do not use this workflow for quantitative data plots, charts, or statistical visualizations (use matplotlib, seaborn, or R/ggplot2 instead).
