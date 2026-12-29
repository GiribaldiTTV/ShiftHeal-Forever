"""Tests for offline rendering. Run python -B tools/preview_tests.py."""
from base64 import b64decode
from html.parser import HTMLParser
import unittest
from xml.etree import ElementTree as ET

if __package__:
    from . import preview_ui as ui
else:
    import preview_ui as ui


def region(order, **changes):
    row = {
        "r": .75, "g": .875, "b": 1., "alpha": .5,
        "order": order, "x": 160, "y": 114, "w": 220, "h": 24,
        "level": 2, "strata": "DIALOG", "frame": 1, "sub": 0,
        "kind": "Texture", "layer": "BACKGROUND",
    }
    return {**row, **changes}


def text(value, order=4, **changes):
    return region(order, kind="FontString", layer="ARTWORK", text=value, justify="LEFT",
                  vertical="MIDDLE", font=13, **changes)


class PreviewTests(unittest.TestCase):
    def test_escaping_and_no_external_content(self):
        label = '<script> & "sample"'
        data, warnings = ui.render("first", [text(label), region(3, icon=True)])
        self.assertFalse(warnings)
        root = ET.fromstring(data)
        tags = {node.tag.rsplit("}", 1)[-1] for node in root.iter()}
        self.assertFalse({"script", "image", "foreignObject", "a"} & tags)
        self.assertIn(label, "".join(root.itertext()))
        self.assertIn("Offline", "".join(root.itertext()))
        self.assertIn("circle", tags)
        self.assertNotIn(b"href=", data)

    def test_drawing_order_and_determinism(self):
        rows = [text("Example"), region(1), region(3, layer="BORDER", r=.1)]
        data, _ = ui.render("bars", rows)
        self.assertEqual(data, ui.render("bars", list(reversed(rows)))[0])
        self.assertLess(data.index(b"#bfdfff"), data.index(b"#1adfff"))
        self.assertLess(data.index(b"#1adfff"), data.index(b"Example"))

    def test_overflow_checks(self):
        _, warnings = ui.render("status", [text("Truncated", wrap=False, w=15, x=-5)])
        self.assertTrue(any("outside" in message for message in warnings))
        self.assertTrue(any("width" in message for message in warnings))
        _, warnings = ui.render("status", [text("Line 1\nLine 2", h=14)])
        self.assertTrue(any("height" in message for message in warnings))
        with self.assertRaises(ValueError):
            ui.render("status", [region(1, h=-4)])

    def test_wrapping_and_hidden_layers(self):
        self.assertEqual(["First", "second"], list(ui.lines_for("First second", 12, 45, True)))
        data, _ = ui.render("practice", [
            text("Visible"), region(3, alpha=0, text="Hidden"), region(2, layer="HIGHLIGHT", text="Hover"),
        ])
        self.assertIn(b"Visible", data)
        self.assertNotIn(b"Hidden", data)
        self.assertNotIn(b"Hover", data)

    def test_overlapping_or_covered_text(self):
        _, warnings = ui.render("first", [
            text("One"), text("Two", order=5), region(9, level=3, alpha=1),
        ])
        self.assertTrue(any("overlap" in message for message in warnings))
        self.assertTrue(any("cover" in message for message in warnings))

    def test_dialog_transcript_skips_obscured_controls(self):
        rows = [
            text("Underlying text"), region(7, level=9, modalStart=True),
            text("Confirm", order=8, level=10),
        ]
        self.assertEqual(["Confirm"], ui.visible_text(rows))
        self.assertFalse(ui.render("replace", rows)[1])

    def test_gallery_is_self_contained_and_labelled(self):
        class Reader(HTMLParser):
            def handle_starttag(self, tag, attrs):
                elements.append((tag, dict(attrs)))

        elements = []
        images = {key: ui.render(key, [text(key)])[0] for key in ui.PAGES}
        transcripts = {key: ['<script>alert("escaped")</script>'] for key in ui.PAGES}
        html = ui.preview_gallery.build("A & B", images, transcripts).decode()
        Reader().feed(html)
        self.assertIn("A &amp; B", html)
        self.assertNotIn("<script>", html)
        self.assertNotIn("href=", html)
        self.assertNotIn("javascript:", html)
        self.assertIn("default-src 'none'", html)
        tags = [tag for tag, _ in elements]
        self.assertFalse(set(tags) & {"script", "base", "link", "iframe", "object"})
        ids = [item["id"] for _, item in elements if "id" in item]
        self.assertEqual(len(ids), len(set(ids)))
        labels = {item["for"] for tag, item in elements if tag == "label"}
        controls = [item for tag, item in elements if tag == "input"]
        self.assertEqual(labels, {item["id"] for item in controls})
        switches = [item for item in controls if item["type"] == "radio"]
        self.assertEqual(len(ui.PAGES), len(switches))
        self.assertEqual(1, sum("checked" in item for item in switches))
        self.assertEqual({"screen"}, {item["name"] for item in switches})
        for switch in switches:
            self.assertIn(switch["aria-controls"], ids)
            self.assertIn("#" + switch["id"] + ":checked ~ #" + switch["aria-controls"], html)
        pictures = [item for tag, item in elements if tag == "img"]
        self.assertEqual(len(images), len(pictures))
        for picture, data in zip(pictures, images.values()):
            self.assertTrue(picture["alt"])
            prefix, content = picture["src"].split(",", 1)
            self.assertEqual("data:image/svg+xml;base64", prefix)
            self.assertEqual(data, b64decode(content, validate=True))


if __name__ == "__main__":
    unittest.main()
