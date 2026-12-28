# Inkscape Layers, MCP 2.0 Workflow & Export

## 4-Layer SVG Hierarchy (Bottom to Top)

1. `01_background` — Zone panels, subtle section fills, page guides.
2. `02_assets` — Imported SVG icons (`id="asset_<name>"`), uniformly scaled with locked aspect ratio.
3. `03_connectors` — Arrows, inhibitory T-bars, brackets, sequence/genome tracks.
4. `04_labels` — Typography, callouts, panel letters (`A`, `B`, `C`).

## Inkscape MCP (`inkscape-mcp` 2.0+) Best Practices

- **Live vs Headless**: Use `inkscape_live` when an Inkscape desktop window is open (D-Bus), or `inkscape_file` / `inkscape_vector` / `inkscape_analysis` headlessly.
- **Stable IDs**: Always assign meaningful `id` attributes (`asset_tcell`, `arrow_activation`, `label_panel_a`) so subsequent edits target exact elements.
- **Inkscape 1.4+ Rendering Pitfalls**:
  - Avoid `feDropShadow` (silently broken in Inkscape 1.4).
  - Set `inkscape:auto-region="false"` on custom SVG filters to prevent clipped filter bounds.
- **Visual Inspection Loop**: Call `inkscape_live` `rasterize` (or `inkscape_file` `convert` to PNG) after assembling layers and inspect the rendered image with `read_file`.

## Final Export Deliverables

1. **Editable Master**: `<figure>.svg` (live `<text>` preserved).
2. **Publication Vector**: `<figure>.pdf` exported with `--export-text-to-path` (never overwrite live text in `<figure>.svg`).
3. **Raster Preview / Slide**: `<figure>.png` at `300 DPI` with white background.
4. **Attributions**: `<figure>_credits.txt`.
