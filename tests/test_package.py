"""Run with LUA51 pointing to Lua 5.1. All inputs are temporary fixtures."""

from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
import zipfile


HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "tools"))
sys.path.insert(0, str(HERE.parent))
import package
from build_check import pair
from inspect_working import inventory, review
from qa.package_check import check_zip, inspect_local


ID = package.ADDON
STEM = f"{ID}-0.2.3"
TOC = ID + ".toc"
SCRIPTS = (
    "Core.lua", "Catalog.lua", "Cleanse.lua", "Auras.lua", "Signals.lua", "Vitals.lua", "Units.lua", "Widgets.lua",
    "Practice.lua", "Clicks.lua", "Layout.lua", "Tracking.lua", "DispelPanel.lua",
    "Settings.lua", "Ranks.lua", "Main.lua",
)
CONTENTS = (
    "## Interface: 16001\n"
    f"## Title: {package.TITLE}\n"
    f"## Notes: Open with {package.COMMAND}.\n"
    "## Author: Giribaldi_TTV\n"
    "## Version: 0.2.3\n"
    f"## SavedVariablesPerCharacter: {package.CHARACTER_DB}\n\n"
    + "\n".join(SCRIPTS) + "\n"
)


class PackageTests(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory(dir=HERE, prefix="package fixture ")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        shutil.copyfile(HERE.parent / "LICENSE", self.root / "LICENSE")
        self.index = self.root / "qa" / "reviewed-sources.json"
        self.index.parent.mkdir()
        shutil.copyfile(HERE.parent / "qa" / self.index.name, self.index)
        self.folder = self.root / "src" / ID
        self.folder.mkdir(parents=True)
        self.out = self.root / "dist" / "0.2.3"
        self.data = {TOC: CONTENTS.encode()}
        for name in reversed(SCRIPTS):
            self.data[name] = f"-- {name} Café\nerror('must never run')\n".encode()
        for name, data in self.data.items():
            (self.folder / name).write_bytes(data)

    def test_cli_reproducible_across_line_endings_mtimes_and_locations(self):
        tool = self.root / "tools" / "package.py"
        tool.parent.mkdir()
        shutil.copyfile(package.__file__, tool)
        other = self.root / "second output"
        env = dict(os.environ, LUA_INIT="error('LUA_INIT ran')")
        for args in ([], ["--out", str(other)]):
            result = subprocess.run(
                [sys.executable, "-B", str(tool), *args],
                env=env, cwd=self.root, capture_output=True, text=True, timeout=30,
            )
            self.assertEqual(0, result.returncode, result.stderr)
            self.assertIn(f"{STEM}.zip", result.stdout)
            for name, data in self.data.items():
                path = self.folder / name
                path.write_bytes(data.replace(b"\n", b"\r\n"))
                os.utime(path, (1234567890, 1234567890))
        expected = {STEM + ext for ext in (".zip", ".sha256", ".manifest.json")}
        for directory in (self.out, other):
            self.assertEqual(expected, {f.name for f in directory.iterdir()})
        for name in expected:
            self.assertEqual((self.out / name).read_bytes(), (other / name).read_bytes())

    def test_members_and_external_evidence(self):
        package.build(self.root, self.out)
        archive = self.out / (STEM + ".zip")
        digest = sha256(archive.read_bytes()).hexdigest()
        self.assertEqual((self.out / (STEM + ".sha256")).read_bytes(),
                         f"{digest}  {archive.name}\n".encode())
        report = json.loads((self.out / (STEM + ".manifest.json")).read_bytes())
        self.assertEqual((report["archive"], report["sha256"], report["bytes"]),
                         (archive.name, digest, archive.stat().st_size))
        self.assertEqual((report["addon_id"], report["version"], report["interface"],
                          report["author"]), (ID, "0.2.3", 16001, "Giribaldi_TTV"))
        self.assertEqual(report["project_license"], "MIT")
        self.assertEqual(report["publication"], "BLOCKED")
        paths = sorted(f"{ID}/{name}" for name in [*self.data, "LICENSE.txt"])
        self.assertEqual(paths, [item["path"] for item in report["members"]])
        with zipfile.ZipFile(archive) as z:
            self.assertEqual(paths, z.namelist())
            self.assertIsNone(z.testzip())
            for row in report["members"]:
                path = row["path"]
                info = z.getinfo(path)
                self.assertEqual(info.date_time, (1980, 1, 1, 0, 0, 0))
                self.assertEqual(info.external_attr >> 16, 0o100644)
                self.assertEqual(info.compress_type, zipfile.ZIP_STORED)
                data = z.read(path)
                self.assertEqual(row["sha256"], sha256(data).hexdigest())
                self.assertEqual(row["bytes"], len(data))
                if path == f"{ID}/LICENSE.txt":
                    self.assertEqual(data, (self.root / "LICENSE").read_bytes().replace(b"\r\n", b"\n"))
                    self.assertEqual(row["sha256"], package.MIT_LICENSE_SHA256)
                    self.assertEqual((row["kind"], row["source"], row["license"]), ("notice", "LICENSE", "MIT"))
                    self.assertEqual((row["review_status"], row["license_status"]), ("approved", "verified-notice"))
                    self.assertEqual(row["reviewer"], "SHF-REV-001")
                    continue
                self.assertEqual(data, self.data[Path(path).name])
                self.assertEqual(row["kind"], "toc" if path.endswith(".toc") else "lua")
                self.assertEqual(row["source"], "src/" + path)
                self.assertIsNone(row["license"])
                self.assertEqual(row["license_status"], "pending-provenance-review")
                self.assertIsNone(row["reviewer"])
                self.assertEqual(row["review_status"], "pending")

    def test_unreviewed_sources_stay_pending_and_sidecar_cannot_approve_them(self):
        report = package.build(self.root, self.out)
        result = review(self.root, self.out)
        self.assertEqual(result["pending_provenance_count"], len(self.data))
        self.assertEqual(result["reviewed_source_count"], 0)
        self.assertTrue(result["notice_verified"])
        self.assertEqual(result["publication"], "BLOCKED")
        self.assertIn("blocked", result["strict_check"])
        report["members"][0].update(license="MIT", license_status="reviewed",
                                    reviewer=package.REVIEWER, review_status="approved")
        (self.out / (STEM + ".manifest.json")).write_text(json.dumps(report), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "manifest mismatch"):
            review(self.root, self.out)

    def test_reviews_are_bound_to_path_and_normalized_bytes(self):
        name = "ShiftHeal/Core.lua"
        data = b"-- test only\n"
        index = {name: sha256(data).hexdigest()}
        self.assertEqual(package.member_record(name, data, index)["review_status"], "approved")
        for path, content in ((name, data + b"\n"), ("ShiftHeal/Main.lua", data)):
            row = package.member_record(path, content, index)
            self.assertEqual(row["review_status"], "pending")
            self.assertIsNone(row["reviewer"])
            self.assertIsNone(row["license"])

    def test_invalid_review_index_stops_build(self):
        self.index.write_bytes(b"{}\n")
        with self.assertRaisesRegex(ValueError, "inventory"):
            package.build(self.root, self.out)
        self.index.unlink()
        with self.assertRaises(FileNotFoundError):
            package.build(self.root, self.out)
        self.assertFalse(self.out.exists())

    def test_notice_is_required_even_if_inventory_matches_bad_archive(self):
        files = package.read_sources(self.root)
        notice = files.pop(package.NOTICE)
        for replacement in ({}, {package.NOTICE: b"MIT\n"}, {"ShiftHeal/license.txt": notice},
                            {package.NOTICE: notice, "ShiftHeal/copy.txt": notice}):
            altered = {**files, **replacement}
            with self.subTest(paths=list(replacement)), self.assertRaisesRegex(ValueError, "MIT notice"):
                inspect_local(package.archive_bytes(altered), ID, package.VERSION, inventory(altered))

    def test_notice_and_pending_records_cannot_claim_other_origins(self):
        data, files = pair(self.root, ID)
        rows = inventory(files)
        notice = next(row for row in rows if row["kind"] == "notice")
        source = next(row for row in rows if row["kind"] == "original")
        self.assertEqual(len(inspect_local(data, ID, package.VERSION, rows)["pending"]), len(self.data))
        for row, bad in ((notice, {"kind": "original"}), (notice, {"source": "src/" + package.NOTICE}),
                         (source, {"source": "LICENSE"}), (source, {"license": "MIT"}),
                         (source, {"reviewer": package.REVIEWER})):
            with self.subTest(change=bad), patch.dict(row, bad), self.assertRaises(ValueError):
                inspect_local(data, ID, package.VERSION, rows)
        for row in rows:
            if row["kind"] == "original":
                row.update(license="MIT", review="approved", reviewer=package.REVIEWER)
        with self.assertRaisesRegex(ValueError, "Unreviewed ShiftHeal source"):
            check_zip(data, ID, package.VERSION, rows)

    def test_both_builders_reject_duplicate_and_linked_notices(self):
        duplicate = self.folder / "LICENSE.txt"
        shutil.copyfile(self.root / "LICENSE", duplicate)
        for linked in (False, True):
            if linked:
                duplicate.unlink()
                os.link(self.root / "LICENSE", self.root / "copy.txt")
            for builder in (lambda: package.build(self.root, self.out), lambda: pair(self.root, ID)):
                with self.subTest(linked=linked), self.assertRaises(ValueError):
                    builder()

    def test_project_license_is_checked_before_writing_outputs(self):
        notice = self.root / "LICENSE"
        notice.write_bytes(notice.read_bytes().replace(b"\r\n", b"\n").replace(b"\n", b"\r\n"))
        self.assertEqual(package.build(self.root, self.out)["project_license"], "MIT")
        before = {p.name: p.read_bytes() for p in self.out.iterdir()}
        notice.write_bytes(b"MIT License\n")
        with self.assertRaisesRegex(ValueError, "LICENSE"):
            package.build(self.root, self.out)
        notice.unlink()
        with self.assertRaises(FileNotFoundError):
            package.build(self.root, self.out)
        self.assertEqual(before, {p.name: p.read_bytes() for p in self.out.iterdir()})

    def test_all_modules_must_compile_before_previous_outputs_change(self):
        package.build(self.root, self.out)
        before = {p.name: p.read_bytes() for p in self.out.iterdir()}
        for name in SCRIPTS:
            with self.subTest(name=name):
                path = self.folder / name
                path.write_bytes(b"local value =\n")
                with self.assertRaisesRegex(ValueError, name):
                    package.build(self.root, self.out)
                path.write_bytes(self.data[name])
                self.assertEqual(before, {p.name: p.read_bytes() for p in self.out.iterdir()})

    def test_lua_edit_changes_its_member_and_archive_hashes(self):
        before = package.build(self.root, self.out)
        (self.folder / "Catalog.lua").write_bytes(b"return 7\n")
        after = package.build(self.root, self.out)
        self.assertNotEqual(before["sha256"], after["sha256"])
        changed = [a["path"] for a, b in zip(before["members"], after["members"])
                   if a["sha256"] != b["sha256"]]
        self.assertEqual(changed, [ID + "/Catalog.lua"])

    def test_validator_must_confirm_success(self):
        silent = subprocess.CompletedProcess([], 0, b"", b"")
        with patch.dict(os.environ, {"LUA51": sys.executable}), \
                patch.object(package.subprocess, "run", return_value=silent):
            with self.assertRaisesRegex(ValueError, "syntax check failed"):
                package.build(self.root, self.out)
        self.assertEqual([], list(self.out.iterdir()))

    def test_missing_validator_fails_closed(self):
        with patch.dict(os.environ, {"LUA51": ""}):
            with self.assertRaisesRegex(ValueError, "LUA51"):
                package.build(self.root, self.out)
        self.assertEqual([], list(self.out.iterdir()))

    def test_metadata_and_load_order_are_pinned(self):
        for old, bad in [
            ("16001", "16002"), ("0.2.3", "0.2.3-beta.1"), (package.TITLE, "Other"),
            (package.COMMAND, "/different"), ("Giribaldi_TTV", "Other"),
            ("Open with", "Alpha build. Open with"),
            (package.CHARACTER_DB, "AnotherCharacter"),
            ("SavedVariablesPerCharacter", "SavedVariables"),
            ("## Notes", "## Dependencies: Other\n## Notes"),
            ("## Notes", "## Interface: 16001\n## Notes"),
            ("Core.lua\nCatalog.lua", "Catalog.lua\nCore.lua"),
            ("Core.lua", "core.lua"), ("Core.lua", "../Core.lua"),
            ("Core.lua", "Core.lua\nCore.lua"), ("Main.lua", ""),
            ("Main.lua", "Main.lua\nForeign.lua"),
        ]:
            with self.subTest(change=bad):
                (self.folder / TOC).write_bytes(CONTENTS.replace(old, bad).encode())
                with self.assertRaises(ValueError):
                    package.build(self.root, self.out)
        self.assertFalse(self.out.exists())

    def test_unknown_missing_or_nested_sources(self):
        for extra in ("Media.png", "Another.toc", "Plugin.lua", ".hidden", "test.xml", "LICENSE.txt"):
            with self.subTest(extra=extra):
                path = self.folder / extra
                path.write_bytes(b"return")
                with self.assertRaisesRegex(ValueError, "unexpected"):
                    package.build(self.root, self.out)
                path.unlink()
        (self.folder / "Main.lua").unlink()
        with self.assertRaisesRegex(ValueError, "missing"):
            package.build(self.root, self.out)
        (self.folder / "Main.lua").mkdir()
        with self.assertRaisesRegex(ValueError, "ordinary"):
            package.build(self.root, self.out)
        (self.folder.parent / "OtherAddon").mkdir()
        with self.assertRaisesRegex(ValueError, "OtherAddon"):
            package.build(self.root, self.out)

    def test_invalid_text_and_compiled_input(self):
        for data in (b"\xff", b"", b"\x1bLua", b"--\x00", b"--\r", b"\xef\xbb\xbfreturn"):
            with self.subTest(data=data):
                (self.folder / "Core.lua").write_bytes(data)
                with self.assertRaises(ValueError):
                    package.build(self.root, self.out)
        self.assertFalse(self.out.exists())

    def test_reject_linked_source(self):
        os.link(self.folder / "Core.lua", self.root / "outside.lua")
        with self.assertRaisesRegex(ValueError, "ordinary"):
            package.build(self.root, self.out)

    def test_output_cannot_enter_sources(self):
        with self.assertRaisesRegex(ValueError, "outside src"):
            package.build(self.root, self.folder / "output")
        self.assertFalse((self.folder / "output").exists())


if __name__ == "__main__":
    unittest.main()
