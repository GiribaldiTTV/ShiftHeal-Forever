"""Offline tests use invented bytes and synthetic approval records exclusively."""

from hashlib import sha256
from io import BytesIO
import struct
import unittest
from unittest.mock import patch
import warnings
import zipfile
import zlib

from fixtures import example, package, sample_files
import package_check
from package_check import check_zip, inspect_local


TOC = "SampleQA/SampleQA.toc"
LUA = "SampleQA/Example.lua"


def rebuilt(files, *, compression=zipfile.ZIP_STORED, mode=0o100644, duplicate=False):
    stream = BytesIO()
    with zipfile.ZipFile(stream, "w") as archive:
        for name, payload in files.items():
            item = zipfile.ZipInfo(name)
            item.create_system = 3
            item.external_attr = mode << 16
            archive.writestr(item, payload, compress_type=compression)
        if duplicate:
            with warnings.catch_warnings():
                warnings.simplefilter("ignore", UserWarning)
                archive.writestr(LUA, files[LUA])
    return stream.getvalue()


def check(data, rows):
    return check_zip(data, "SampleQA", "0.1.0", rows)


class PackageChecks(unittest.TestCase):
    def reject(self, files):
        with self.assertRaises(ValueError):
            check(*package(files))

    def test_reproducible_inert_fixture(self):
        data, rows = example()
        self.assertEqual((data, rows), example())
        self.assertEqual(check(data, rows), sha256(data).hexdigest())

    def test_deflated_file(self):
        data = rebuilt(sample_files(), compression=zipfile.ZIP_DEFLATED)
        self.assertEqual(check(data, example()[1]), sha256(data).hexdigest())

    def test_local_identity_stays_out_of_strict_check(self):
        for name in ("HealLayoutPreview", "UnrelatedPreview", "Another"):
            files = {k.replace("SampleQA", name): v.replace(b"SampleQA", b"Heal Layout Preview")
                     for k, v in sample_files().items()}
            data, rows = package(files)
            with self.subTest(name=name):
                if name == "HealLayoutPreview":
                    self.assertEqual(inspect_local(data, name, "0.1.0", rows),
                                     {"sha256": sha256(data).hexdigest(), "pending": []})
                    with self.assertRaises(ValueError):
                        check_zip(data, name, "0.1.0", rows)
                    for row in rows:
                        row.update(review="pending", reviewer="pending")
                    self.assertEqual(inspect_local(data, name, "0.1.0", rows)["pending"], sorted(files))
                else:
                    with self.assertRaises(ValueError):
                        inspect_local(data, name, "0.1.0", rows)

    def test_local_pending_is_explicit_and_only_for_originals(self):
        data, rows = example()
        rows[0]["review"] = "pending"
        del rows[0]["reviewer"]
        self.assertEqual(inspect_local(data, "SampleQA", "0.1.0", rows)["pending"], [rows[0]["path"]])
        with self.assertRaises(ValueError):
            check(data, rows)
        for key, bad in (("kind", "external-art"), ("kind", "dependency"), ("source", ""),
                         ("review", "rejected"), ("sha256", "0" * 64)):
            with self.subTest(key=key), self.assertRaises(ValueError):
                inspect_local(data, "SampleQA", "0.1.0", [dict(rows[0], **{key: bad}), rows[1]])

    def test_explicit_directories_and_nested_loads(self):
        files = sample_files()
        files.update({"SampleQA/": b"", "SampleQA/UI/": b"", "SampleQA/UI/Panel.xml": b"<Ui/>"})
        files[TOC] = b"\xef\xbb\xbf" + files[TOC] + b"UI\\Panel.xml\r\n"
        check(*package(files))

    def test_identity_inputs(self):
        data, rows = example()
        for name in ("", "Other", "SampleQAAlpha", "SampleQA/.", None):
            with self.subTest(name=name), self.assertRaises(ValueError):
                check_zip(data, name, "0.1.0", rows)
        for version in ("0.1", "0.1.0-beta", "v0.1.0", "00.1.0", "1.2.3+abc", "0.1.1", None):
            with self.subTest(version=version), self.assertRaises(ValueError):
                check_zip(data, "SampleQA", version, rows)

    def test_realigned_identity_cannot_use_legacy_or_channel(self):
        for name in ("SampleQAAlpha", "HealBot", "Heal_Bot_New", "HBF"):
            files = {k.replace("SampleQA", name): v.replace(b"SampleQA", name.encode())
                     for k, v in sample_files().items()}
            data, rows = package(files)
            with self.subTest(name=name), self.assertRaises(ValueError):
                check_zip(data, name, "0.1.0", rows)

    def test_one_root_one_toc(self):
        for path in ("Other/Extra.lua", "README.md", "SampleQA/Other.toc", "SampleQA/Nested/More.toc"):
            with self.subTest(path=path):
                self.reject({**sample_files(), path: b"-- example"})
        files = sample_files()
        files["SampleQA/sampleqa.toc"] = files.pop(TOC)
        self.reject(files)

    def test_manifest_values(self):
        files = sample_files()
        for original, replacement in ((b"16001", b"16002"), (b"0.1.0", b"0.1.0+build"),
                                      (b"Giribaldi_TTV", b"someone"), (b"SampleQA", b"SampleQA Beta"),
                                      (b"## Author", b"# Author"), (b"Example.lua", b"")):
            with self.subTest(replacement=replacement):
                self.reject({**files, TOC: files[TOC].replace(original, replacement)})

    def test_ambiguous_or_channel_metadata(self):
        for line in (b"## Author: Giribaldi_TTV", b"## Interface: 16001", b"## Channel: stable",
                     b"## X-Curse-Project-ID: 123", b"## Notes: Alpha", b"#@debug@",
                     b"## SavedVariables: OtherDB", b"## SavedVariablesPerCharacter: HealBotDB"):
            with self.subTest(line=line):
                files = sample_files()
                files[TOC] += line + b"\n"
                self.reject(files)

    def test_attached_channel_and_distribution_constants(self):
        files = sample_files()
        self.reject({**files, TOC: files[TOC].replace(b"SampleQA", b"SampleQABeta")})
        self.reject({**files, "SampleQA/BuildAlpha.lua": b"-- empty"})
        self.reject({**files, LUA: b"-- releaseChannel = 'nightly'"})
        check(*package({**files, LUA: b"-- opacity example with alpha = 0.25"}))

    def test_own_declaration_has_no_player_data(self):
        files = sample_files()
        files[TOC] += b"## SavedVariables: SampleQADB, SampleQAProfiles\n"
        check(*package(files))

    def test_direct_loads_are_exact(self):
        for ref in (b"Example.lua", b"example.lua", b"Missing.xml", b"../Example.lua", b"SampleQA.toc"):
            with self.subTest(ref=ref):
                files = sample_files()
                files[TOC] += ref + b"\n"
                self.reject(files)

    def test_disallowed_paths(self):
        for tail in ("../escape.lua", "a/../escape.lua", "A\\B.lua", "/a.lua", "C:/a.lua",
                     "foo:bar.lua", "A./B.lua", "a /b.lua", ".git/config.lua", "aux.txt",
                     "COM1.lua", "LPT2 .lua", "example.lua", "Example.lua/foo.lua", "unused/",
                     "Nightly/Extra.lua", "Résumé.txt", "A" * 81 + ".txt"):
            with self.subTest(tail=tail):
                self.reject({**sample_files(), "SampleQA/" + tail: b"" if tail.endswith("/") else b"safe"})

    def test_case_colliding_parent_paths(self):
        self.reject({**sample_files(), "SampleQA/UI/Panel.xml": b"<Ui/>", "SampleQA/ui/Text.md": b"text"})

    def test_ambiguous_entries(self):
        data, rows = example()
        for raw in (rebuilt(sample_files(), duplicate=True),
                    data.replace(b"Example.lua", b"Example\x00lua"),
                    data.replace(b"Example.lua", b"EXample.lua", 1)):
            with self.assertRaises(ValueError):
                check(raw, rows)

    def test_no_links_or_executable_permissions(self):
        for mode in (0o120777, 0o100755, 0o010644):
            with self.subTest(mode=mode), self.assertRaises(ValueError):
                check(rebuilt(sample_files(), mode=mode), example()[1])

    def test_no_player_data_credentials_or_executable_types(self):
        for path in ("WTF/Account/File.lua", "SavedVariables/DB.lua", "PlayerSettings.lua",
                     "secrets.txt", ".env", "Client.exe", "client.dll.lua", "payload.ps1", "one.zip"):
            with self.subTest(path=path):
                self.reject({**sample_files(), "SampleQA/" + path: b"fixture"})

    def test_obvious_content_markers(self):
        for body in (b"MZ\x00", b"\x7fELF", b"\x1bLua", b"\x80", b"#!/no/interpreter",
                     b"-- HealBotDB", b"-- /hb", b"-- password='illustration'",
                     b"-- https://discord.com/api/webhooks/example", b"-- github_pat_fake"):
            with self.subTest(body=body):
                self.reject({**sample_files(), LUA: body})
        self.reject({**sample_files(), "SampleQA/Picture.blp": b"MZ\x00"})

    def test_archive_bounds_and_corruption(self):
        data, rows = example()
        for raw in (None, b"", b"x" * 30, data[:-3], b"MZ" + data, data + b"tail",
                    data.replace(b"Fictitious", b"Factitious")):
            with self.assertRaises(ValueError):
                check(raw, rows)
        for key, limit in (("MAX_MEMBERS", 1), ("MAX_FILE", 10), ("MAX_TOTAL", len(data) - 1)):
            with self.subTest(key=key), patch.object(package_check, key, limit), self.assertRaises(ValueError):
                check(data, rows)

    def test_aggregate_expansion_limit(self):
        files = {**sample_files(), "SampleQA/Long.md": b"A" * 500, "SampleQA/Other.md": b"B" * 500}
        data = rebuilt(files, compression=zipfile.ZIP_DEFLATED)
        self.assertLess(len(data), 1000)
        with patch.object(package_check, "MAX_TOTAL", 1000), self.assertRaises(ValueError):
            check(data, package(files)[1])

    def test_understated_deflate_size(self):
        files = sample_files()
        data = bytearray(rebuilt(files, compression=zipfile.ZIP_DEFLATED))
        # Both headers describe a valid prefix. A full stream check must still fail.
        files[TOC] = files[TOC][:-1]
        crc = zlib.crc32(files[TOC])
        start = data.index(b"PK\x01\x02")
        struct.pack_into("<I", data, 14, crc)
        struct.pack_into("<I", data, 22, len(files[TOC]))
        struct.pack_into("<I", data, start + 16, crc)
        struct.pack_into("<I", data, start + 24, len(files[TOC]))
        with self.assertRaises(ValueError):
            check(bytes(data), package(files)[1])

    def test_inventory_is_one_to_one(self):
        data, rows = example()
        for bad in (None, rows[:-1], rows + rows[:1], [rows[0], rows[0]], [None, rows[1]]):
            with self.assertRaises(ValueError):
                check(data, bad)
        for key, value in (("path", "Unknown"), ("sha256", "0" * 64), ("source", ""),
                           ("kind", "unspecified"), ("license", "tbd"), ("review", "pending"),
                           ("reviewer", None), ("kind", "external-art")):
            with self.subTest(key=key), self.assertRaises(ValueError):
                check(data, [dict(rows[0], **{key: value}), rows[1]])
        with self.assertRaises(ValueError):
            check(package({**sample_files(), LUA: b"-- changed bytes"})[0], rows)

    def test_reviewed_outside_material(self):
        notice = "SampleQA/Notice.md"
        for path, payload, kind in (("SampleQA/Libs/Inert.lua", b"-- empty", "dependency"),
                                    ("SampleQA/Media/Example.ogg", b"OggSplaceholder", "external-art")):
            files = {**sample_files(), notice: b"Fictitious credit", path: payload}
            data, rows = package(files)
            row = next(r for r in rows if r["path"] == path)
            if kind == "dependency":
                with self.assertRaises(ValueError):
                    check(data, rows)
            row.update(kind=kind, notice=notice, source_ref="sha256:" + sha256(payload).hexdigest(),
                       redistribution="approved")
            with self.subTest(kind=kind):
                check(data, rows)
                row["review"] = "pending"
                with self.assertRaises(ValueError):
                    inspect_local(data, "SampleQA", "0.1.0", rows)
                row["review"] = "approved"
                for key, bad in (("notice", "Missing.md"), ("source_ref", "latest"),
                                 ("redistribution", "pending")):
                    before, row[key] = row[key], bad
                    with self.subTest(key=key), self.assertRaises(ValueError):
                        check(data, rows)
                    row[key] = before


if __name__ == "__main__":
    unittest.main()
