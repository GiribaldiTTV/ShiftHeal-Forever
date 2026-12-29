"""Compare independently built bytes against a private ShiftHeal engineering artifact."""
from pathlib import Path
from hashlib import sha256
import argparse
import json
import re

from build_check import pair
from qa.package_check import NOTICE, REVIEWER, check_zip, inspect_local, reviewed_sources

ADDON = "ShiftHeal"


def inventory(files):
    reviews = reviewed_sources()
    rows = []
    for name, data in sorted(files.items()):
        digest = sha256(data).hexdigest()
        # pair() already checked the root notice against the approved MIT text.
        notice = name == NOTICE
        approved = notice or reviews.get(name) == digest
        rows.append({
            "path": name, "sha256": digest, "kind": "notice" if notice else "original",
            "source": "LICENSE" if notice else "src/" + name,
            "license": "MIT" if approved else None,
            "reviewer": REVIEWER if approved else None,
            "review": "approved" if approved else "pending",
        })
    return rows


def review(work, dist):
    if work.is_symlink() or not work.is_dir():
        raise ValueError("Missing independent engineering workspace")
    data, files = pair(work, ADDON)
    toc = files["ShiftHeal/ShiftHeal.toc"].decode("utf8")
    versions = re.findall(r"^## Version: ([0-9]+\.[0-9]+\.[0-9]+)$", toc, flags=re.M)
    if len(versions) != 1 or "## Title: ShiftHeal Forever" not in toc.splitlines():
        raise ValueError("Expected a single Forever version and title")
    version = versions[0]
    if ("## SavedVariablesPerCharacter: ShiftHealCharacterDB" not in toc.splitlines()
            or "/shiftheal" not in toc or "## SavedVariables:" in toc):
        raise ValueError("Check the owner-approved command and character settings")
    registered = {"ShiftHeal/" + row.strip() for row in toc.splitlines()
                  if row.strip() and not row.strip().startswith("#")}
    if registered != {name for name in files if name.endswith(".lua")}:
        raise ValueError("Working manifest and Lua module list must agree")
    rows = inventory(files)
    result = inspect_local(data, ADDON, version, rows)
    pending = [row for row in rows if row["review"] == "pending"]
    if [row["path"] for row in pending] != result["pending"]:
        raise ValueError("Inconsistent pending source reviews")
    if pending:
        try:
            check_zip(data, ADDON, version, rows)
        except ValueError:
            strict = "blocked by pending source reviews"
        else:
            raise AssertionError("Unreviewed source must be blocked")
    else:
        if check_zip(data, ADDON, version, rows) != result["sha256"]:
            raise ValueError("Strict ZIP digest mismatch")
        strict = "passed"
    output = {"working_id": ADDON, "version": version, "files": len(files),
              "two_matching_in_memory_builds": True, "bytes": len(data),
              "local_build_sha256": result["sha256"], "publication": "BLOCKED",
              "project_license": "MIT", "notice_verified": True,
              "strict_check": strict, "pending_provenance_count": len(pending),
              "reviewed_source_count": len(files) - 1 - len(pending),
              "scope": "Offline file review only. Game testing and release approval remain separate.",
              "engineering_zip": None, "pending_inventory": pending}
    stem = f"{ADDON}-{version}"
    if dist.name == "dist" and tuple(map(int, version.split("."))) >= (0, 2, 0):
        dist = dist / version
        if dist.is_symlink() or not dist.is_dir():
            raise ValueError("Missing versioned distribution directory")
    path = dist / (stem + ".zip")
    sidecar = dist / (stem + ".sha256")
    manifest = dist / (stem + ".manifest.json")
    for file, limit in ((path, 32 * 1024 * 1024), (manifest, 1024 * 1024), (sidecar, 256)):
        if file.is_symlink() or not file.is_file() or file.stat().st_size > limit:
            raise ValueError("Missing or unsafe engineering output")
    if path.read_bytes() != data:
        raise ValueError("Engineering ZIP differs from independent builds")
    digest = result["sha256"]
    if sidecar.read_bytes() != f"{digest}  {path.name}\n".encode("ascii"):
        raise ValueError("Checksum file does not match")
    info = json.loads(manifest.read_bytes())
    expected = {"addon_id": ADDON, "version": version, "interface": 16001,
                "project_license": "MIT", "publication": "BLOCKED",
                "author": "Giribaldi_TTV", "archive": path.name, "sha256": digest, "bytes": len(data)}
    entries = []
    for row in rows:
        name = row["path"]
        approved = row["review"] == "approved"
        notice = name == NOTICE
        status = "verified-notice" if notice else "reviewed"
        entries.append({
            "path": name, "source": row["source"], "bytes": len(files[name]), "sha256": row["sha256"],
            "kind": "notice" if notice else Path(name).suffix[1:],
            "review_status": row["review"], "reviewer": row["reviewer"],
            "license": row["license"],
            "license_status": status if approved else "pending-provenance-review",
        })
    if info != dict(expected, members=entries):
        raise ValueError("Engineering manifest mismatch")
    output["engineering_zip"] = {"name": path.name, "sha256": digest, "bytes": len(data),
                                 "all_source_files_match": True, "same_zip_as_local_build": True,
                                 "sidecar_matches": True, "manifest_matches": True}
    return output


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", type=Path, default=Path.cwd())
    parser.add_argument("--dist", type=Path)
    args = parser.parse_args()
    print(json.dumps(review(args.project, args.dist or args.project / "dist"), indent=2))
