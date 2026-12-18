"""Tests of app_icon.py, run by "Mac checks" with the Mac's python3 (3.9):
python3 -m unittest discover -s scripts/app-icon -t scripts/app-icon"""

import json
import os
import shutil
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

import app_icon  # noqa: E402

SAMPLE = """
nonisolated enum CapybaraMarkGeometry {
    static let viewBox = CGRect(x: 150, y: 175, width: 730, height: 730)
    static let lineWidth: CGFloat = 20
    static let baseline: CGFloat = 863
    static let back: [(CGFloat, CGFloat)] = [
        (305, 863), (290.9, 863.1),
        (370, 317)
    ]
    static let ear: [(CGFloat, CGFloat)] = [(370, 317), (446, 263)]
    static let head: [(CGFloat, CGFloat)] = [(446, 263), (500.5, 300), (607, 863)]
    static let eyeStart = CGPoint(x: 522, y: 360)
    static let eyeControl = CGPoint(x: 559.5, y: 382)
    static let eyeEnd = CGPoint(x: 597, y: 364.5)
    static let noseCenter = CGPoint(x: 781.8, y: 407.2)
    static let noseRadii = CGSize(width: 22, height: 15.4)
    static let noseDegrees: Double = 47
    static let bars = [
        Bar(left: 305, right: 376.5, top: 701.6),
        Bar(left: 419, right: 488, top: 619.5)
    ]
    static let barCornerRadius: CGFloat = 28
}
"""


class GeometryParserTests(unittest.TestCase):

    def test_parses_every_literal_of_a_sample(self):
        geometry = app_icon.parse_geometry(SAMPLE)
        self.assertEqual(geometry["runs"][0], [(305.0, 863.0), (290.9, 863.1), (370.0, 317.0)])
        self.assertEqual(geometry["runs"][1], [(370.0, 317.0), (446.0, 263.0)])
        self.assertEqual(geometry["runs"][2][1], (500.5, 300.0))
        self.assertEqual(geometry["eye"], ((522.0, 360.0), (559.5, 382.0), (597.0, 364.5)))
        self.assertEqual(geometry["nose_center"], (781.8, 407.2))
        self.assertEqual(geometry["nose_radii"], (22.0, 15.4))
        self.assertEqual(geometry["nose_degrees"], 47.0)
        self.assertEqual(geometry["baseline"], 863.0)
        self.assertEqual(geometry["bar_corner_radius"], 28.0)
        self.assertEqual(geometry["bars"][1], {"left": 419.0, "right": 488.0, "top": 619.5})

    def test_reads_the_app_s_geometry_file(self):
        geometry = app_icon.load_geometry()
        back, ear, head = geometry["runs"]
        self.assertEqual((len(back), len(ear), len(head)), (48, 15, 76))
        # The runs meet at the ear's two sharp corners, and the outline ends on the bars' feet.
        self.assertEqual(back[-1], ear[0])
        self.assertEqual(ear[-1], head[0])
        self.assertEqual(back[0], (geometry["bars"][0]["left"], geometry["baseline"]))
        self.assertEqual(head[-1], (geometry["bars"][-1]["right"], geometry["baseline"]))
        self.assertEqual(len(geometry["bars"]), 3)

    def test_a_missing_literal_is_an_error(self):
        with self.assertRaises(app_icon.GeometryError):
            app_icon.parse_geometry(SAMPLE.replace("noseDegrees", "noseAngle"))
        with self.assertRaises(app_icon.GeometryError):
            app_icon.parse_geometry(SAMPLE.replace("(370, 317), (446, 263)", "(370, 317)"))

    def test_polylines_start_and_end_on_the_geometry(self):
        geometry = app_icon.parse_geometry(SAMPLE)
        outline, first_bar, second_bar, eye = app_icon.mark_polylines(geometry, steps=4)
        self.assertEqual(outline[0], (305.0, 863.0))
        self.assertAlmostEqual(outline[-1][0], 607.0)
        self.assertAlmostEqual(outline[-1][1], 863.0)
        self.assertEqual(first_bar[0], (305.0, 863.0))
        # The second bar starts with the short stroke from the first bar's foot.
        self.assertEqual(second_bar[0], (376.5, 863.0))
        self.assertEqual(second_bar[-1], (488.0, 863.0))
        self.assertAlmostEqual(eye[-1][0], 597.0)


class RenderTests(unittest.TestCase):

    def test_mask_covers_the_line_and_leaves_the_corners_empty(self):
        size = 128
        mask = app_icon.render_mask(app_icon.load_geometry(), size)
        self.assertEqual(len(mask), size * size)
        self.assertEqual(mask[0], 0)
        self.assertEqual(mask[-1], 0)
        self.assertGreater(max(mask), 250)

    def test_png_is_opaque_rgb_of_the_asked_size(self):
        size = 64
        mask = app_icon.render_mask(app_icon.load_geometry(), size)
        data = app_icon.png_bytes(app_icon.compose(mask, "#5B47E0", "#FFFFFF"), size)
        self.assertEqual(app_icon.png_size(data), (size, size))
        self.assertEqual(data[24:26], b"\x08\x02")  # 8-bit, RGB without alpha

    def test_compose_blends_by_coverage(self):
        rgb = app_icon.compose(bytes([0, 255, 128]), "#000000", "#FFFFFF")
        self.assertEqual(rgb[:3], b"\x00\x00\x00")
        self.assertEqual(rgb[3:6], b"\xff\xff\xff")
        self.assertEqual(rgb[6], 128)


class IconSetTests(unittest.TestCase):

    def test_every_scheme_gets_light_dark_and_tinted_at_1024(self):
        files = app_icon.icon_files(app_icon.load_geometry())
        names = sorted({path.split(os.sep)[0] for path in files})
        self.assertEqual(names, [
            "AppIcon-Ember.appiconset", "AppIcon-Fjord.appiconset", "AppIcon-Graphite.appiconset",
            "AppIcon-Moss.appiconset", "AppIcon.appiconset",
        ])
        for scheme in app_icon.SCHEMES:
            folder = scheme.icon_set + ".appiconset"
            contents = json.loads(files[os.path.join(folder, "Contents.json")].decode("utf-8"))
            appearances = [
                image.get("appearances", [{"value": "light"}])[0]["value"] for image in contents["images"]
            ]
            self.assertEqual(appearances, ["light", "dark", "tinted"])
            for image in contents["images"]:
                self.assertEqual(image["size"], "1024x1024")
                self.assertEqual(app_icon.png_size(files[os.path.join(folder, image["filename"])]), (1024, 1024))

    def test_the_committed_icons_match_the_geometry(self):
        files = app_icon.icon_files(app_icon.load_geometry())
        self.assertEqual(app_icon.stale_files(files, app_icon.ASSET_CATALOG), [])

    def test_write_replaces_a_former_icon_file(self):
        catalog = tempfile.mkdtemp()
        try:
            folder = os.path.join(catalog, "AppIcon.appiconset")
            os.makedirs(folder)
            with open(os.path.join(folder, "AppIcon.png"), "wb") as handle:
                handle.write(b"old")
            files = {os.path.join("AppIcon.appiconset", "Contents.json"): b"{}\n"}
            app_icon.write_files(files, catalog)
            self.assertEqual(os.listdir(folder), ["Contents.json"])
            self.assertEqual(app_icon.stale_files(files, catalog), [])
        finally:
            shutil.rmtree(catalog)


if __name__ == "__main__":
    unittest.main()
