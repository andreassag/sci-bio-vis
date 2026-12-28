---
name: sci-bio-illustration
description: >-
  Create publication-ready conceptual and background scientific illustrations
  for biology and bioinformatics using vetted open-licensed SVG libraries
  (BioIcons, NIAID BioArt, SciDraw, Reactome, Servier SMART, TogoTV, PhyloPic)
  via BioCartoon MCP and assembled in Inkscape MCP. Do NOT use for data plots,
  charts, or statistics.
---

# Scientific Conceptual Illustration (BioCartoon + Inkscape MCP)

Build clean, publication-ready conceptual figures (graphical abstracts, biological mechanisms, experimental/bioinformatics workflows, genomic schematics) by retrieving vetted open-licensed vector assets via **BioCartoon** and assembling them in **Inkscape MCP**.

## 1. Hard Rules

1. **No Primitive Biology**: NEVER draw biological entities (cells, microbes, organelles, proteins, animals, labware, DNA helices) from raw Inkscape shapes (`rect`, `ellipse`, `path`). Retrieve a vetted SVG from BioCartoon first.
   - *Allowed native Inkscape geometry:* arrows, connectors, brackets, panel borders, dashed callout boxes, sequence/genome tracks (linear bars, circular rings, gene arrows), and subtle background zone fills.
2. **One Style Family Per Figure**: Never mix flat schematic vectors (BioIcons / Reactome / SciDraw line art) with heavily shaded/3D-style illustrations (NIAID BioArt shaded / Servier) in the same figure.
3. **Prefer Native SVG**: Prioritize SVG sources (BioIcons, NIAID BioArt SVG, SciDraw, Reactome, TogoTV). Only use Servier SMART PNGs if extracted vectors are unavailable and the user accepts `>= 300 DPI` rasters.
4. **License Hygiene**: Prefer `CC0-1.0`, `Public Domain`, `MIT`, or `CC-BY-4.0`. Avoid `CC BY-SA` unless the user explicitly approves share-alike licensing. Log every imported asset in `<figure>_credits.txt`.
5. **Simplicity Over Detail**: Target 3–7 core visual elements, clear reading flow, `>= 25%` open whitespace, and concise labels (no paragraphs inside figures).

## 2. Step-by-Step Workflow

### Step 1: Plan Before Touching Inkscape
Output a brief **Figure Plan**:
- **Target size**: Single-column (`89 mm`), Double-column (`180 mm`), or Graphical Abstract (`130 x 50 mm`).
- **Reading flow**: Left-to-right, Top-to-bottom, or Radial.
- **Style family**: e.g., `Flat Vector (BioIcons + Reactome)` or `Detailed Vector (NIAID BioArt)`.
- **Asset inventory**: Every biological/lab object needed and its BioCartoon query.

### Step 2: Retrieve & Stage Assets (Cache-First)
See [asset-sources.md](./references/asset-sources.md) for source quirks and BioCartoon commands.
1. Search via `biocartoon-mcp` (`search_assets`, `preview_assets`, `get_asset`) or `biocartoon search`.
2. Check local asset cache (`~/.cache/sci-bio-vis/asset-cache`, `%LOCALAPPDATA%\sci-bio-vis\asset-cache`, or `/data/assets` in containers) before downloading remotely.
3. Copy/fetch selected SVGs into `./assets/` next to the working `.svg` so the figure stays self-contained and reproducible. Import by local file path in Inkscape rather than pasting raw multi-KB SVG markup through context.
4. If no exact icon exists, ask the user before drawing a simplified schematic or adapting an existing icon.

### Step 3: Build in Inkscape via Strict Layers
Clone [bioinfo_template.svg](./resources/bioinfo_template.svg) and follow [inkscape-layers.md](./references/inkscape-layers.md) and [style-spec.md](./references/style-spec.md):
1. `01_background` — Optional light zone panels (`#F4F6F8` / `#EEF2F6`, `rx="2mm"`, no heavy dark borders).
2. `02_assets` — Imported SVG icons, uniformly scaled (lock aspect ratio), grouped with stable IDs (`id="asset_<name>"`).
3. `03_connectors` — Arrows, inhibitory T-bars, sequence tracks, brackets (`0.35–0.5 mm` stroke, `1.5–2 mm` visual padding from icons).
4. `04_labels` — Sans-serif typography (`Arial`, `Helvetica`, `Liberation Sans`; panel letters `10–12 pt` bold, headings `8–9 pt` bold, labels `7–8 pt` regular, floor `6.5 pt`). Direct labeling preferred over detached legends.

### Step 4: Harmonize Colors (Colorblind-Safe)
Recolor accents/tracks using the Okabe-Ito palette in [style-spec.md](./references/style-spec.md) (`#1F2933` ink, `#6B7280` neutral gray, `#0072B2` blue, `#56B4E9` sky, `#009E73` teal, `#E69F00` orange, `#D55E00` vermilion, `#CC79A7` purple). Never encode categories solely by red vs. green.

### Step 5: Mandatory Visual QA & Export
1. Export a preview PNG (`150–300 DPI`) via `inkscape-mcp` (`inkscape_live` `rasterize` or `inkscape_file` `convert`) and inspect it visually.
2. Write/update `<figure>_credits.txt` (`filename | source | author | URL/DOI | license | modified`).
3. Run the automated QA script:
   ```bash
   python3 scripts/check_credits_and_bbox.py --svg <figure>.svg --credits <figure>_credits.txt --assets-dir ./assets
   ```
4. Optionally delegate to the `figure-qa-reviewer` subagent for an independent audit.
5. Deliver:
   - `<figure>.svg` (editable master with live text preserved)
   - `<figure>.pdf` (with `--export-text-to-path` for print)
   - `<figure>.png` (`300 DPI`, white background)
   - `<figure>_credits.txt`
