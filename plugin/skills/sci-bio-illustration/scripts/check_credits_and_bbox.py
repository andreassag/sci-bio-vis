#!/usr/bin/env python3
"""
Publication QA checker for sci-bio-vis SVG figures.
Validates:
  1. SVG XML syntax & presence of the 4 required layers (01_background..04_labels)
  2. Print-safe typography (>= 6.5 pt, sans-serif font family)
  3. Bounding-box text/icon overlaps via `inkscape --query-all` (when Inkscape is installed)
  4. `<figure>_credits.txt` completeness, CC BY-SA flagging, and `./assets/` coverage
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

REQUIRED_LAYERS = ("01_background", "02_assets", "03_connectors", "04_labels")
ALLOWED_SANS_FONTS = ("arial", "helvetica", "liberation sans", "dejavu sans", "sans-serif")
MIN_FONT_PT = 6.5


def parse_pt_size(raw: str) -> float | None:
    m = re.match(r"^\s*([0-9]+(?:\.[0-9]+)?)\s*(pt|px|mm)?\s*$", raw or "", re.IGNORECASE)
    if not m:
        return None
    val = float(m.group(1))
    unit = (m.group(2) or "px").lower()
    if unit == "pt":
        return val
    if unit == "px":
        return val * 0.75
    if unit == "mm":
        return val * 2.83465
    return val


def extract_style_prop(style: str, prop: str) -> str | None:
    m = re.search(rf"(?:^|;)\s*{re.escape(prop)}\s*:\s*([^;]+)", style or "", re.IGNORECASE)
    return m.group(1).strip() if m else None


def check_svg(svg_path: Path) -> tuple[list[str], list[str], dict[str, str]]:
    errors: list[str] = []
    warnings: list[str] = []
    info: dict[str, str] = {}

    try:
        tree = ET.parse(svg_path)
    except ET.ParseError as exc:
        return [f"Invalid SVG XML: {exc}"], warnings, info

    root = tree.getroot()
    layer_ids: set[str] = set()
    text_ids: set[str] = set()

    for elem in root.iter():
        tag = elem.tag.split("}")[-1]
        elem_id = elem.attrib.get("id", "")
        label = elem.attrib.get("{http://www.inkscape.org/namespaces/inkscape}label", "")
        if tag == "g":
            if elem_id:
                layer_ids.add(elem_id)
            if label:
                layer_ids.add(label)
        if tag in ("text", "tspan"):
            if elem_id:
                text_ids.add(elem_id)
            style = elem.attrib.get("style", "")
            fs_raw = elem.attrib.get("font-size") or extract_style_prop(style, "font-size")
            if fs_raw:
                pt = parse_pt_size(fs_raw)
                if pt is not None and pt < MIN_FONT_PT:
                    errors.append(f"Text element '{elem_id or tag}' has font-size {pt:.2f}pt (< {MIN_FONT_PT}pt floor).")
            ff_raw = elem.attrib.get("font-family") or extract_style_prop(style, "font-family")
            if ff_raw:
                ff_clean = ff_raw.strip("'\"").lower()
                if not any(allowed in ff_clean for allowed in ALLOWED_SANS_FONTS):
                    warnings.append(f"Text element '{elem_id or tag}' uses non-standard font '{ff_raw}'.")

    missing_layers = [layer for layer in REQUIRED_LAYERS if layer not in layer_ids]
    if missing_layers:
        errors.append(f"Missing required Inkscape layers: {', '.join(missing_layers)}")

    info["text_count"] = str(len(text_ids))
    return errors, warnings, info


def boxes_overlap(a: tuple[float, float, float, float], b: tuple[float, float, float, float], pad: float = 0.2) -> bool:
    ax, ay, aw, ah = a
    bx, by, bw, bh = b
    if aw <= 0 or ah <= 0 or bw <= 0 or bh <= 0:
        return False
    return (ax + pad < bx + bw) and (ax + aw - pad > bx) and (ay + pad < by + bh) and (ay + ah - pad > by)


def check_bboxes_with_inkscape(svg_path: Path) -> tuple[list[str], str]:
    ink_bin = os.environ.get("INKSCAPE_BIN") or shutil.which("inkscape")
    if not ink_bin:
        return [], "skipped (inkscape binary not found)"

    try:
        proc = subprocess.run(
            [ink_bin, "--query-all", str(svg_path)],
            capture_output=True,
            text=True,
            timeout=20,
            check=False,
        )
    except Exception as exc:
        return [], f"skipped ({exc})"

    if proc.returncode != 0:
        return [], f"skipped (inkscape exited {proc.returncode})"

    boxes: dict[str, tuple[float, float, float, float]] = {}
    for line in proc.stdout.splitlines():
        parts = line.strip().split(",")
        if len(parts) != 5:
            continue
        eid = parts[0]
        try:
            boxes[eid] = (float(parts[1]), float(parts[2]), float(parts[3]), float(parts[4]))
        except ValueError:
            continue

    warnings: list[str] = []
    asset_ids = [k for k in boxes if k.startswith("asset_")]
    label_ids = [k for k in boxes if k.startswith("label_") or k.startswith("text")]

    for lid in label_ids:
        for aid in asset_ids:
            if boxes_overlap(boxes[lid], boxes[aid]):
                warnings.append(f"Potential bounding-box overlap between '{lid}' and '{aid}'.")
    return warnings, f"checked {len(boxes)} elements"


def check_credits(credits_path: Path | None, assets_dir: Path | None) -> tuple[list[str], list[str]]:
    errors: list[str] = []
    warnings: list[str] = []

    if credits_path is None:
        return errors, warnings

    if not credits_path.exists():
        errors.append(f"Credits file not found: {credits_path}")
        return errors, warnings

    content = credits_path.read_text(encoding="utf-8")
    lines = [ln.strip() for ln in content.splitlines() if ln.strip() and not ln.strip().startswith("#")]
    logged_files: set[str] = set()

    for idx, ln in enumerate(lines, start=1):
        if ln.lower().startswith("filename |"):
            continue
        cols = [c.strip() for c in ln.split("|")]
        if len(cols) < 6:
            errors.append(f"{credits_path}:{idx}: expected 6 '|' columns (filename | source | author | URL/DOI | license | modified).")
            continue
        fname, _src, _author, _url, lic, _mod = cols[:6]
        logged_files.add(fname)
        if "by-sa" in lic.lower():
            warnings.append(f"{credits_path}:{idx}: '{fname}' uses ShareAlike license ({lic}); confirm user approval.")

    if assets_dir and assets_dir.is_dir():
        for asset in sorted(assets_dir.iterdir()):
            if asset.is_file() and asset.suffix.lower() in (".svg", ".png", ".jpg", ".jpeg"):
                if asset.name not in logged_files:
                    errors.append(f"Staged asset '{asset.name}' in {assets_dir} is missing from {credits_path}.")

    return errors, warnings


def main() -> int:
    parser = argparse.ArgumentParser(description="Audit sci-bio-vis SVG layers, typography, bboxes, and credits.")
    parser.add_argument("--svg", required=True, help="Path to working SVG file")
    parser.add_argument("--credits", help="Path to <figure>_credits.txt")
    parser.add_argument("--assets-dir", help="Path to staged ./assets directory")
    parser.add_argument("--no-credits", action="store_true", help="Skip credits file validation")
    parser.add_argument("--strict", action="store_true", help="Treat warnings as errors")
    parser.add_argument("--json", action="store_true", help="Emit JSON report")
    args = parser.parse_args()

    svg_path = Path(args.svg)
    if not svg_path.exists():
        print(f"[ERR] SVG not found: {svg_path}", file=sys.stderr)
        return 1

    errors, warnings, info = check_svg(svg_path)
    bbox_warnings, bbox_status = check_bboxes_with_inkscape(svg_path)
    warnings.extend(bbox_warnings)
    info["bbox_check"] = bbox_status

    if not args.no_credits:
        credits_path = Path(args.credits) if args.credits else svg_path.with_name(f"{svg_path.stem}_credits.txt")
        assets_dir = Path(args.assets_dir) if args.assets_dir else svg_path.parent / "assets"
        c_err, c_warn = check_credits(credits_path, assets_dir)
        errors.extend(c_err)
        warnings.extend(c_warn)

    passed = (len(errors) == 0) and (not args.strict or len(warnings) == 0)
    if args.json:
        print(json.dumps({"passed": passed, "errors": errors, "warnings": warnings, "info": info}, indent=2))
    else:
        print(f"=== sci-bio-vis QA: {svg_path} ===")
        print(f"BBox check: {bbox_status}")
        for w in warnings:
            print(f"[WARN] {w}")
        for e in errors:
            print(f"[ERR]  {e}", file=sys.stderr)
        print(f"Result: {'PASS' if passed else 'FAIL'} ({len(errors)} errors, {len(warnings)} warnings)")

    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
