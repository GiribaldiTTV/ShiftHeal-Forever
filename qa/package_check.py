"""Conservative offline prototype. Nothing is extracted, run or sent anywhere."""

from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import stat
import struct
import zipfile
import zlib


MAX_MEMBERS = 512
MAX_FILE = 8 * 1024 * 1024
MAX_TOTAL = 32 * 1024 * 1024
NOTICE = "ShiftHeal/LICENSE.txt"
MIT_LICENSE_SHA256 = "1273870fc13c773aef241ea660607899d1d595af4e0e574c3592c0b65fb3ff33"
REVIEWS_SHA256 = "0641864a1b919248b6e9240a6a33ec598a57530023fea71cc17e476922db4a4e"
# The private review register maps this stable ID to the original reviewer.
REVIEWER = "SHF-REV-001"
TEXT = {".toc", ".lua", ".xml", ".txt", ".md"}
MEDIA = {".blp", ".tga", ".wav", ".ogg", ".ttf"}
VERSION = re.compile(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}")
LEGACY = re.compile(r"heal[\W_]*bot|(?<![a-z0-9])hbf?(?:_|$|\b)", re.I)
CHANNEL = re.compile(
    r"(?:alpha|beta|nightly|preview|stable|(?<![A-Za-z0-9])(?:rc|dev))[0-9]*(?![A-Za-z0-9])",
    re.I,
)
CHANNEL_ASSIGNMENT = re.compile(
    r"(?:channel|release[_-]?type)[\s\x22\x27\]]{0,12}[:=]\s*[\x22\x27]?"
    r"(?:alpha|beta|nightly|preview|stable|dev|rc|release)[0-9]*\b",
    re.I,
)
PRIVATE_NAME = re.compile(
    r"^(?:wtf|account|cache|logs|screenshots|savedvariables|savedvariablespercharacter|"
    r"credentials?|secrets?|tokens?|passwords?|private[-_]?key|player[-_]?settings|config-cache)"
    r"(?:[. ]|$)", re.I,
)
SECRET = re.compile(
    rb"-----BEGIN [A-Z ]*PRIVATE KEY-----|github_pat_|gh[pousr]_[A-Za-z0-9]{16,}|"
    rb"discord(?:app)?\.com/api/(?:v[0-9]+/)?webhooks/|"
    rb"(?:password|api[-_]?key|secret|token|webhook)[\s\x22\x27\]]{0,12}[:=]\s*[\x22\x27]?[^\s\x22\x27,}]",
    re.I,
)


def _require(ok, reason):
    if not ok:
        raise ValueError(reason)


def reviewed_sources():
    # Use the checker's own pinned inventory, independent of the ZIP and sidecars.
    path = Path(__file__).with_name("reviewed-sources.json")
    _require(path.is_file() and not path.is_symlink(), "Missing reviewed source inventory")
    data = path.read_bytes().replace(b"\r\n", b"\n")
    _require(sha256(data).hexdigest() == REVIEWS_SHA256, "Unexpected reviewed source inventory")
    return json.loads(data)


def _has_channel(text, local_preview):
    if local_preview:
        text = re.sub(r"HealLayoutPreview|/healpreview\b|\bpreview\b", "", text, flags=re.I)
    return CHANNEL.search(text)


def _path(path, addon_id, local_preview):
    name = path.removesuffix("/")
    parts = name.split("/")
    _require(len(path) <= 200 and parts[0] == addon_id and
             (len(parts) > 1 or path.endswith("/")), "Unexpected package root")
    _require(not LEGACY.search(name) and not _has_channel(name, local_preview),
             "Identity or channel in path")
    for part in parts:
        _require(re.fullmatch(r"[A-Za-z0-9_-][A-Za-z0-9_. -]{0,79}", part)
                 and not part.endswith((" ", ".")), "Nonportable path")
        _require(not re.fullmatch(r"CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9]",
                                  part.split(".")[0].rstrip(), re.I), "Device path")
        _require(not PRIVATE_NAME.match(part), "Private file or player data")
    return parts


def _suffix(path):
    # One extension only, so a disguised double extension fails the allowlist.
    _, dot, ext = path.rsplit("/", 1)[-1].partition(".")
    return dot + ext


def _inspect_file(path, payload):
    ext = _suffix(path)
    _require(ext in TEXT | MEDIA and payload, "Unsupported or empty file")
    scan = payload
    if ext == ".lua":
        # WoW returns a boolean for restricted combat values, not a credential.
        scan = re.sub(rb"\bsecret\s*=\s*pcall\s*\(\s*issecretvalue\s*,",
                      b"restricted_value_flag,", scan)
    _require(not SECRET.search(scan), "Possible credentials")
    if ext in TEXT:
        text = payload.decode("utf-8-sig")
        _require(not re.search(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]", text)
                 and not text.startswith(("#!", "MZ", "PK\x03\x04")), "Binary or executable text")
        if ext in {".toc", ".lua", ".xml"}:
            _require(not LEGACY.search(text), "Legacy addon identifier")
            _require(not CHANNEL_ASSIGNMENT.search(text), "Embedded distribution channel")
    else:
        valid = {
            ".blp": payload.startswith((b"BLP1", b"BLP2")),
            ".ogg": payload.startswith(b"OggS"),
            ".ttf": payload.startswith((b"\x00\x01\x00\x00", b"true")),
            ".wav": payload.startswith(b"RIFF") and payload[8:12] == b"WAVE",
            ".tga": len(payload) >= 18 and payload[1] == 0
                    and payload[2] in {2, 10} and payload[16] in {24, 32},
        }
        _require(valid[ext], "Unexpected media signature")


def _payload(data, cursor, item):
    # Check the whole compressed stream. A reader that trusts an understated
    # uncompressed size can return an apparently valid prefix of a larger file.
    start = cursor + 30
    name = item.orig_filename.encode("ascii")
    _require(data[start:start + len(name)] == name, "Local path mismatch")
    start += len(name)
    end = start + item.compress_size
    raw = data[start:end]
    if item.compress_type == zipfile.ZIP_STORED:
        content = raw
    else:
        decoder = zlib.decompressobj(-15)
        content = decoder.decompress(raw, item.file_size + 1)
        _require(decoder.eof and not decoder.unused_data, "Invalid deflate stream")
    _require(len(content) == item.file_size and zlib.crc32(content) == item.CRC, "Size or CRC mismatch")
    return end, content


def _read(data, addon_id, local_preview):
    _require(isinstance(data, bytes) and 22 <= len(data) <= MAX_TOTAL, "Archive size or type")
    # Bound central directory work before ZipFile allocates member objects.
    magic, disk, start, entries, total, size, offset, comment = struct.unpack_from("<4s4H2IH", data, -22)
    _require(magic == b"PK\x05\x06" and disk == start == comment == 0
             and 0 < total == entries <= MAX_MEMBERS and offset + size == len(data) - 22
             and size <= MAX_MEMBERS * 246, "Require a small single-disk ZIP without comments")
    files, names, directories, parents = {}, set(), set(), set()
    spelling = {}
    with zipfile.ZipFile(BytesIO(data)) as archive:
        members = archive.infolist()
        _require(len(members) == total and sum(i.file_size for i in members) <= MAX_TOTAL,
                 "Member count or expanded size")
        cursor = 0
        for item in sorted(members, key=lambda entry: entry.header_offset):
            path = item.orig_filename
            parts = _path(path, addon_id, local_preview)
            is_dir = item.is_dir()
            _require(path == item.filename and path not in names, "Changed or duplicate path")
            names.add(path)
            for n in range(1, len(parts) + 1):
                segment = "/".join(parts[:n])
                _require(spelling.setdefault(segment.lower(), segment) == segment, "Case collision")
                if n < len(parts):
                    parents.add(segment)
            _require(item.file_size <= MAX_FILE and not (item.flag_bits & ~0x800)
                     and item.compress_type in {zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED}
                     and not item.extra and not item.comment, "Unsupported ZIP features or file size")
            mode = item.external_attr >> 16
            _require(stat.S_IFMT(mode) in {0, stat.S_IFDIR if is_dir else stat.S_IFREG}
                     and (is_dir or not mode & 0o111) and not item.external_attr & 0x400,
                     "Link, special file or executable permissions")
            # This prototype accepts seekable writers with matching local headers only.
            fields = struct.unpack_from("<4s5H3I2H", data, cursor)
            _require(item.header_offset == cursor and fields[0] == b"PK\x03\x04"
                     and fields[2:4] == (item.flag_bits, item.compress_type)
                     and fields[6:] == (item.CRC, item.compress_size, item.file_size, len(path), 0),
                     "Unexpected local ZIP layout")
            cursor, payload = _payload(data, cursor, item)
            if is_dir:
                _require(not payload, "Directory contains data")
                directories.add(path[:-1])
            else:
                _inspect_file(path, payload)
                files[path] = payload
        _require(cursor == offset and directories <= parents and not parents.intersection(files),
                 "Extra bytes, empty folder or file used as a folder")
    return files


def _manifest(files, addon_id, version, local_preview):
    toc = f"{addon_id}/{addon_id}.toc"
    _require([p for p in files if p.endswith(".toc")] == [toc], "Require one matching TOC")
    metadata, references = {}, set()
    required = {"Interface": "16001", "Version": version, "Author": "Giribaldi_TTV"}
    optional = {"Title", "Notes", "SavedVariables", "SavedVariablesPerCharacter"}
    for raw in files[toc].decode("utf-8-sig").splitlines():
        line = raw.strip()
        if not line:
            continue
        if line.startswith("##"):
            key, sep, value = line[2:].partition(":")
            key, value = key.strip(), value.strip()
            _require(sep and value and key not in metadata and (key in required or key in optional)
                     and not _has_channel(value, local_preview), "Unsupported TOC metadata")
            if key.startswith("SavedVariables"):
                _require(all(re.fullmatch(addon_id + r"[A-Za-z0-9_]+", v.strip())
                             for v in value.split(",")), "Unowned settings namespace")
            metadata[key] = value
        elif line.startswith("#"):
            _require(not _has_channel(line, local_preview) and not line.startswith("#@"),
                     "Release directive in TOC")
        else:
            path = addon_id + "/" + line.replace("\\", "/")
            _require(path in files and path.endswith((".lua", ".xml")) and path not in references,
                     "Missing, duplicate or unsupported direct TOC reference")
            references.add(path)
    _require(references and all(metadata.get(k) == v for k, v in required.items()),
             "Missing entry point or incorrect TOC identity")
    if addon_id == "ShiftHeal":
        _require(set(files) == {toc, NOTICE, *references}
                 and all(path.endswith(".lua") and path.count("/") == 1 for path in references),
                 "Expected only the ShiftHeal TOC, Lua modules and MIT notice")
        _require(sha256(files[NOTICE]).hexdigest() == MIT_LICENSE_SHA256, "Incorrect MIT notice")


def _ledger(files, inventory, local):
    _require(isinstance(inventory, list) and len(inventory) == len(files), "Inventory size")
    reviews = reviewed_sources() if NOTICE in files else None
    remaining = set(files)
    pending = []
    for row in inventory:
        _require(isinstance(row, dict), "Invalid inventory entry")
        awaiting = local and row.get("kind") == "original" and row.get("review") == "pending"
        keys = ("path", "sha256", "kind", "source")
        if not awaiting or reviews is None:
            keys += ("license",)
        for key in keys if awaiting else keys + ("reviewer", "review"):
            value = row.get(key)
            _require(isinstance(value, str) and value.strip().lower() not in
                     {"", "unknown", "none", "todo", "pending", "tbd"}, "Incomplete provenance")
        path, kind = row["path"], row["kind"]
        _require(path in remaining and sha256(files[path]).hexdigest() == row["sha256"],
                 "Unknown, duplicate or changed file in inventory")
        remaining.remove(path)
        if path == NOTICE:
            _require(kind == "notice" and row["source"] == "LICENSE" and row["license"] == "MIT"
                     and row["review"] == "approved" and row.get("reviewer") == REVIEWER,
                     "Unexpected MIT notice record")
            continue
        if reviews is not None:
            _require(kind == "original" and row["source"] == "src/" + path, "Unexpected ShiftHeal source")
            if awaiting:
                _require(row.get("license") is None and row.get("reviewer") is None,
                         "Pending ShiftHeal source cannot claim a license or reviewer")
            else:
                _require(reviews.get(path) == row["sha256"] and row["license"] == "MIT"
                         and row["reviewer"] == REVIEWER, "Unreviewed ShiftHeal source")
        _require((awaiting or row["review"] == "approved")
                 and kind in {"original", "external-art", "dependency"},
                 "Review or origin missing")
        if awaiting:
            pending.append(path)
        if set(path.lower().split("/")[1:-1]) & {"libs", "vendor", "dependencies"}:
            _require(kind == "dependency", "Undeclared dependency")
        if kind != "original":
            notice = row.get("notice")
            ref = row.get("source_ref")
            _require((kind != "external-art" or _suffix(path) in MEDIA)
                     and isinstance(ref, str) and re.fullmatch(r"sha256:[0-9a-f]{64}", ref)
                     and isinstance(notice, str) and notice != path and notice in files
                     and notice.endswith((".txt", ".md"))
                     and row.get("redistribution") == "approved", "Outside material lacks review evidence")
    return sorted(pending)


def _inspect(data, addon_id, version, inventory, *, local):
    local_preview = local and addon_id == "HealLayoutPreview"
    _require(isinstance(addon_id, str) and re.fullmatch("[A-Za-z][A-Za-z0-9_]{0,63}", addon_id)
             and not _has_channel(addon_id, local_preview)
             and not re.search(r"(?:Dev|RC)[0-9]*$", addon_id),
             "Expected a neutral addon identifier")
    _require(isinstance(version, str) and VERSION.fullmatch(version), "Expected numeric X.Y.Z")
    try:
        files = _read(data, addon_id, local_preview)
    except (zipfile.BadZipFile, NotImplementedError, RuntimeError, EOFError, OSError,
            struct.error, zlib.error, OverflowError) as exc:
        raise ValueError("Malformed ZIP") from exc
    _manifest(files, addon_id, version, local_preview)
    pending = _ledger(files, inventory, local)
    return {"sha256": sha256(data).hexdigest(), "pending": pending}


def check_zip(data: bytes, addon_id: str, version: str, inventory: list[dict]) -> str:
    """Return the archive SHA-256 in lowercase hex. Reject contract failures with ValueError."""
    return _inspect(data, addon_id, version, inventory, local=False)["sha256"]


def inspect_local(data: bytes, addon_id: str, version: str, inventory: list[dict]) -> dict:
    """Return the local digest and pending original paths. This grants no release approval."""
    _require(addon_id in ("SampleQA", "HealLayoutPreview", "ShiftHeal"), "Unknown local QA identity")
    return _inspect(data, addon_id, version, inventory, local=True)
