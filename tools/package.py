"""Build one offline WoW addon and its two external verification files."""

import argparse
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
import re
import stat
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZIP_STORED, ZipFile, ZipInfo


ROOT = Path(__file__).resolve().parents[1]

# Private build identity. Keep this block in sync with the addon and its TOC.
ADDON = "ShiftHeal"
TITLE = "ShiftHeal Forever"
CHARACTER_DB = ADDON + "CharacterDB"
COMMAND = "/shiftheal"
VERSION = "0.2.3"
DIST = Path("dist") / VERSION

# The approved root LICENSE declares the project terms. File reviews stay separate.
MIT_LICENSE_SHA256 = "1273870fc13c773aef241ea660607899d1d595af4e0e574c3592c0b65fb3ff33"
NOTICE = f"{ADDON}/LICENSE.txt"
REVIEWS_SHA256 = "0641864a1b919248b6e9240a6a33ec598a57530023fea71cc17e476922db4a4e"
# The private review register maps this stable ID to the original reviewer.
REVIEWER = "SHF-REV-001"

TOC = ADDON + ".toc"
METADATA = {
    "Interface": "16001",
    "Title": TITLE,
    "Author": "Giribaldi_TTV",
    "Version": VERSION,
    "SavedVariablesPerCharacter": CHARACTER_DB,
}
MODULES = (
    "Core.lua", "Catalog.lua", "Cleanse.lua", "Auras.lua", "Signals.lua", "Vitals.lua", "Units.lua", "Widgets.lua",
    "Practice.lua", "Clicks.lua", "Layout.lua", "Tracking.lua", "DispelPanel.lua",
    "Settings.lua", "Ranks.lua", "Main.lua",
)


def check_toc(text):
    fields, modules = {}, []
    for line in text.split("\n"):
        if not line:
            continue
        if line.startswith("## "):
            key, separator, value = line[3:].partition(": ")
            if modules or not separator or not value.strip() or key in fields:
                raise ValueError(f"Invalid or repeated TOC field {key!r}")
            fields[key] = value
        else:
            modules.append(line)
    notes = fields.pop("Notes", "")
    if fields != METADATA or COMMAND not in re.findall(r"/[A-Za-z0-9_]+", notes):
        raise ValueError(f"Unexpected TOC metadata or missing {COMMAND} in Notes")
    if re.search(r"\b(?:alpha|beta|rc|release candidate)\d*\b", notes, re.I):
        raise ValueError("Remove release channel labels from TOC notes")
    if tuple(modules) != MODULES:
        raise ValueError(f"Expected TOC load order: {', '.join(MODULES)}")


def check_path(path, *, directory=False):
    info = path.lstat()
    reparse = getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
    plain = stat.S_ISDIR(info.st_mode) if directory else (
        stat.S_ISREG(info.st_mode) and info.st_nlink == 1
    )
    if not plain or reparse:
        raise ValueError(f"Expected an ordinary unlinked source path: {path}")


def read_reviews(root):
    index = root / "qa" / "reviewed-sources.json"
    check_path(index.parent, directory=True)
    check_path(index)
    data = index.read_bytes().replace(b"\r\n", b"\n")
    if sha256(data).hexdigest() != REVIEWS_SHA256:
        raise ValueError("Expected the reviewed source inventory")
    return json.loads(data)


def read_sources(root):
    notice = root / "LICENSE"
    check_path(notice)
    license_bytes = notice.read_bytes().replace(b"\r\n", b"\n")
    if sha256(license_bytes).hexdigest() != MIT_LICENSE_SHA256:
        raise ValueError("Expected the approved MIT license in the root LICENSE file")
    src = root / "src"
    folder = src / ADDON
    names = {TOC, *MODULES}
    for directory, expected in ((src, {ADDON}), (folder, names)):
        check_path(directory, directory=True)
        found = {entry.name for entry in directory.iterdir()}
        if found != expected:
            raise ValueError(f"{directory} missing {sorted(expected - found)}, "
                             f"unexpected {sorted(found - expected)}")

    members = {}
    for name in sorted(names):
        path = folder / name
        check_path(path)
        data = path.read_bytes().replace(b"\r\n", b"\n")
        text = data.decode("utf-8")
        if not text.strip() or text.startswith("\ufeff") or re.search(r"[\x00-\x08\x0b-\x1f]", text):
            raise ValueError(f"Expected plain UTF-8 source in {name}")
        if name == TOC:
            check_toc(text)
        members[f"{ADDON}/{name}"] = data
    members[NOTICE] = license_bytes
    return dict(sorted(members.items()))


def check_lua(members, stage):
    executable = os.environ.get("LUA51")
    if not executable or not Path(executable).is_file():
        raise ValueError("Set LUA51 to the path of a Lua 5.1 executable")
    # Compile the normalized snapshot only. Never invoke the returned chunks.
    for name in MODULES:
        (stage / name).write_bytes(members[f"{ADDON}/{name}"])
    script = "assert(_VERSION == 'Lua 5.1', 'Expected Lua 5.1')\n"
    script += "".join(f"assert(loadfile('{name}'))\n" for name in MODULES)
    script += "io.write('checked')"
    env = {key: value for key, value in os.environ.items() if not key.startswith("LUA_INIT")}
    result = subprocess.run(
        [str(Path(executable).resolve()), "-e", script], cwd=stage, env=env,
        stdin=subprocess.DEVNULL, capture_output=True, timeout=20,
    )
    if result.returncode or result.stdout != b"checked":
        detail = result.stderr.decode("utf-8", errors="replace").strip()
        raise ValueError(f"Lua 5.1 syntax check failed: {detail}")


def archive_bytes(members):
    # Stored entries avoid OS and zlib version differences for the same sources.
    buffer = BytesIO()
    with ZipFile(buffer, "w", allowZip64=False) as archive:
        for name, data in sorted(members.items()):
            info = ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            archive.writestr(info, data, compress_type=ZIP_STORED)
    with ZipFile(buffer) as archive:
        if archive.namelist() != sorted(members) or any(
            archive.read(name) != data for name, data in members.items()
        ):
            raise ValueError("ZIP verification failed")
    return buffer.getvalue()


def member_record(name, data, reviews):
    digest = sha256(data).hexdigest()
    notice = name == NOTICE
    if notice and digest != MIT_LICENSE_SHA256:
        raise ValueError("Unexpected MIT notice")
    reviewed = notice or reviews.get(name) == digest
    status = "verified-notice" if notice else "reviewed"
    return {
        "path": name, "kind": "notice" if notice else Path(name).suffix[1:],
        "source": "LICENSE" if notice else f"src/{name}",
        "bytes": len(data), "sha256": digest,
        "license": "MIT" if reviewed else None,
        "license_status": status if reviewed else "pending-provenance-review",
        "reviewer": REVIEWER if reviewed else None,
        "review_status": "approved" if reviewed else "pending",
    }


def build(root, out):
    members = read_sources(root)
    reviews = read_reviews(root)
    if out.resolve().is_relative_to((root / "src").resolve()):
        raise ValueError("Choose an output directory outside src")
    out.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=out) as temp:
        stage = Path(temp)
        check_lua(members, stage)
        payload = archive_bytes(members)
        stem = f"{ADDON}-{VERSION}"
        archive = stem + ".zip"
        digest = sha256(payload).hexdigest()
        manifest = {
            "addon_id": ADDON, "version": VERSION,
            "author": METADATA["Author"], "interface": int(METADATA["Interface"]),
            "archive": archive, "sha256": digest, "bytes": len(payload),
            "project_license": "MIT", "publication": "BLOCKED",
            "members": [member_record(name, data, reviews) for name, data in members.items()],
        }
        outputs = {
            archive: payload,
            stem + ".sha256": f"{digest}  {archive}\n".encode("ascii"),
            stem + ".manifest.json": (json.dumps(manifest, sort_keys=True, indent=2) + "\n").encode(),
        }
        for name, data in outputs.items():
            if (out / name).is_dir():
                raise ValueError(f"Output file conflicts with a directory: {name}")
            (stage / name).write_bytes(data)
        for name in outputs:
            (stage / name).replace(out / name)
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / DIST)
    args = parser.parse_args()
    try:
        manifest = build(ROOT, args.out)
    except (ValueError, OSError, subprocess.TimeoutExpired) as error:
        parser.exit(1, f"Packaging failed: {error}\n")
    print(args.out / manifest["archive"])
    print(f"{len(manifest['members'])} files, {manifest['bytes']} bytes, SHA-256 {manifest['sha256']}")


if __name__ == "__main__":
    main()
