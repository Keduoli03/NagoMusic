"""Build the OS4 icon subset from the pinned flutter_miuix package (requires fonttools)."""
import json
import re
from pathlib import Path
from urllib.parse import urlparse
from urllib.request import url2pathname

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.svgLib.path import parse_path

root = Path(__file__).resolve().parents[1]
config = root / ".dart_tool/package_config.json"
package = next(p for p in json.loads(config.read_text())["packages"] if p["name"] == "flutter_miuix")
uri = urlparse(package["rootUri"])
base = config.parent / url2pathname(uri.path)
source = (base / "lib/src/theme/miuix/icon/miuix_os4_icons.dart").read_text(encoding="utf8")
groups = dict(re.findall(r"^  '(\w+)': \[(.*?)^  \]", source, re.M | re.S))
extended_source = (base / "lib/src/theme/miuix/icon/miuix_extended_icons.dart").read_text(encoding="utf8")
extended_groups = dict(re.findall(r"^  '(\w+)': \[(.*?)^  \]", extended_source, re.M | re.S))
declarations = (root / "lib/app/theme/app_icons.dart").read_text(encoding="utf8")
entries = re.findall(r"IconData\(\s*(0x[\da-f]+),\s*fontFamily: _os4[^)]*\);\s*// (\w+)/(regular|demibold)", declarations, re.S)
assert entries and len(entries) == declarations.count("fontFamily: _os4"), "Incomplete glyph declarations"
glyphs = {".notdef": TTGlyphPen(None).glyph()}
metrics = {".notdef": (1024, 0)}
cmap = {}
for code, name, weight in entries:
    variants = re.findall(r"_Glyph\(\s*([\d.]+),\s*([-\d.]+),\s*(?:true|false),\s*'([^']+)'", groups.get(name, ""))
    variant = 2 if weight == "regular" else 4
    direction = 1
    if variants:
        viewport, offset, path = variants[variant]
    else:
        viewport, flip, path = re.findall(r"_W\(([\d.]+), (true|false), '([^']+)'", extended_groups[name])[variant]
        offset = 0
        direction = 1 if flip == "true" else -1
    scale = 1024 / float(viewport)
    pen = TTGlyphPen(None)
    parse_path(path, TransformPen(Cu2QuPen(pen, 0.5, reverse_direction=False),
                                   (scale, 0, 0, direction * scale, float(offset) * scale, 0 if direction == 1 else 1024)))
    glyph = pen.glyph()
    key = name + "." + weight
    glyphs[key] = glyph
    metrics[key] = (1024, min(x for x, y in glyph.coordinates))
    cmap[int(code, 16)] = key

font = FontBuilder(1024, isTTF=True)
font.setupGlyphOrder(list(glyphs))
font.setupCharacterMap(cmap)
font.setupGlyf(glyphs)
font.setupHorizontalMetrics(metrics)
font.setupHorizontalHeader(ascent=1024, descent=0)
font.setupNameTable({"familyName": "Nago Miuix OS4", "styleName": "Regular",
                     "psName": "NagoMiuixOS4", "fullName": "Nago Miuix OS4",
                     "description": "Subset converted from flutter_miuix OS4 vector icons, Apache-2.0."})
font.setupOS2(sTypoAscender=1024, sTypoDescender=0, usWinAscent=1024, usWinDescent=0)
font.setupPost()
font.font["head"].created = font.font["head"].modified = 3800000000
destination = root / "assets/fonts"
destination.mkdir(exist_ok=True)
font.save(destination / "miuix_os4.ttf")
(destination / "LICENSE-miuix.txt").write_bytes((base / "LICENSE").read_bytes())
