"""Consumer-level Codex import regressions; run with unittest discovery."""
from __future__ import annotations

import base64
import copy
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from PIL import Image

TOOLS = Path(__file__).resolve().parents[1] / "plugin" / "tools"
sys.path.insert(0, str(TOOLS))
import pack


# Deliberately independent of the implementation's ROWS: the official contract.
ROWS = (
    ("idle", (280, 110, 110, 140, 140, 320)),
    ("running-right", (120, 120, 120, 120, 120, 120, 120, 220)),
    ("running-left", (120, 120, 120, 120, 120, 120, 120, 220)),
    ("waving", (140, 140, 140, 280)),
    ("jumping", (140, 140, 140, 140, 280)),
    ("failed", (140, 140, 140, 140, 140, 140, 140, 240)),
    ("waiting", (150, 150, 150, 150, 150, 260)),
    ("running", (120, 120, 120, 120, 120, 220)),
    ("review", (150, 150, 150, 150, 150, 280)),
)
CELL = (192, 208)
ATLAS = (1536, 1872)
MANIFEST = {
    "id": "synthetic-pet",
    "displayName": "Synthetic Pet",
    "description": "A full-color fixture with partial alpha.",
    "spritesheetPath": "spritesheet.png",
}


def encode(image, kind="PNG", **options):
    with io.BytesIO() as output:
        image.save(output, format=kind, **options)
        return output.getvalue()


def embedded(image, kind="PNG", **options):
    return base64.b64encode(encode(image, kind, **options)).decode("ascii")


def tile(row, column):
    # Adjacent equal frames must retain separate official timing entries.
    column = 0 if column == 1 else column
    pixels = bytearray(CELL[0] * CELL[1] * 4)
    for y in range(16, 192):
        for x in range(16, 176):
            offset = (y * CELL[0] + x) * 4
            pixels[offset:offset + 4] = bytes((
                (x + row * 23 + column * 31) % 256,
                (y + row * 41 + column * 17) % 256,
                (x * 3 + y * 5 + row * 13 + column * 47) % 256,
                1 + (x + y * 7 + column * 19) % 255,
            ))
    return Image.frombytes("RGBA", CELL, bytes(pixels))


class CodexImportTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.temporary.cleanup)
        cls.root = Path(cls.temporary.name)
        cls.atlas = Image.new("RGBA", ATLAS)
        cls.addClassCleanup(cls.atlas.close)
        cls.frames = {}
        for row, (state, durations) in enumerate(ROWS):
            cls.frames[state] = []
            for column in range(len(durations)):
                with tile(row, column) as frame:
                    cls.frames[state].append(frame.tobytes())
                    cls.atlas.paste(frame, (column * CELL[0], row * CELL[1]))
        cls.png = encode(cls.atlas)
        cls.webp = encode(cls.atlas, "WEBP", lossless=True, exact=True)
        cls.manifest_path = cls.root / "pet.json"
        cls.manifest_path.write_text(json.dumps(MANIFEST), encoding="utf-8")
        (cls.root / "spritesheet.png").write_bytes(cls.png)
        cls.imported = pack.import_pack(cls.manifest_path)

    def make_package(self, root, manifest=MANIFEST, atlas=None):
        path = root / "pet.json"
        path.write_text(json.dumps(manifest), encoding="utf-8")
        (root / "spritesheet.png").write_bytes(self.png if atlas is None else atlas)
        return path

    def assert_contract(self, result):
        self.assertEqual(result["schema_version"], 2)
        self.assertEqual(result["id"], MANIFEST["id"])
        self.assertEqual(result["name"], MANIFEST["displayName"])
        self.assertEqual(result["description"], MANIFEST["description"])
        self.assertEqual(list(result["images"]), [state for state, _ in ROWS])
        for state, durations in ROWS:
            with self.subTest(state=state):
                assets = result["images"][state]
                self.assertEqual(set(assets), {"still", "motion"})
                with Image.open(io.BytesIO(base64.b64decode(assets["still"], validate=True))) as still:
                    self.assertEqual(still.format, "PNG")
                    self.assertEqual(still.mode, "RGBA")
                    self.assertEqual(still.size, CELL)
                    self.assertEqual(still.n_frames, 1)
                    self.assertEqual(still.tobytes(), self.frames[state][0])
                with Image.open(io.BytesIO(base64.b64decode(assets["motion"], validate=True))) as motion:
                    self.assertEqual(motion.format, "WEBP")
                    self.assertTrue(motion.is_animated)
                    self.assertEqual(motion.mode, "RGBA")
                    self.assertEqual(motion.size, CELL)
                    self.assertEqual(motion.n_frames, len(durations))
                    self.assertEqual(motion.info["loop"], 0)
                    actual_durations = []
                    for index, expected_pixels in enumerate(self.frames[state]):
                        motion.seek(index)
                        motion.load()  # WebP publishes frame duration on load.
                        actual_durations.append(motion.info["duration"])
                        self.assertEqual(motion.convert("RGBA").tobytes(), expected_pixels)
                    self.assertEqual(tuple(actual_durations), durations)

    def test_png_import_preserves_every_pixel_and_official_animation(self):
        # This fixture exceeds GIF's 256-color palette and contains partial alpha.
        with tile(0, 0) as frame:
            self.assertGreater(len(set(frame.getdata())), 256)
            self.assertEqual(frame.getchannel("A").getextrema(), (0, 255))
        self.assertEqual(self.frames["idle"][0], self.frames["idle"][1])
        self.assert_contract(self.imported)

    def test_lossless_webp_atlas_import(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            manifest = dict(MANIFEST, spritesheetPath="spritesheet.webp")
            path = self.make_package(root, manifest)
            (root / "spritesheet.webp").write_bytes(self.webp)
            self.assert_contract(pack.import_pack(path))

    def test_extended_atlas_import_preserves_standard_animations(self):
        with tempfile.TemporaryDirectory() as directory, Image.new("RGBA", (1536, 2288)) as atlas:
            root = Path(directory)
            atlas.paste(self.atlas)
            with tile(0, 2) as pose:
                atlas.paste(pose, (6 * CELL[0], 0))
                for row in (9, 10):
                    for column in range(8):
                        atlas.paste(pose, (column * CELL[0], row * CELL[1]))
            manifest = dict(MANIFEST, spriteVersionNumber=2)
            path = self.make_package(root, manifest, encode(atlas))
            self.assert_contract(pack.import_pack(path))
            self.make_package(root, manifest)
            with self.assertRaisesRegex(pack.PackError, "1536 by 2288"):
                pack.import_pack(path)

    def test_cli_import_outputs_portable_v2_json(self):
        process = subprocess.run(
            [sys.executable, str(TOOLS / "pack.py"), "import", str(self.manifest_path)],
            capture_output=True, check=False,
        )
        self.assertEqual(process.returncode, 0, process.stderr.decode("utf-8", errors="replace"))
        self.assertEqual(process.stderr, b"")
        self.assert_contract(json.loads(process.stdout))

    def test_export_import_round_trip_and_no_overwrite(self):
        with tempfile.TemporaryDirectory() as directory:
            destination = Path(directory) / "pet.ternpet"
            pack.export_pack(destination, self.imported)
            original = destination.read_bytes()
            reimported = pack.import_pack(destination)
            self.assert_contract(reimported)
            self.assertEqual(pack.loads_pack(pack.dumps_pack(reimported)), reimported)
            with self.assertRaises(pack.PackError):
                pack.export_pack(destination, self.imported)
            self.assertEqual(destination.read_bytes(), original)

    def test_invalid_official_manifest(self):
        invalid = [[], None, {}, dict(MANIFEST, extra=True)]
        invalid.extend({key: value for key, value in MANIFEST.items() if key != missing}
                       for missing in MANIFEST)
        for field, values in (
            ("id", [True, "../escape", "Uppercase", "", "x" * 65]),
            ("displayName", [None, "", " leading", "line\nbreak"]),
            ("description", [None, "", "trailing ", "line\nbreak", "x" * 281]),
            ("spritesheetPath", [None, 1, "other.png"]),
            ("spriteVersionNumber", [True, None, "2", 3]),
        ):
            invalid.extend(dict(MANIFEST, **{field: value}) for value in values)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for manifest in invalid:
                with self.subTest(manifest=manifest):
                    path = self.make_package(root, manifest)
                    with self.assertRaises(pack.PackError):
                        pack.import_pack(path)

    def test_strict_json_manifest(self):
        invalid = [b"{", b"\xff", b"[]", b"null", b'{"id":"a","id":"b"}',
                   b'{"id":NaN}', b'{"id":Infinity}']
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "pet.json"
            for raw in invalid:
                with self.subTest(raw=raw):
                    path.write_bytes(raw)
                    with self.assertRaises(pack.PackError):
                        pack.import_pack(path)

    def test_reports_json_syntax_separately_from_encoding(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "pet.json"
            path.write_text('{\n  "spritesheetPath": "C:\\Users\\pet\\spritesheet.webp"\n}',
                            encoding="utf-8")
            with self.assertRaisesRegex(pack.PackError, "Invalid JSON at line 2, column"):
                pack.import_pack(path)
            path.write_bytes(b"\xff")
            with self.assertRaisesRegex(pack.PackError, "encoded as UTF-8"):
                pack.import_pack(path)

    def test_rejects_traversal_absolute_paths_and_urls(self):
        paths = ["../spritesheet.png", "sub/spritesheet.png", "./spritesheet.png",
                 "..\\spritesheet.png", "/tmp/spritesheet.png", "C:\\spritesheet.png",
                 "https://example.com/spritesheet.png", "file:///tmp/spritesheet.png",
                 "spritesheet.png\x00", "spritesheet.PNG"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for sheet in paths:
                with self.subTest(path=sheet):
                    path = self.make_package(root, dict(MANIFEST, spritesheetPath=sheet))
                    with self.assertRaises(pack.PackError):
                        pack.import_pack(path)

    def test_rejects_manifest_and_atlas_symlinks(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            target = root / "actual.json"
            target.write_text(json.dumps(MANIFEST), encoding="utf-8")
            path = root / "pet.json"
            try:
                path.symlink_to(target)
            except (OSError, NotImplementedError) as error:
                self.skipTest(f"Symlinks unavailable: {error}")
            with self.assertRaises(pack.PackError):
                pack.import_pack(path)
            path.unlink()
            path.write_text(json.dumps(MANIFEST), encoding="utf-8")
            actual = root / "actual.png"
            actual.write_bytes(self.png)
            (root / "spritesheet.png").symlink_to(actual)
            with self.assertRaises(pack.PackError):
                pack.import_pack(path)

    def test_missing_nonregular_and_corrupt_atlas(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            path = root / "pet.json"
            path.write_text(json.dumps(MANIFEST), encoding="utf-8")
            sheet = root / "spritesheet.png"
            with self.assertRaises(pack.PackError):
                pack.import_pack(path)
            sheet.mkdir()
            with self.assertRaises(pack.PackError):
                pack.import_pack(path)
            sheet.rmdir()
            for raw in (b"not an image", self.png[:40], b"<svg></svg>"):
                with self.subTest(raw=raw[:20]):
                    sheet.write_bytes(raw)
                    with self.assertRaises(pack.PackError):
                        pack.import_pack(path)

    def test_invalid_atlas_geometry_format_and_alpha(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for size in ((192, 208), (1535, 1872), (1536, 1873)):
                with self.subTest(size=size), Image.new("RGBA", size) as image:
                    path = self.make_package(root, atlas=encode(image))
                    with self.assertRaises(pack.PackError):
                        pack.import_pack(path)
            with self.atlas.convert("RGB") as rgb:
                for kind in ("PNG", "JPEG"):
                    with self.subTest(kind=kind):
                        path = self.make_package(root, atlas=encode(rgb, kind))
                        with self.assertRaises(pack.PackError):
                            pack.import_pack(path)
            for label, point, color in (
                ("unused-cell", (6 * 192 + 20, 20), (1, 2, 3, 255)),
                ("unused-hidden-rgb", (6 * 192 + 20, 20), (1, 2, 3, 0)),
                ("used-hidden-rgb", (0, 0), (1, 2, 3, 0)),
            ):
                with self.subTest(alpha=label), self.atlas.copy() as image:
                    image.putpixel(point, color)
                    path = self.make_package(root, atlas=encode(image))
                    with self.assertRaises(pack.PackError):
                        pack.import_pack(path)
            for color in ((0, 0, 0, 0), (10, 20, 30, 255)):
                with self.subTest(cell_color=color), self.atlas.copy() as image:
                    image.paste(color, (0, 0, 192, 208))
                    path = self.make_package(root, atlas=encode(image))
                    with self.assertRaises(pack.PackError):
                        pack.import_pack(path)

    def test_rejects_animated_atlas(self):
        with tempfile.TemporaryDirectory() as directory, self.atlas.copy() as second:
            second.putpixel((20, 20), (2, 3, 4, 255))
            animated = encode(
                self.atlas, save_all=True, append_images=[second], duration=[100, 100], loop=0,
            )
            path = self.make_package(Path(directory), atlas=animated)
            with self.assertRaises(pack.PackError):
                pack.import_pack(path)

    def test_v2_rejects_invalid_state_assets(self):
        mutations = []
        missing = copy.deepcopy(self.imported)
        del missing["images"]["review"]
        mutations.append(("missing-state", missing))
        renamed = copy.deepcopy(self.imported)
        renamed["images"]["working"] = renamed["images"].pop("running")
        mutations.append(("v1-state-alias", renamed))
        for label, value in (("bad-base64", "!"), ("wrong-format", self.imported["images"]["idle"]["still"])):
            candidate = copy.deepcopy(self.imported)
            candidate["images"]["idle"]["motion"] = value
            mutations.append((label, candidate))
        candidate = copy.deepcopy(self.imported)
        candidate["images"]["idle"]["motion"] = self.imported["images"]["waving"]["motion"]
        mutations.append(("wrong-frame-count", candidate))
        candidate = copy.deepcopy(self.imported)
        candidate["images"]["running"]["motion"] = self.imported["images"]["waiting"]["motion"]
        mutations.append(("wrong-official-timing", candidate))
        candidate = copy.deepcopy(self.imported)
        del candidate["images"]["idle"]["motion"]
        mutations.append(("missing-motion", candidate))
        with Image.new("RGBA", (1, 1), (1, 2, 3, 255)) as image:
            candidate = copy.deepcopy(self.imported)
            candidate["images"]["idle"]["still"] = embedded(image)
            mutations.append(("wrong-still-geometry", candidate))
        for label, candidate in mutations:
            with self.subTest(case=label), self.assertRaises(pack.PackError):
                pack.loads_pack(json.dumps(candidate))

    def test_v1_png_gif_and_optional_motion_remain_unchanged(self):
        with Image.new("RGBA", (8, 9), (50, 100, 150, 255)) as first, \
                Image.new("RGBA", (8, 9), (150, 100, 50, 255)) as second:
            still = embedded(first)
            motion = embedded(first, "GIF", save_all=True, append_images=[second],
                              duration=[70, 130], loop=0, disposal=2)
            manifest = {
                "schema_version": 1, "id": "legacy", "name": "Legacy",
                "author": "Test", "style": "pixel",
                "images": {"idle": {"still": still, "motion": motion},
                           "working": {"still": still}},
            }
            normalized = pack.loads_pack(json.dumps(manifest))
            self.assertEqual(normalized["schema_version"], 1)
            self.assertEqual(set(normalized), set(manifest))
            self.assertEqual(set(normalized["images"]), {"idle", "working"})
            self.assertEqual(set(normalized["images"]["working"]), {"still"})
            with Image.open(io.BytesIO(base64.b64decode(normalized["images"]["idle"]["motion"]))) as gif:
                self.assertEqual(gif.format, "GIF")
                self.assertEqual(gif.n_frames, 2)
                durations = []
                for index, expected in enumerate((first, second)):
                    gif.seek(index)
                    durations.append(gif.info["duration"])
                    self.assertEqual(gif.convert("RGBA").tobytes(), expected.tobytes())
                self.assertEqual(durations, [70, 130])
            with tempfile.TemporaryDirectory() as directory:
                path = Path(directory) / "legacy.ternpet"
                pack.export_pack(path, normalized)
                self.assertEqual(pack.import_pack(path), normalized)
            manifest["schema_version"] = True
            with self.assertRaises(pack.PackError):
                pack.loads_pack(json.dumps(manifest))


if __name__ == "__main__":
    unittest.main()
