"""Run python -B tools/verify.py with LUA51 set and the current version in dist.

Tests use synthetic data. Temporary builds and the extracted copy are removed
on exit. Neither the distribution nor the saved preview gallery is regenerated.
"""

from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import BadZipFile, ZipFile

if __package__:
    from . import package
else:
    import package


ROOT = Path(__file__).resolve().parents[1]
PYTHON = (sys.executable, "-B")
STEM = f"{package.ADDON}-{package.VERSION}"
ARCHIVE = STEM + ".zip"
MANIFEST = STEM + ".manifest.json"
CHECKSUM = STEM + ".sha256"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def run(env, *command):
    result = subprocess.run(
        command, cwd=ROOT, env=env, stdin=subprocess.DEVNULL, capture_output=True,
        encoding="utf-8", errors="replace", timeout=120,
    )
    output = result.stdout + result.stderr
    require(result.returncode == 0, f"{' '.join(command)} failed\n{output.strip()}")
    return output


def python_tests(env, *args):
    output = run(env, *PYTHON, *args)
    count = re.search(r"^Ran ([1-9]\d*) tests? in ", output, re.MULTILINE)
    require(count and output.rstrip().endswith("OK"), f"Incomplete tests {args}\n{output}")
    return int(count[1])


def exercise(env, suites, label, directory):
    settings = dict(env, SHIFT_SOURCE=directory.as_posix())
    for suite in suites:
        run(settings, settings["LUA51"], suite.as_posix())
    output = run(settings, *PYTHON, "tools/preview_ui.py", "--check", "--compact", "--strict")
    pages = output.count("visible widgets and regions")
    require(pages, "No gallery pages checked")
    print(f"{label} passed {len(suites)} Lua suites including boot/global checks "
          f"and {pages} strict UI previews at 1280x800 and 800x600.")


def outputs(directory):
    folder = ROOT / directory
    package.check_path(folder, directory=True)
    names = {ARCHIVE, MANIFEST, CHECKSUM}
    found = {path.name for path in folder.iterdir()}
    require(found == names, f"{directory} missing {sorted(names-found)}, unexpected {sorted(found-names)}")
    for name in names:
        package.check_path(folder / name)
    return {name: (folder / name).read_bytes() for name in names}


def compare(reference, directory):
    current = outputs(directory)
    for name, data in reference.items():
        require(data == current[name], f"{directory / name} differs from the fresh build")
    return current


def unpack(files, expected, destination):
    payload = files[ARCHIVE]
    digest = sha256(payload).hexdigest()
    require(files[CHECKSUM] == f"{digest}  {ARCHIVE}\n".encode("ascii"), "Wrong SHA-256 sidecar")
    report = json.loads(files[MANIFEST])
    metadata = {
        "addon_id": package.ADDON, "version": package.VERSION, "archive": ARCHIVE,
        "author": package.METADATA["Author"], "interface": int(package.METADATA["Interface"]),
        "bytes": len(payload), "sha256": digest, "project_license": "MIT", "publication": "BLOCKED",
    }
    for field, value in metadata.items():
        require(report.get(field) == value, f"Wrong manifest {field}")
    members = report["members"]
    reviews = package.read_reviews(ROOT)
    names = sorted(expected)
    require([row["path"] for row in members] == names, "Manifest differs from source file list")
    with ZipFile(BytesIO(payload)) as archive:
        require(archive.namelist() == names, "ZIP differs from source file list")
        for row in members:
            name = row["path"]
            data = archive.read(name)
            require(data == expected[name], f"ZIP differs from source for {name}")
            require(row == package.member_record(name, data, reviews), f"Wrong manifest entry for {name}")
        # Write only the allowlisted names. The notice is never loaded by the client.
        folder = ROOT / destination
        folder.mkdir(parents=True)
        for name in (package.TOC, *package.MODULES, "LICENSE.txt"):
            (folder / name).write_bytes(archive.read(f"{package.ADDON}/{name}"))
        package.check_toc((folder / package.TOC).read_text(encoding="utf-8"))
    return digest


def verify():
    env = {k: v for k, v in os.environ.items() if not k.startswith("LUA_INIT")}
    env.pop("SHIFT_SOURCE", None)
    lua = Path(env.get("LUA51", ""))
    require(lua.is_file(), "Set LUA51 to the path of a Lua 5.1 executable")
    env.update(LUA51=str(lua.resolve()), ADDON_ID=package.ADDON, PYTHONUTF8="1")
    expected = package.read_sources(ROOT)
    suites = sorted(path.relative_to(ROOT) for path in (ROOT / "tests").glob("*.lua"))
    require(Path("tests/boot.lua") in suites, "Missing boot and global isolation suite")
    exercise(env, suites, "Source", Path("src") / package.ADDON)
    tests = python_tests(env, "-m", "unittest", "discover", "-s", "tests", "-p", "test_*.py")
    previews = python_tests(env, "tools/preview_tests.py")
    print(f"Python passed {tests} project tests and {previews} preview tests.")

    with TemporaryDirectory(dir=ROOT, prefix="verify-") as temporary:
        temp = Path(temporary).relative_to(ROOT)
        for folder in ("first", "second"):
            run(env, *PYTHON, "tools/package.py", "--out", (temp / folder).as_posix())
        first = outputs(temp / "first")
        compare(first, temp / "second")
        dist = compare(first, package.DIST)
        extracted = temp / "unpacked" / package.ADDON
        digest = unpack(dist, expected, extracted)
        exercise(env, suites, "Extracted ZIP", extracted)
        require(package.read_sources(ROOT) == expected, "Sources changed during verification")
        compare(first, package.DIST)
    print("Two fresh builds and dist match byte for byte, including the manifest and checksum.")
    print(f"{ARCHIVE} contains one TOC, {len(package.MODULES)} Lua modules and the MIT notice, "
          f"{len(dist[ARCHIVE])} bytes.\nSHA-256 {digest}")
    print("Offline verification passed. In-game behavior and publication eligibility remain unverified.")


if __name__ == "__main__":
    try:
        verify()
    except (OSError, ValueError, KeyError, BadZipFile, subprocess.SubprocessError) as error:
        sys.exit(f"Offline verification failed: {error}")
