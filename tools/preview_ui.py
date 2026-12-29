"""Capture settings through their Lua code, using invented spells and a mock UI.

Run python -B tools/preview_ui.py with LUA51 set. Add --check to verify the
SVGs and offline viewer without writing files. No client or art required.
Optional --png uses Node and a local sharp installation (or PREVIEW_SHARP).
To check an unpacked build set SHIFT_SOURCE to the directory containing the TOC.
"""

import argparse
from html import escape
import json
from math import isfinite
import os
from pathlib import Path
import re
from struct import unpack
import subprocess
import sys
from xml.etree import ElementTree as ET

if __package__:
    from . import preview_gallery
else:
    import preview_gallery

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "evidence" / "ui"
PAGES = tuple(preview_gallery.SCREENS)
PAGE_TITLES = {"first": "First open", "clicks": "Click assignments", "bars": "Bar layout",
               "mouse": "Mouse 4 and Mouse 5", "review": "Review changes",
               "ranks": "New spell ranks", "signals": "Optional signals",
               "replace": "Confirm a replacement", "cleanse": "Cleanse clicks",
               "auras": "Aura tracking", "cleansekey": "Remap a cleanse", "priority": "Personal dispel order",
               "readouts": "Readouts and raid preview", "position": "Visibility and position",
               "practice": "Practice click", "status": "Status"}
STRATA = ("WORLD", "BACKGROUND", "LOW", "MEDIUM", "HIGH", "DIALOG", "FULLSCREEN",
          "FULLSCREEN_DIALOG", "TOOLTIP")
LAYERS = ("BACKGROUND", "BORDER", "ARTWORK", "OVERLAY", "HIGHLIGHT")
FONT = "Segoe UI, Arial, sans-serif"


def addon_manifest():
    source = os.getenv("SHIFT_SOURCE")
    if source:
        manifests = list((ROOT / source).glob("*.toc"))
        if len(manifests) != 1:
            raise ValueError("SHIFT_SOURCE must point to the folder containing one TOC")
        return manifests[0]
    manifests = list((ROOT / "src").glob("*/*.toc"))
    if len(manifests) != 1 or manifests[0].stem != manifests[0].parent.name:
        raise ValueError("expected one src/<ID>/<ID>.toc")
    return manifests[0]


def addon_id():
    return addon_manifest().stem


def project_title():
    toc = addon_manifest()
    for line in toc.read_text(encoding="utf-8-sig").splitlines():
        if line.startswith("## Title:"):
            return line.partition(":")[2].strip()
    return toc.stem


def visible_text(rows):
    labels = []
    for row in sorted(rows, key=draw_order):
        if row.get("modalStart"):
            labels.clear()
        if row.get("text") and row["alpha"] > 0 and row["layer"] != "HIGHLIGHT":
            labels.append((row["y"], row["x"], row["text"]))
    return [item[2] for item in sorted(labels)]


def raster(svg):
    process = subprocess.run(["node", "tools/preview_raster.cjs"], cwd=ROOT, input=svg,
                             capture_output=True, timeout=20)
    if process.returncode:
        raise ValueError("PNG rendering failed. Set PREVIEW_SHARP to your local sharp directory.\n"
                         + process.stderr.decode("utf-8", "replace"))
    png = process.stdout
    if (len(png) < 24 or not png.startswith(b"\x89PNG\r\n\x1a\n")
            or unpack(">II", png[16:24]) != (1280, 800)):
        raise ValueError("expected a 1280 x 800 PNG")
    return png


def inspect_page(lua, page, width=1280, height=800):
    process = subprocess.run([lua, "tests/preview_host.lua", page, str(width), str(height), addon_id()],
                             cwd=ROOT, capture_output=True, text=True, encoding="utf-8", timeout=10)
    if process.returncode:
        raise ValueError(f"{page} capture failed\n{process.stderr or process.stdout}")
    records = [json.loads(line) for line in process.stdout.splitlines()]
    expected = {"kind": "viewport", "page": page, "width": width, "height": height}
    if not records or records.pop(0) != expected:
        raise ValueError(f"{page} emitted invalid viewport")
    if not any(row.get("text") for row in records):
        raise ValueError(f"{page} is blank")
    return records


def draw_order(row):
    return (STRATA.index(row["strata"]), row["level"], row["frame"],
            LAYERS.index(row["layer"]), row["sub"], row["order"])


def css_color(row):
    values = [max(0, min(255, round(row[k] * 255))) for k in "rgb"]
    return "#{:02x}{:02x}{:02x}".format(*values)


def measure(text, size):
    """Approximate text width, in pixels. Do not consult an installed font."""
    def advance(ch):
        if ch in ".,:;'!|iIl ":
            return .26
        if ch in "ftj()r[]":
            return .34
        if ch in "MWmw@%":
            return .84
        if ch.isupper():
            return .64
        if ch.isdigit():
            return .55
        if ch.isascii():
            return .52
        return .75
    return sum(advance(c) for c in text) * size


def lines_for(text, size, width, wrap):
    # Allow half a glyph for differences between the estimated width and
    # browsers' default fonts. Keep unwrapped UI labels at their actual width.
    if wrap:
        width = max(1, width - size * .55)
    for paragraph in text.split("\n"):
        if not wrap or measure(paragraph, size) <= width:
            yield paragraph
            continue
        line = ""
        for word in paragraph.split():
            candidate = f"{line} {word}" if line else word
            if line and measure(candidate, size) > width:
                yield line
                line = word
            else:
                line = candidate
        yield line


def overlaps(left, top, right, bottom, previous):
    x1, y1, x2, y2, _ = previous
    return min(x2, right) - max(x1, left) > 3 and min(y2, bottom) - max(y1, top) > 4


def label(row, inside, warnings, occupied):
    size, width, height = row["font"], row["w"], row["h"]
    h = row["justify"]
    x = row["x"] + {"LEFT": 0, "CENTER": .5, "RIGHT": 1}[h] * width
    anchor = {"LEFT": "start", "CENTER": "middle", "RIGHT": "end"}[h]
    text = re.sub(r"\|c[A-Fa-f0-9]{8}|\|r", "", row["text"])
    lines = list(lines_for(text, size, width, row.get("wrap", True)))
    leading = size * 1.17
    y = row["y"] + {"TOP": 0, "MIDDLE": .5, "BOTTOM": 1}[row["vertical"]] * (
        height - leading * len(lines)) + size * .92
    if leading * len(lines) > height + max(2, size * .2):
        warnings.append(f"{text!r} needs {leading * len(lines):.0f}px height in {height:.0f}px")
    for line in lines:
        needed = measure(line, size)
        if needed > width + 2:
            warnings.append(f"{line!r} needs ~{needed:.0f}px width in {width:.0f}px")
        if line:
            extent = min(needed, width)
            left = x - {"LEFT": 0, "CENTER": .5, "RIGHT": 1}[h] * extent
            bounds = (left, y - size * .76, left + extent, y + size * .16)
            for prior in occupied:
                if overlaps(*bounds, prior):
                    warnings.append(f"{line!r} may overlap {prior[4]!r}")
            occupied.append((*bounds, line))
            inside.append(f'<text xml:space="preserve" x="{x:g}" y="{y:g}" font-size="{size:g}" '
                          f'text-anchor="{anchor}">{escape(line, quote=False)}</text>')
        y += leading


def render(page, rows, width=1280, height=800):
    """Use the controls' own coordinates and colors. Do not invent UI elements."""
    warnings, definitions, body, occupied = [], [], [], []
    for row in sorted(rows, key=draw_order):
        if "r" not in row or row["alpha"] <= 0 or row["layer"] == "HIGHLIGHT":
            continue
        if row.get("text") == "":
            continue
        x, y, w, h = (row[k] for k in ("x", "y", "w", "h"))
        if not all(isfinite(n) for n in (x, y, w, h)) or w < 0 or h < 0:
            raise ValueError(f"{page} has an invalid rectangle {row}")
        if not w or not h:
            continue
        if min(x, y, width - x - w, height - y - h) < -1:
            warnings.append(f"{row.get('text') or row['kind']!r} outside {width}×{height} viewport")
        rect = f'x="{x:g}" y="{y:g}" width="{w:g}" height="{h:g}"'
        inside, clip = [], ""
        if row.get("modalStart"):
            # A confirmation intentionally obscures the page below it. Check
            # the dialog for collisions independently of that underlying page.
            occupied.clear()
        if "text" in row:
            identifier = f"clip{row['order']}"
            # Avoid cutting off subpixel antialiasing at justified text edges.
            definitions.append(f'<clipPath id="{identifier}"><rect x="{x-1:g}" y="{y:g}" '
                               f'width="{w+2:g}" height="{h:g}"/></clipPath>')
            clip = f' clip-path="url(#{identifier})"'
            label(row, inside, warnings, occupied)
        elif row.get("icon"):
            # Use a uniform neutral marker, never client art or an inferred spell icon.
            cx, cy, radius = x + w / 2, y + h / 2, min(w, h) / 5
            inside.append(f'<rect {rect} fill="#344453"/>')
            inside.append(f'<circle cx="{cx:g}" cy="{cy:g}" r="{radius:g}" fill="#a3afbc"/>')
        else:
            if row["alpha"] > .95:
                for prior in occupied:
                    if overlaps(x, y, x + w, y + h, prior):
                        warnings.append(f"{row['kind']} {row['order']} may cover {prior[4]!r}")
            inside.append(f'<rect {rect}/>')
        body.append(f'<g fill="{css_color(row)}" opacity="{row["alpha"]:g}"{clip}>'
                    + "".join(inside) + "</g>")
    if not body:
        raise ValueError(f"{page} has no visible content")
    header = f"Offline sample UI · {PAGE_TITLES[page]}"
    header_y = 32 if page == "ranks" else 52
    note = "Sample data only. Fonts may look different in game."
    if any(row.get("icon") for row in rows):
        note += " Dots stand in for spell icons."
    parts = [
        '<?xml version="1.0" encoding="UTF-8"?>',
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" '
        f'viewBox="0 0 {width} {height}" font-family="{FONT}" role="img" '
        'aria-labelledby="title info">',
        f'<title id="title">{header}</title><desc id="info">{note}</desc>',
        '<defs>', *definitions, '</defs>',
        '<rect width="100%" height="100%" fill="#0d131b"/>',
        f'<text x="{width / 2:g}" y="{header_y}" text-anchor="middle" fill="#ccdae7" '
        f'font-weight="600" font-size="16">{header}</text>',
        *body,
        f'<text x="{width / 2:g}" y="{height - 40}" text-anchor="middle" '
        f'fill="#a7b7c5" font-size="14">{note}</text>',
        '</svg>', '',
    ]
    data = "\n".join(parts).encode("utf-8")
    ET.fromstring(data)
    return data, warnings


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua", default=os.getenv("LUA51", "lua51"))
    parser.add_argument("--check", action="store_true", help="compare against saved captures")
    parser.add_argument("--strict", action="store_true", help="fail on approximate text or viewport warnings")
    parser.add_argument("--compact", action="store_true", help="also check the layout at 800 x 600")
    parser.add_argument("--png", action="store_true", help="include PNGs via local Node and sharp")
    args = parser.parse_args()
    subprocess.run([args.lua, "tests/preview_host.lua", "--widgets", addon_id()],
                   cwd=ROOT, check=True, timeout=10)
    results, issues, signatures, transcripts = {}, [], {}, {}
    for page in PAGES:
        rows = inspect_page(args.lua, page)
        data, warnings = render(page, rows)
        signature = tuple((row["text"], row["x"], row["y"]) for row in rows if row.get("text"))
        if signature in signatures:
            raise ValueError(f"{page} displays the same controls as {signatures[signature]}")
        signatures[signature] = page
        results[page] = data
        transcripts[page] = visible_text(rows)
        print(f"{page:9s} {len(rows):4d} visible widgets and regions, {len(data):6d} SVG bytes")
        for message in warnings:
            issues.append(f"{page}: {message}")
        if args.compact:
            compact = inspect_page(args.lua, page, 800, 600)
            _, compact_warnings = render(page, compact, 800, 600)
            issues.extend(f"{page} at 800x600: {message}" for message in compact_warnings)
    for message in issues:
        print(message, file=sys.stderr)
    if args.strict and issues:
        raise ValueError(f"{len(issues)} possible layout issues")
    outputs = {f"{page}.svg": data for page, data in results.items()}
    outputs["index.html"] = preview_gallery.build(project_title(), results, transcripts)
    if args.png:
        outputs.update({f"{page}.png": raster(data) for page, data in results.items()})
    if not args.check:
        OUTPUT.mkdir(parents=True, exist_ok=True)
    for filename, data in outputs.items():
        path = OUTPUT / filename
        if args.check:
            if not path.is_file() or path.read_bytes() != data:
                raise ValueError(f"missing or stale {path.name}")
        else:
            path.write_bytes(data)
    print(f"Offline settings captures {'verified' if args.check else 'written'} in {OUTPUT}")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.SubprocessError) as err:
        sys.exit(str(err))
