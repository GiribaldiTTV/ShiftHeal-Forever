"""Rebuild in memory twice from the source folder and ShiftHeal's root MIT notice."""
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import stat
from zipfile import ZipFile, ZipInfo, ZIP_STORED

from qa.package_check import MAX_FILE, MAX_MEMBERS, MAX_TOTAL, MIT_LICENSE_SHA256, NOTICE, VERSION, check_zip


def _plain(path):
    meta = path.lstat()
    if stat.S_ISLNK(meta.st_mode) or getattr(meta, "st_file_attributes", 0) & 1024:
        raise ValueError("Links and junctions may not enter the build")
    return meta


def _scan(root, addon):
    if not re.fullmatch("[A-Za-z][A-Za-z0-9_]{0,63}", addon):
        raise ValueError("Invalid folder name")
    source = root / "src"
    for entry in (source, source / addon):
        if not stat.S_ISDIR(_plain(entry).st_mode):
            raise ValueError("Missing source root")
    if {entry.name for entry in source.iterdir()} != {addon}:
        raise ValueError("Only one addon may be present under src")
    files = {}
    size = 0
    if addon == "ShiftHeal":
        notice = root / "LICENSE"
        info = _plain(notice)
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_size > MAX_FILE:
            raise ValueError("Expected an ordinary root LICENSE file")
        data = notice.read_bytes().replace(b"\r\n", b"\n")
        if sha256(data).hexdigest() != MIT_LICENSE_SHA256:
            raise ValueError("Expected the approved MIT license in the root LICENSE file")
        files[NOTICE] = data
        size = len(data)
    pending = [source / addon]
    while pending:
        folder = pending.pop()
        if len(folder.relative_to(source).parts) > 16:
            raise ValueError("Unexpected directory depth")
        for item in folder.iterdir():
            if len(files) + len(pending) >= MAX_MEMBERS:
                raise ValueError("Too many source paths")
            info = _plain(item)
            if addon == "ShiftHeal" and (item.suffix not in {".toc", ".lua"}
                                         or stat.S_ISDIR(info.st_mode) or info.st_nlink != 1):
                raise ValueError("Only original TOC and Lua files belong under src/ShiftHeal")
            if stat.S_ISDIR(info.st_mode):
                pending.append(item)
                continue
            size += info.st_size
            if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_FILE or size > MAX_TOTAL:
                raise ValueError("Oversized or invalid source member")
            path = item.relative_to(source).as_posix()
            files[path] = item.read_bytes()
            if len(files[path]) != info.st_size:
                raise ValueError("Source changed during read")
            if item.suffix in {".toc", ".lua", ".xml", ".txt", ".md"}:
                files[path] = files[path].replace(b"\r\n", b"\n")
    return files


def build(root, addon):
    stream = BytesIO()
    files = _scan(Path(root), addon)
    with ZipFile(stream, "w", compression=ZIP_STORED, allowZip64=False) as archive:
        for path in sorted(files):
            entry = ZipInfo(path, (1980, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            archive.writestr(entry, files[path], compress_type=ZIP_STORED)
    return stream.getvalue(), files


def pair(root, addon):
    first, files = build(root, addon)
    second, check = build(root, addon)
    if first != second or files != check:
        raise ValueError("Repeated builds did not match")
    return first, files


def verify(root):
    root = Path(root)
    config = json.loads((root / "addon.json").read_text(encoding="utf-8"))
    addon, version = config["addon_id"], config["version"]
    if not VERSION.fullmatch(version):
        raise ValueError("Version must be X.Y.Z")
    ledger = json.loads((root / "provenance.json").read_text(encoding="utf-8"))
    data, files = pair(root, addon)
    digest = check_zip(data, addon, version, ledger)
    filename = f"{addon}-{version}.zip"
    return {"name": filename, "count": len(files), "size": len(data), "sha256": digest,
            "checksum": digest + "  " + filename + "\n"}


if __name__ == "__main__":
    print(json.dumps(verify(Path.cwd()), indent=2))
