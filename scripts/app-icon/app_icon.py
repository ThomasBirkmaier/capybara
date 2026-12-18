#!/usr/bin/env python3
"""Renders the app icons of every color scheme from the capybara mark's geometry (#959).

The mark's points live in one place, `CapybaraIOS/App/LaunchIntro/CapybaraMarkGeometry.swift`,
which the launch intro draws from. This script parses the Swift literals there, draws the same
line (Catmull-Rom runs, bars, eye, nose) into the icon's 1024 grid and writes one app icon set
per scheme into the asset catalog: light (accent fill, white line), dark (black, the scheme's
dark accent text as line) and tinted (grey line on near black, which iOS tints itself).

Standard library only (the macOS `python3` runs it): an anti-aliased distance rasterizer and a
small PNG writer. The output is deterministic, so `--check` can tell whether the committed icons
still match the geometry.

    python3 scripts/app-icon/app_icon.py            # writes the icon sets
    python3 scripts/app-icon/app_icon.py --check    # exits 1 when a set is missing or stale
"""

import argparse
import json
import math
import os
import re
import struct
import sys
import zlib

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
GEOMETRY_SWIFT = os.path.join(ROOT, "CapybaraIOS", "App", "LaunchIntro", "CapybaraMarkGeometry.swift")
ASSET_CATALOG = os.path.join(ROOT, "CapybaraIOS", "Assets.xcassets")

ICON_SIZE = 1024
# The mark sits in the icon's 1024 grid as in the design mockup:
# translate(512 527) scale(1.18) translate(-510 -542), line 24 wide before the scale.
MARK_SCALE = 1.18
MARK_ANCHOR = (510.0, 542.0)
ICON_ANCHOR = (512.0, 527.0)
ICON_LINE_WIDTH = 24.0
# Curve flattening: line pieces per Catmull-Rom segment and per quadratic corner or eye.
CURVE_STEPS = 12

WHITE = "#FFFFFF"
BLACK = "#000000"
# Tinted: iOS takes the luminance and tints it, so one grey line on near black serves all schemes.
TINTED_BACKGROUND = "#1C1C1E"
TINTED_LINE = "#BDBDC2"


class Scheme:
    """One color scheme's icon: its set name and the colors of its light and dark variant."""

    def __init__(self, raw_value, icon_set, light_fill, dark_line, light_line=WHITE):
        self.raw_value = raw_value
        self.icon_set = icon_set
        self.light_fill = light_fill
        self.light_line = light_line
        self.dark_line = dark_line


# Light fill = the scheme's light accent (Graphite: its near-black ink), dark line = the scheme's
# dark accent text. The raw values are the color scheme's stored values; Lavender is the
# primary icon (`AppIcon`), the others are alternate icons named in the build settings.
SCHEMES = [
    Scheme("lavender", "AppIcon", light_fill="#5B47E0", dark_line="#AA9DFF"),
    Scheme("graphite", "AppIcon-Graphite", light_fill="#141414", dark_line="#F4F4F4"),
    Scheme("fjord", "AppIcon-Fjord", light_fill="#0A6A7B", dark_line="#5CCBDD"),
    Scheme("moss", "AppIcon-Moss", light_fill="#2C6A43", dark_line="#7BD09A"),
    Scheme("ember", "AppIcon-Ember", light_fill="#C2410C", dark_line="#FF8C57"),
]

APPEARANCES = ("light", "dark", "tinted")


# --- Geometry ---------------------------------------------------------------------------------

class GeometryError(ValueError):
    """The Swift file no longer has the shape this parser reads."""


_NUMBER = r"-?\d+(?:\.\d+)?"


def _search(pattern, text, what):
    match = re.search(pattern, text, re.S)
    if match is None:
        raise GeometryError("CapybaraMarkGeometry: %s not found" % what)
    return match


def _number(name, text):
    return float(_search(r"static let %s(?:\s*:\s*\w+)?\s*=\s*(%s)\b" % (name, _NUMBER), text, name).group(1))


def _point(name, text):
    match = _search(
        r"static let %s\s*=\s*CGPoint\(\s*x:\s*(%s)\s*,\s*y:\s*(%s)\s*\)" % (name, _NUMBER, _NUMBER), text, name
    )
    return (float(match.group(1)), float(match.group(2)))


def _size(name, text):
    match = _search(
        r"static let %s\s*=\s*CGSize\(\s*width:\s*(%s)\s*,\s*height:\s*(%s)\s*\)" % (name, _NUMBER, _NUMBER),
        text, name,
    )
    return (float(match.group(1)), float(match.group(2)))


def _run(name, text):
    body = _search(r"static let %s\s*:\s*\[\(CGFloat,\s*CGFloat\)\]\s*=\s*\[(.*?)\]" % name, text, name).group(1)
    points = [(float(x), float(y)) for x, y in re.findall(r"\(\s*(%s)\s*,\s*(%s)\s*\)" % (_NUMBER, _NUMBER), body)]
    if len(points) < 2:
        raise GeometryError("CapybaraMarkGeometry: %s has fewer than two points" % name)
    return points


def _bars(text):
    body = _search(r"static let bars\s*=\s*\[(.*?)\]", text, "bars").group(1)
    bars = []
    for left, right, top in re.findall(
        r"Bar\(\s*left:\s*(%s)\s*,\s*right:\s*(%s)\s*,\s*top:\s*(%s)\s*\)" % (_NUMBER, _NUMBER, _NUMBER), body
    ):
        bars.append({"left": float(left), "right": float(right), "top": float(top)})
    if not bars:
        raise GeometryError("CapybaraMarkGeometry: no bars")
    return bars


def parse_geometry(text):
    """The mark's geometry from the Swift source of `CapybaraMarkGeometry`."""
    return {
        "runs": [_run("back", text), _run("ear", text), _run("head", text)],
        "eye": (_point("eyeStart", text), _point("eyeControl", text), _point("eyeEnd", text)),
        "nose_center": _point("noseCenter", text),
        "nose_radii": _size("noseRadii", text),
        "nose_degrees": _number("noseDegrees", text),
        "bars": _bars(text),
        "baseline": _number("baseline", text),
        "bar_corner_radius": _number("barCornerRadius", text),
    }


def load_geometry(path=GEOMETRY_SWIFT):
    with open(path, encoding="utf-8") as handle:
        return parse_geometry(handle.read())


# --- Paths as polylines (in the mark's grid) ---------------------------------------------------

def _cubic(p0, c1, c2, p1, steps):
    out = []
    for step in range(1, steps + 1):
        t = step / steps
        u = 1 - t
        out.append((
            u * u * u * p0[0] + 3 * u * u * t * c1[0] + 3 * u * t * t * c2[0] + t * t * t * p1[0],
            u * u * u * p0[1] + 3 * u * u * t * c1[1] + 3 * u * t * t * c2[1] + t * t * t * p1[1],
        ))
    return out


def _quad(p0, control, p1, steps):
    out = []
    for step in range(1, steps + 1):
        t = step / steps
        u = 1 - t
        out.append((
            u * u * p0[0] + 2 * u * t * control[0] + t * t * p1[0],
            u * u * p0[1] + 2 * u * t * control[1] + t * t * p1[1],
        ))
    return out


def _catmull_rom(points, steps):
    """Uniform Catmull-Rom through `points` as cubic Béziers, ends clamped (as in the app)."""
    last = len(points) - 1
    out = []
    for index in range(last):
        before = points[max(index - 1, 0)]
        start = points[index]
        end = points[index + 1]
        after = points[min(index + 2, last)]
        c1 = (start[0] + (end[0] - before[0]) / 6, start[1] + (end[1] - before[1]) / 6)
        c2 = (end[0] - (after[0] - start[0]) / 6, end[1] - (after[1] - start[1]) / 6)
        out.extend(_cubic(start, c1, c2, end, steps))
    return out


def mark_polylines(geometry, steps=CURVE_STEPS):
    """The stroked parts of the mark as polylines: outline, bars at full height, eye."""
    outline = [geometry["runs"][0][0]]
    for run in geometry["runs"]:
        outline.append(run[0])
        outline.extend(_catmull_rom(run, steps))
    lines = [outline]
    base = geometry["baseline"]
    bars = geometry["bars"]
    for index, bar in enumerate(bars):
        left, right, top = bar["left"], bar["right"], bar["top"]
        radius = min(geometry["bar_corner_radius"], (base - top) / 2, (right - left) / 2)
        line = [(bars[index - 1]["right"], base)] if index > 0 else []
        line += [(left, base), (left, top + radius)]
        line += _quad((left, top + radius), (left, top), (left + radius, top), steps)
        line.append((right - radius, top))
        line += _quad((right - radius, top), (right, top), (right, top + radius), steps)
        line.append((right, base))
        lines.append(line)
    eye_start, eye_control, eye_end = geometry["eye"]
    lines.append([eye_start] + _quad(eye_start, eye_control, eye_end, steps))
    return lines


# --- Rasterizing ------------------------------------------------------------------------------

def _to_pixels(point, size):
    factor = size / ICON_SIZE
    return (
        (ICON_ANCHOR[0] + MARK_SCALE * (point[0] - MARK_ANCHOR[0])) * factor,
        (ICON_ANCHOR[1] + MARK_SCALE * (point[1] - MARK_ANCHOR[1])) * factor,
    )


def _stroke_segment(mask, size, a, b, half):
    """Raises `mask` to the coverage of a round-capped segment a → b of half width `half`."""
    reach = half + 1.0
    x0 = max(int(math.floor(min(a[0], b[0]) - reach)), 0)
    x1 = min(int(math.ceil(max(a[0], b[0]) + reach)), size - 1)
    y0 = max(int(math.floor(min(a[1], b[1]) - reach)), 0)
    y1 = min(int(math.ceil(max(a[1], b[1]) + reach)), size - 1)
    dx = b[0] - a[0]
    dy = b[1] - a[1]
    length2 = dx * dx + dy * dy
    edge = half + 0.5
    for y in range(y0, y1 + 1):
        py = y + 0.5 - a[1]
        row = y * size
        for x in range(x0, x1 + 1):
            px = x + 0.5 - a[0]
            if length2 > 0:
                t = (px * dx + py * dy) / length2
                if t < 0:
                    t = 0.0
                elif t > 1:
                    t = 1.0
                ex = px - t * dx
                ey = py - t * dy
            else:
                ex, ey = px, py
            coverage = edge - math.sqrt(ex * ex + ey * ey)
            if coverage > 0:
                if coverage > 1:
                    coverage = 1.0
                if coverage > mask[row + x]:
                    mask[row + x] = coverage


def _fill_ellipse(mask, size, center, radii, degrees):
    """Raises `mask` to the coverage of a filled ellipse turned by `degrees` about its centre."""
    a, b = radii
    angle = math.radians(degrees)
    cos_a, sin_a = math.cos(angle), math.sin(angle)
    reach = max(a, b) + 1.0
    x0 = max(int(math.floor(center[0] - reach)), 0)
    x1 = min(int(math.ceil(center[0] + reach)), size - 1)
    y0 = max(int(math.floor(center[1] - reach)), 0)
    y1 = min(int(math.ceil(center[1] + reach)), size - 1)
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            px = x + 0.5 - center[0]
            py = y + 0.5 - center[1]
            u = px * cos_a + py * sin_a
            v = -px * sin_a + py * cos_a
            implicit = (u / a) ** 2 + (v / b) ** 2 - 1
            gradient = 2 * math.sqrt((u / (a * a)) ** 2 + (v / (b * b)) ** 2)
            distance = implicit / gradient if gradient > 0 else -min(a, b)
            coverage = 0.5 - distance
            if coverage > 0:
                if coverage > 1:
                    coverage = 1.0
                index = y * size + x
                if coverage > mask[index]:
                    mask[index] = coverage


def render_mask(geometry, size=ICON_SIZE):
    """The mark's coverage (0…255 per pixel, row by row) on a `size` square icon."""
    mask = [0.0] * (size * size)
    half = ICON_LINE_WIDTH * MARK_SCALE * size / ICON_SIZE / 2
    for line in mark_polylines(geometry):
        pixels = [_to_pixels(point, size) for point in line]
        for start, end in zip(pixels, pixels[1:]):
            _stroke_segment(mask, size, start, end, half)
    factor = MARK_SCALE * size / ICON_SIZE
    radii = geometry["nose_radii"]
    _fill_ellipse(
        mask, size, _to_pixels(geometry["nose_center"], size),
        (radii[0] * factor, radii[1] * factor), geometry["nose_degrees"],
    )
    return bytes(int(round(value * 255)) for value in mask)


# --- Colors and PNG ---------------------------------------------------------------------------

def parse_hex(color):
    match = re.fullmatch(r"#([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})", color)
    if match is None:
        raise ValueError("not a #RRGGBB color: %s" % color)
    return tuple(int(part, 16) for part in match.groups())


def compose(mask, background, line):
    """RGB bytes: `line` over `background`, by the mask's coverage."""
    back = parse_hex(background)
    fore = parse_hex(line)
    pixels = bytearray(len(mask) * 3)
    for channel in range(3):
        table = bytes(
            int(round(back[channel] + (fore[channel] - back[channel]) * alpha / 255)) for alpha in range(256)
        )
        pixels[channel::3] = mask.translate(table)
    return bytes(pixels)


def png_bytes(rgb, size):
    """An 8-bit RGB PNG without alpha (an app icon must be opaque)."""
    stride = size * 3
    raw = b"".join(b"\x00" + rgb[row * stride:(row + 1) * stride] for row in range(size))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    header = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")


def png_size(data):
    """Width and height from a PNG's header."""
    if data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise ValueError("not a PNG")
    return struct.unpack(">II", data[16:24])


# --- Icon sets --------------------------------------------------------------------------------

def variant_colors(scheme, appearance):
    """(background, line) of a scheme's icon in an appearance."""
    if appearance == "light":
        return scheme.light_fill, scheme.light_line
    if appearance == "dark":
        return BLACK, scheme.dark_line
    if appearance == "tinted":
        return TINTED_BACKGROUND, TINTED_LINE
    raise ValueError(appearance)


def file_name(scheme, appearance):
    return "%s-%s.png" % (scheme.icon_set, appearance.capitalize())


def contents_json(scheme):
    """The set's Contents.json: one 1024 image per appearance (Xcode's single-size format)."""
    images = []
    for appearance in APPEARANCES:
        image = {}
        if appearance != "light":
            image["appearances"] = [{"appearance": "luminosity", "value": appearance}]
        image.update({
            "filename": file_name(scheme, appearance),
            "idiom": "universal",
            "platform": "ios",
            "size": "%dx%d" % (ICON_SIZE, ICON_SIZE),
        })
        images.append(image)
    document = {"images": images, "info": {"author": "xcode", "version": 1}}
    return json.dumps(document, indent=2, separators=(",", " : ")) + "\n"


def icon_files(geometry, size=ICON_SIZE):
    """Every file of every set: {relative path: bytes}."""
    mask = render_mask(geometry, size)
    files = {}
    for scheme in SCHEMES:
        folder = scheme.icon_set + ".appiconset"
        files[os.path.join(folder, "Contents.json")] = contents_json(scheme).encode("utf-8")
        for appearance in APPEARANCES:
            background, line = variant_colors(scheme, appearance)
            files[os.path.join(folder, file_name(scheme, appearance))] = png_bytes(compose(mask, background, line), size)
    return files


def png_pixels(data):
    """Width, height and the unfiltered rows of a PNG this script wrote (IDAT inflated)."""
    width, height = png_size(data)
    position, idat = 8, b""
    while position < len(data):
        (length,) = struct.unpack(">I", data[position:position + 4])
        kind = data[position + 4:position + 8]
        if kind == b"IDAT":
            idat += data[position + 8:position + 8 + length]
        position += 12 + length
    return width, height, zlib.decompress(idat)


def same_file(old, new, tolerance=2):
    """Equal bytes, or for PNGs equal pixels within `tolerance` per channel: another zlib or libm
    (the Mac's python3) may deflate differently or round an edge pixel the other way."""
    if old == new:
        return True
    try:
        old_w, old_h, old_raw = png_pixels(old)
        new_w, new_h, new_raw = png_pixels(new)
    except (ValueError, zlib.error, struct.error):
        return False
    if (old_w, old_h) != (new_w, new_h) or len(old_raw) != len(new_raw):
        return False
    return all(abs(a - b) <= tolerance for a, b in zip(old_raw, new_raw))


def stale_files(files, catalog):
    """The relative paths whose file in `catalog` is missing or differs."""
    stale = []
    for path, data in sorted(files.items()):
        full = os.path.join(catalog, path)
        try:
            with open(full, "rb") as handle:
                if same_file(handle.read(), data):
                    continue
        except OSError:
            pass
        stale.append(path)
    return stale


def write_files(files, catalog):
    sets = {path.split(os.sep)[0] for path in files}
    for folder in sorted(sets):
        target = os.path.join(catalog, folder)
        os.makedirs(target, exist_ok=True)
        expected = {os.path.basename(path) for path in files if path.split(os.sep)[0] == folder}
        # A set holds only what this script writes; a former icon file would linger in the app.
        for name in os.listdir(target):
            if name not in expected:
                os.remove(os.path.join(target, name))
    for path, data in sorted(files.items()):
        with open(os.path.join(catalog, path), "wb") as handle:
            handle.write(data)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--check", action="store_true", help="only compare, exit 1 when an icon is stale")
    parser.add_argument("--catalog", default=ASSET_CATALOG, help="the asset catalog to write into")
    parser.add_argument("--geometry", default=GEOMETRY_SWIFT, help="CapybaraMarkGeometry.swift")
    args = parser.parse_args(argv)
    files = icon_files(load_geometry(args.geometry))
    if args.check:
        stale = stale_files(files, args.catalog)
        for path in stale:
            print("stale: %s" % path)
        return 1 if stale else 0
    write_files(files, args.catalog)
    print("wrote %d icon sets into %s" % (len(SCHEMES), os.path.relpath(args.catalog, ROOT)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
