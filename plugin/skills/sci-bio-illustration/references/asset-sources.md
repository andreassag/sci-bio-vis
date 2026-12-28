# Scientific Asset Sources & BioCartoon Cache

## Library Matrix

| Library | Code | Native SVG? | Best Used For | Licensing Notes |
| :--- | :--- | :--- | :--- | :--- |
| **BioIcons** | `BI` | Yes | Flat schematic biology, microbes, labware, bioinformatics | Per-icon (`CC0`, `MIT`, `BSD`, `CC BY`, `CC BY-SA`). Avoid `CC BY-SA` unless approved. |
| **NIAID BioArt** | `BA` | Yes | High-detail pathogens, cells, immune system, lab equipment | Mostly Public Domain; check `credit` per item. |
| **SciDraw** | `SD` | Yes (some PNG) | Model organisms, experimental setups, clean line-art | `CC BY 4.0` or `CC0` with Zenodo DOI to cite. |
| **Reactome** | `RE` | Yes | Molecular pathways, signaling, receptors | Uniform `CC BY 4.0` (CSHL, OICR, EBI). |
| **DBCLS TogoTV** | `TO` | Yes | Organisms, organs, cells, lab equipment | `CC BY 4.0`. |
| **PhyloPic** | `PP` | Yes | Organism silhouettes (search scientific name/genus) | `CC0`, `CC BY`, `CC BY-SA 3.0`, `PD`. |
| **Health Icons** | `HI` | Yes | Clinical & public-health symbols | `CC0`. |
| **Servier SMART** | `SV` | No (PNG/PPTX) | Anatomy, organelles, cellular biology | `CC BY 4.0`; state "adapted from" if recolored. |

## Cache-First Lookup

Check local BioCartoon cache directories before downloading over HTTPS:
- **Linux / macOS**: `~/.cache/sci-bio-vis/asset-cache/`
- **Windows**: `%LOCALAPPDATA%\sci-bio-vis\asset-cache\`
- **Inside Containers**: `/data/assets/`

## Useful BioCartoon MCP & CLI Patterns

- **MCP**: `search_assets`, `preview_assets`, `get_asset`, `asset_svg`, `render_assets`, `sql_query`, `db_schema`
- **CLI**:
  ```bash
  biocartoon search "mitochondria" --file-type svg --license CC0-1.0 --license PD --license CC-BY-4.0 --json
  biocartoon get BA001199 --json
  biocartoon fetch BA001199 --svg --out ./assets/
  ```

## `<figure>_credits.txt` Format

Log one line per imported asset:
```text
filename | source | author | URL/DOI | license | modified
```
