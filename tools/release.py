"""Maintainer playtests and owner-approved releases. Never execute the ZIP."""
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from hashlib import sha256
from http.client import HTTPException, HTTPSConnection
from pathlib import Path
from urllib.parse import urlsplit
import html
import json
import os
import re
import secrets
import sys

REPO = "GiribaldiTTV/ShiftHeal-Forever"
REPO_ID, OWNER_ID = 1517077706, 169467629
OWNER = "GiribaldiTTV"
SITE = f"https://github.com/{REPO}"
API = f"/repos/{REPO}"
PROJECT = 1906568
LISTING = "https://www.curseforge.com/wow/addons/shiftheal-forever"
# Each mapping must also match the live WoW Forever versions API before submission.
FOREVER_TYPE = 88568
VERSIONS = {"1.60.1": 17053, "1.60.2": 17629}
VERSION = r"(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}"
PLAYTEST = rf"v({VERSION})-(beta|rc)\.([1-9][0-9]{{0,8}})"
MAX_ZIP = 32 * 1024 * 1024


class Stop(Exception):
    """A public-safe error. Never echo response bodies, credentials or signed URLs."""


def require(ok, message):
    if not ok:
        raise Stop(message)


def number(value):
    return type(value) is int and value > 0


def encode(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":")).encode("ascii")


def digest(data):
    return sha256(data).hexdigest()


def version_key(version):
    require(re.fullmatch(VERSION, version), "Expected a numeric addon version X.Y.Z.")
    return tuple(map(int, version.split(".")))


def reviewed_package(report, root):
    version = report["version"]
    version_key(version)
    name = f"ShiftHeal-{version}.zip"
    require(report["working_id"] == "ShiftHeal" and report["strict_check"] == "passed"
            and report["pending_provenance_count"] == 0 and not report["pending_inventory"]
            and report["notice_verified"] is True and report["project_license"] == "MIT"
            and report["two_matching_in_memory_builds"] is True,
            "Complete the source and license review before creating a playtest.")
    info = report["engineering_zip"]
    path = root / version / name
    require(path.is_file() and not path.is_symlink() and 0 < path.stat().st_size <= MAX_ZIP,
            "Missing verified ZIP.")
    checksum = digest(path.read_bytes())
    require(info["name"] == name and info["sha256"] == report["local_build_sha256"] == checksum
            and info["bytes"] == path.stat().st_size
            and all(info[key] is True for key in ("all_source_files_match", "same_zip_as_local_build",
                                                 "sidecar_matches", "manifest_matches")),
            "The build no longer matches the independent review.")
    return name, checksum


def dispatch_commit(env, task):
    actor = env.get("GITHUB_ACTOR")
    require(env.get("GITHUB_REPOSITORY") == REPO
            and env.get("GITHUB_REPOSITORY_ID") == str(REPO_ID)
            and env.get("GITHUB_REPOSITORY_OWNER_ID") == str(OWNER_ID)
            and actor and actor == env.get("GITHUB_TRIGGERING_ACTOR")
            and re.fullmatch("[1-9][0-9]*", env.get("GITHUB_ACTOR_ID", ""))
            and env.get("GITHUB_EVENT_NAME") == "workflow_dispatch"
            and env.get("GITHUB_RUN_ATTEMPT") == "1"
            and env.get("GITHUB_REF") == "refs/heads/main"
            and env.get("GITHUB_REF_PROTECTED") == "true"
            and env.get("GITHUB_WORKFLOW_REF") == f"{REPO}/.github/workflows/{task}.yml@refs/heads/main"
            and re.fullmatch("[a-f0-9]{40}", env.get("GITHUB_SHA", ""))
            and env.get("GITHUB_WORKFLOW_SHA") == env["GITHUB_SHA"],
            "Use Run workflow on protected main. Re-running jobs cannot publish.")
    if task != "playtest":
        require(actor == OWNER and env["GITHUB_ACTOR_ID"] == str(OWNER_ID),
                "Only the repository owner can approve a stable release.")
    return env["GITHUB_SHA"]


def request(host, method, path, headers, data=None, *, binary=False, public_asset=False):
    """One attempt. Only asset GETs may follow a GitHub CDN redirect, without credentials."""
    connection = HTTPSConnection(host, timeout=60)
    try:
        connection.request(method, path, body=data, headers={"User-Agent": "ShiftHeal-releases", **headers})
        response = connection.getresponse()
        if binary and method == "GET" and not public_asset and response.status in (301, 302, 307, 308):
            dest = urlsplit(response.getheader("Location", ""))
            require(dest.scheme == "https" and dest.netloc in {
                "release-assets.githubusercontent.com", "objects.githubusercontent.com",
                "github-releases.githubusercontent.com",
            }, "Unexpected asset download location.")
            target = dest.path + ("?" + dest.query if dest.query else "")
            return request(dest.netloc, "GET", target, {}, binary=True, public_asset=True)
        require(200 <= response.status < 300, f"{host} returned HTTP {response.status} on {method}.")
        limit = MAX_ZIP if binary else 8 * 1024 * 1024
        body = response.read(limit + 1)
        require(len(body) <= limit, "Response exceeds the release size limit.")
        return body if binary else json.loads(body)
    finally:
        connection.close()


class GitHub:
    def __init__(self, token, checks=None):
        require(token, "Set RELEASE_TOKEN in the selected release environment.")
        self.token = token
        self.checks = checks

    def api(self, path, method="GET", payload=None, *, checks=False, binary=False):
        token = self.checks if checks else self.token
        require(token, "Missing read access to the playtest workflow.")
        headers = {"Authorization": f"Bearer {token}", "X-GitHub-Api-Version": "2022-11-28",
                   "Accept": "application/octet-stream" if binary else "application/vnd.github+json"}
        data = None
        if payload is not None:
            data = encode(payload)
            headers["Content-Type"] = "application/json"
        url = path if path == "/user" else API + path
        return request("api.github.com", method, url, headers, data, binary=binary)

    def upload(self, release_id, name, data):
        media = "application/zip" if name.endswith(".zip") else "text/plain"
        headers = {"Authorization": f"Bearer {self.token}", "Content-Type": media}
        return request("uploads.github.com", "POST", f"{API}/releases/{release_id}/assets?name={name}",
                       headers, data)

    def all(self, path):
        page = 1
        while True:
            rows = self.api(f"{path}?per_page=100&page={page}")
            require(isinstance(rows, list), "Unable to check the release history.")
            yield from rows
            if len(rows) < 100:
                break
            page += 1

    def check_main(self, commit):
        repo = self.api("")
        require(repo["id"] == REPO_ID and repo["owner"]["id"] == OWNER_ID
                and repo["full_name"] == REPO and repo["visibility"] == "public"
                and repo["default_branch"] == "main" and self.api("/user")["id"] == OWNER_ID,
                "Wrong repository or publishing account.")
        require(self.api("/git/ref/heads/main")["object"]["sha"] == commit,
                "Main changed. Review the new commit before proceeding.")

    def check_playtester(self, login, user_id):
        """Check the human who requested this test separately from the publishing account."""
        require(number(user_id) and re.fullmatch("[A-Za-z0-9-]{1,39}", login),
                "Expected a GitHub user to request this playtest.")
        if user_id == OWNER_ID:
            require(login == OWNER, "Check the repository owner.")
            return
        access = self.api(f"/collaborators/{login}/permission", checks=True)
        user = access.get("user") or {}
        require(access.get("permission") in ("admin", "write") and user.get("type") == "User"
                and user.get("id") == user_id and user.get("login") == login,
                "The playtest requester must still have write access to this repository.")

    def read_tag(self, tag):
        ref = self.api(f"/git/ref/tags/{tag}")
        require(ref["ref"] == "refs/tags/" + tag and ref["object"]["type"] == "tag",
                "Expected a protected annotated release tag.")
        obj = self.api("/git/tags/" + ref["object"]["sha"])
        record = json.loads(obj["message"])
        require(obj["tag"] == tag and obj["object"]["type"] == "commit"
                and obj["object"]["sha"] == record["commit"] and record["tag"] == tag,
                "Release record does not match its tag.")
        return record

    def reserve(self, record):
        # A new ref is a durable, create-once claim. Never move, delete or reuse a tag.
        tag = record["tag"]
        obj = self.api("/git/tags", "POST", {
            "tag": tag, "message": encode(record).decode("ascii"),
            "object": record["commit"], "type": "commit",
            "tagger": {"name": "Giribaldi_TTV", "email": "169467629+GiribaldiTTV@users.noreply.github.com",
                       "date": datetime.now(timezone.utc).isoformat(timespec="seconds")},
        })
        self.api("/git/refs", "POST", {"ref": "refs/tags/" + tag, "sha": obj["sha"]})
        require(self.read_tag(tag) == record, "Check the reserved release before continuing.")


class CurseForge:
    def __init__(self, token):
        require(token, "Set CURSEFORGE_TOKEN in the stable environment.")
        self.headers = {"X-Api-Token": token}

    def verify_game(self, game):
        rows = request("wow.curseforge.com", "GET", "/api/game/versions", self.headers)
        version_id = VERSIONS[game]
        matches = [r for r in rows if r.get("id") == version_id or
                   (r.get("gameVersionTypeID") == FOREVER_TYPE and r.get("name") == game)]
        require(len(matches) == 1 and matches[0].get("id") == version_id
                and matches[0].get("gameVersionTypeID") == FOREVER_TYPE
                and matches[0].get("name") == game, "Check the WoW Forever version mapping.")

    def submit(self, candidate, data):
        metadata = encode({"changelog": candidate.notes, "changelogType": "text",
                           "displayName": f"ShiftHeal Forever {candidate.version}",
                           "gameVersions": [VERSIONS[candidate.game]], "releaseType": "release",
                           "isMarkedForManualRelease": False})
        boundary = secrets.token_hex(32).encode("ascii")
        require(boundary not in data and boundary not in metadata, "Invalid multipart boundary.")
        body = b"".join([
            b"--", boundary, b'\r\nContent-Disposition: form-data; name="metadata"\r\n',
            b"Content-Type: application/json; charset=utf-8\r\n\r\n", metadata, b"\r\n",
            b"--", boundary, b'\r\nContent-Disposition: form-data; name="file"; filename="',
            candidate.archive.encode("ascii"), b'"\r\nContent-Type: application/zip\r\n\r\n',
            data, b"\r\n--", boundary, b"--\r\n",
        ])
        headers = {**self.headers, "Content-Type": "multipart/form-data; boundary=" + boundary.decode()}
        result = request("wow.curseforge.com", "POST", f"/api/projects/{PROJECT}/upload-file", headers, body)
        require(number(result.get("id")), "CurseForge did not return a file ID.")
        return result["id"]


@dataclass(frozen=True)
class Candidate:
    playtest: str
    commit: str
    run: int
    checksum: str
    game: str
    notes: str

    def __post_init__(self):
        require(re.fullmatch(PLAYTEST, self.playtest) and re.fullmatch("[0-9a-f]{40}", self.commit)
                and number(self.run) and re.fullmatch("[0-9a-f]{64}", self.checksum)
                and self.game in VERSIONS, "Missing or invalid playtest details.")
        require(0 < len(self.notes) <= 1000 and self.notes == self.notes.strip()
                and self.notes.isprintable(), "Enter one line of public notes, up to 1,000 characters.")

    @property
    def version(self):
        return self.playtest[1:].split("-")[0]

    @property
    def archive(self):
        return f"ShiftHeal-{self.version}.zip"

    @property
    def stable(self):
        return "v" + self.version

    @property
    def sidecar(self):
        return self.archive[:-4] + ".sha256"

    @property
    def checksum_file(self):
        return f"{self.checksum}  {self.archive}\n".encode("ascii")

    def link(self, tag):
        return f"{SITE}/releases/download/{tag}/{self.archive}"

    def description(self, tag, receipt=None):
        # Render author input as one plain paragraph, never as a workflow command or link label.
        notes = html.escape(self.notes, quote=False).replace("@", "&#64;")
        notes = re.sub(r"([\\`*_[\]~|])", r"\\\1", notes)
        body = (
            f"[**Download ShiftHeal {self.version}**]({self.link(tag)})\n\n"
            f"WoW Forever {self.game} · `{tag}`\n\n"
            f"### What changed\n\n{notes}\n\n"
            "Back up your addon and settings. Close the game and unzip the **ShiftHeal** folder "
            "into `Interface/AddOns`. Check that `ShiftHeal/ShiftHeal.toc` is directly inside. "
            "Skip GitHub’s source archives.\n\n"
            f"[Report a problem]({SITE}/issues/new?template=bug.yml) with the tag `{tag}`. "
            "Leave out personal details.\n\n"
            f"[Verified build]({SITE}/actions/runs/{self.run}) · "
            f"[Checksum]({SITE}/releases/download/{tag}/{self.sidecar})\n\n"
            f"SHA-256 `{self.checksum}`"
        )
        if receipt:
            body += f"\n\nSubmitted to CurseForge for review. File ID `{receipt}`."
        return {"name": f"ShiftHeal Forever {tag}", "body": body, "prerelease": tag != self.stable}

    def reservation(self, tag):
        # The protected tag commits to the build before GitHub allocates release or asset IDs.
        return {"tag": tag, "commit": self.commit, "candidate": asdict(self), "repository": REPO_ID,
                "project": PROJECT, "listing": LISTING, "game_id": VERSIONS[self.game],
                "game_type": FOREVER_TYPE}

    def record(self, tag, release):
        # Bind the allocated IDs into the review code as well as the immutable build details.
        assets = release["assets"]
        ids = {a["name"]: a["id"] for a in assets}
        require(len(assets) == len(set(ids.values())) == 2 and set(ids) == {self.archive, self.sidecar}
                and all(number(i) for i in ids.values()) and number(release["id"]),
                "Expected the install ZIP and its checksum only.")
        return {**self.reservation(tag), "release": release["id"], "assets": ids}


def release_snapshot(gh, candidate, record, *, draft):
    """Capture the parts that must stay fixed while downloading, ignoring download counters."""
    tag = record["tag"]
    release = gh.api(f"/releases/{record['release']}")
    require(release["draft"] is draft and release["tag_name"] == tag
            and release["author"]["id"] == OWNER_ID
            and candidate.record(tag, release) == record, "The release or its attachments changed.")
    assets = {}
    for asset in release["assets"]:
        require(asset["state"] == "uploaded" and asset["uploader"]["id"] == OWNER_ID
                and 0 < asset["size"] <= MAX_ZIP, "Check the asset owner and upload state.")
        assets[asset["name"]] = (asset["id"], asset["size"], asset["digest"])
    return {k: release[k] for k in ("name", "body", "prerelease")}, assets


def require_unchanged(gh, candidate, record, snapshot, *, draft):
    require(gh.read_tag(record["tag"]) == candidate.reservation(record["tag"]), "The reserved version changed.")
    require(release_snapshot(gh, candidate, record, draft=draft) == snapshot,
            "The release changed during verification. Check GitHub and CurseForge before continuing.")


def check_release(gh, candidate, record, *, draft, receipt=None, allow_playtest_edits=False):
    """Compare the two stored assets by ID and content. Never extract or run either file."""
    tag = record["tag"]
    details, assets = release_snapshot(gh, candidate, record, draft=draft)
    require(details == candidate.description(tag, receipt)
            or (allow_playtest_edits and not draft and tag == candidate.playtest),
            "The release details changed. Inspect the release before continuing.")
    files = {}
    for name, (asset_id, size, checksum) in assets.items():
        data = gh.api(f"/releases/assets/{asset_id}", binary=True)
        require(len(data) == size and checksum == "sha256:" + digest(data), "GitHub asset digest or size changed.")
        files[name] = data
    archive = files[candidate.archive]
    require(digest(archive) == candidate.checksum and files[candidate.sidecar] == candidate.checksum_file,
            "The ZIP or checksum no longer matches the tested build.")
    if not draft:
        public = request("github.com", "GET", urlsplit(candidate.link(tag)).path, {}, binary=True)
        require(public == archive, "The public download does not match the reviewed ZIP.")
        # Even an initially correct playtest can change while its files are being read.
        require_unchanged(gh, candidate, record, (details, assets), draft=False)
    return archive, (details, assets)


def update_release(gh, candidate, record, snapshot, changes, *, draft, approved_test=None):
    # GitHub's update endpoint has no conditional write. Recheck immediately before each edit.
    gh.check_main(candidate.commit)
    if approved_test is not None:
        require_unchanged(gh, candidate, *approved_test, draft=False)
    require_unchanged(gh, candidate, record, snapshot, draft=draft)
    gh.api(f"/releases/{record['release']}", "PATCH", changes)


def approved_archive(gh, candidate, record):
    """Only an approved playtest can have its display details restored."""
    archive, snapshot = check_release(gh, candidate, record, draft=False, allow_playtest_edits=True)
    expected = candidate.description(candidate.playtest)
    changes = {k: v for k, v in expected.items() if snapshot[0][k] != v}
    if changes:
        update_release(gh, candidate, record, snapshot, {**changes, "make_latest": "false"}, draft=False)
        # Strict readback, including the anonymous download. Never retry a failed repair.
        archive, snapshot = check_release(gh, candidate, record, draft=False)
        summary(f"Restored the verified playtest details for `{candidate.playtest}`.")
    return archive, (record, snapshot)


def prepare(gh, candidate, tag, archive):
    require(0 < len(archive) <= MAX_ZIP and digest(archive) == candidate.checksum,
            "The received file differs from the verified package.")
    # Never depend on when the Releases API would create a missing tag.
    gh.check_main(candidate.commit)
    gh.reserve(candidate.reservation(tag))
    gh.check_main(candidate.commit)
    release = gh.api("/releases", "POST", {
        **candidate.description(tag), "draft": True, "tag_name": tag, "make_latest": "false",
    })
    rid = release["id"]
    require(number(rid) and release["draft"] is True and release["tag_name"] == tag,
            "Expected a new draft.")
    for name, data in ((candidate.archive, archive), (candidate.sidecar, candidate.checksum_file)):
        gh.upload(rid, name, data)
    record = candidate.record(tag, gh.api(f"/releases/{rid}"))
    _, snapshot = check_release(gh, candidate, record, draft=True)
    require(gh.read_tag(tag) == candidate.reservation(tag), "Check the reservation before continuing.")
    return record, snapshot


def publish(gh, candidate, record, receipt=None, *, approved_test=None):
    tag = record["tag"]
    stable = tag == candidate.stable
    require((stable and number(receipt) and approved_test is not None)
            or (not stable and receipt is None and approved_test is None),
            "Only a confirmed CurseForge submission can become Latest.")
    _, snapshot = check_release(gh, candidate, record, draft=True, receipt=receipt)
    update_release(gh, candidate, record, snapshot, {
        "draft": False, "prerelease": not stable, "make_latest": "true" if stable else "false",
    }, draft=True, approved_test=approved_test)
    check_release(gh, candidate, record, draft=False, receipt=receipt)
    if stable:
        require(gh.api("/releases/latest")["id"] == record["release"],
                "Verify GitHub Latest. Do not submit to CurseForge again.")


def history(gh, version, *, reviewed_tag=None):
    """Check every page, including draft releases and reserved tags without published releases."""
    current = version_key(version)
    stable = "v" + version
    tags = {t["name"] for t in gh.all("/tags")}
    releases = {}
    for release in gh.all("/releases"):
        name = release["tag_name"]
        require(name not in releases, "Multiple releases use the same tag. Check GitHub drafts.")
        releases[name] = release
        if release["draft"] and re.fullmatch(rf"v{VERSION}", name):
            require(reviewed_tag and name == stable, "Reconcile the previous stable draft first.")
    tests = []
    for name in tags | releases.keys():
        if re.fullmatch(rf"v{VERSION}", name):
            if reviewed_tag and name == stable:
                continue
            require(current > version_key(name[1:]), "A stable version at least this new exists.")
            require(name in releases and not releases[name]["draft"],
                    "An earlier stable reservation needs inspection.")
        match = re.fullmatch(PLAYTEST, name)
        if match and match[1] == version:
            require(name in tags and name in releases and not releases[name]["draft"],
                    "A playtest is missing or unfinished. Check its tag and release on GitHub.")
            require(releases[name]["prerelease"] or name == reviewed_tag,
                    "A different playtest is marked stable. Check its release on GitHub.")
            tests.append((match[2], int(match[3]), name))
    return sorted(tests), stable in tags, releases.get(stable)


def review_code(record):
    return record["tag"] + "@" + digest(encode(record))[:24]


def playtest(gh, commit, run, inputs, data, checksum):
    version = inputs["version"]
    channel = {"Beta": "beta", "RC": "rc"}.get(inputs["channel"])
    require(channel, "Choose Beta or RC.")
    gh.check_main(commit)
    tests, _, _ = history(gh, version)
    for _, _, tag in tests:
        previous = gh.read_tag(tag)
        require(previous["commit"] == commit and previous["candidate"]["checksum"] == checksum,
                "A changed revision or ZIP needs a new addon version.")
    require(not tests or tests[-1][0] <= channel, "Use RC after the first release candidate.")
    sequence = 1 + max((n for kind, n, _ in tests if kind == channel), default=0)
    tag = f"v{version}-{channel}.{sequence}"
    candidate = Candidate(tag, commit, run, checksum, inputs["game"], inputs["notes"].strip())
    record, _ = prepare(gh, candidate, tag, data)
    publish(gh, candidate, record)
    return candidate, review_code(record)


def confirmed_playtest(gh, commit, code):
    tag, _, fingerprint = code.partition("@")
    require(re.fullmatch(PLAYTEST, tag) and re.fullmatch("[a-f0-9]{24}", fingerprint),
            "Copy the entire review code from Create playtest.")
    reservation = gh.read_tag(tag)
    candidate = Candidate(**reservation["candidate"])
    require(candidate.playtest == tag and reservation == candidate.reservation(tag),
            "The playtest record changed.")
    require(candidate.commit == commit, "Main changed. Test a new addon version before approval.")
    record = candidate.record(tag, gh.api(f"/releases/tags/{tag}"))
    require(review_code(record) == code, "The code or playtest attachments changed.")
    run = gh.api(f"/actions/runs/{candidate.run}", checks=True)
    actor = run["actor"]
    require(run["id"] == candidate.run and run["repository"]["id"] == REPO_ID
            and actor["id"] == run["triggering_actor"]["id"] and actor["type"] == "User"
            and run["event"] == "workflow_dispatch" and run["run_attempt"] == 1
            and run["head_branch"] == "main" and run["head_sha"] == commit
            and run["path"] in (".github/workflows/playtest.yml", ".github/workflows/playtest.yml@main",
                                ".github/workflows/playtest.yml@refs/heads/main")
            and run["status"] == "completed" and run["conclusion"] == "success",
            "The original playtest workflow did not pass on this revision.")
    gh.check_playtester(actor["login"], actor["id"])
    return candidate, record


def stable(gh, cf, commit, inputs):
    require(inputs.get("approve") is True or inputs.get("approve") == "true",
            "Confirm the in-game test and both destinations.")
    gh.check_main(commit)
    code, separator, recovery = inputs["code"].strip().partition("+verified-file-")
    candidate, test_record = confirmed_playtest(gh, commit, code)
    tag = candidate.stable
    tests, reserved, draft = history(gh, candidate.version, reviewed_tag=candidate.playtest)
    require(tests and tests[-1][2] == candidate.playtest, "Review the newest playtest of this version.")
    saved_receipt = None
    if reserved or draft:
        # Never infer that a missing response means the upload failed.
        require(reserved and draft and draft["draft"],
                "This version already has a release, draft or tag. Check GitHub and CurseForge first.")
        require(gh.read_tag(tag) == candidate.reservation(tag),
                "The reservation belongs to another build.")
        require(separator and re.fullmatch("[1-9][0-9]{0,17}", recovery),
                "Submission status unknown. Verify the file on CurseForge before GitHub-only recovery.")
        # Recovery requires a new owner confirmation of the exact file ID, independent of the draft.
        receipt = int(recovery)
        record = candidate.record(tag, draft)
        if draft["body"] != candidate.description(tag)["body"]:
            require(draft["body"] == candidate.description(tag, receipt)["body"],
                    "The saved receipt does not match the owner's confirmation.")
            saved_receipt = receipt
        _, snapshot = check_release(gh, candidate, record, draft=True, receipt=saved_receipt)
        _, approved_test = approved_archive(gh, candidate, test_record)
    else:
        require(not separator, "Recovery requires a previously reserved release.")
        data, approved_test = approved_archive(gh, candidate, test_record)
        cf.verify_game(candidate.game)
        require_unchanged(gh, candidate, *approved_test, draft=False)
        record, snapshot = prepare(gh, candidate, tag, data)
        gh.check_main(commit)
        require_unchanged(gh, candidate, *approved_test, draft=False)
        require_unchanged(gh, candidate, record, snapshot, draft=True)
        # Only the run that created the protected ref may send this request.
        try:
            receipt = cf.submit(candidate, data)
        except Exception:
            raise Stop("Upload outcome unknown. Check the CurseForge file list. Do not resubmit.") from None
        require(number(receipt), "Missing file ID. Check the CurseForge file list.")
        print(f"CurseForge file ID {receipt}. Submitted for review. Do not upload twice.", flush=True)
    if saved_receipt is None:
        update_release(gh, candidate, record, snapshot,
                       {"body": candidate.description(tag, receipt)["body"]}, draft=True)
    publish(gh, candidate, record, receipt, approved_test=approved_test)
    return candidate, receipt


def summary(text):
    if "GITHUB_STEP_SUMMARY" not in os.environ:
        print(text)
        return
    with Path(os.environ["GITHUB_STEP_SUMMARY"]).open("a", encoding="utf-8") as stream:
        print(text, file=stream)


def main(task):
    env = os.environ
    temp = Path(env["RUNNER_TEMP"])
    if task == "gate":
        report = json.loads((temp / "review.json").read_bytes())
        name, checksum = reviewed_package(report, Path("dist"))
        with Path(env["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as stream:
            print(f"archive={name}\ndigest={checksum}", file=stream)
        return
    require(task in ("playtest", "stable"), "Unknown task.")
    commit = dispatch_commit(env, task)
    inputs = json.loads(Path(env["GITHUB_EVENT_PATH"]).read_bytes())["inputs"]
    gh = GitHub(env.get("RELEASE_TOKEN"), env.get("CHECKS_TOKEN"))
    if task == "playtest":
        version = inputs["version"]
        version_key(version)
        path = temp / "verified" / f"ShiftHeal-{version}.zip"
        require(path.is_file() and not path.is_symlink() and 0 < path.stat().st_size <= MAX_ZIP,
                "Check that the version matches the addon on main.")
        gh.check_playtester(env["GITHUB_ACTOR"], int(env["GITHUB_ACTOR_ID"]))
        candidate, code = playtest(gh, commit, int(env["GITHUB_RUN_ID"]), inputs,
                                   path.read_bytes(), env["REVIEWED_DIGEST"])
        summary(f"## {candidate.playtest} is ready for testing\n\n"
                f"**Share this [direct ZIP download]({candidate.link(candidate.playtest)})** "
                f"or the [playtest page]({SITE}/releases/tag/{candidate.playtest}).\n\n"
                f"Test `{candidate.archive}` on WoW Forever {candidate.game}. "
                f"Check the [notes]({SITE}/releases/tag/{candidate.playtest}) and "
                f"[CurseForge listing]({LISTING}) before approving.\n\n"
                f"SHA-256 `{candidate.checksum}`\n\n"
                f"Original notes for CurseForge and GitHub\n\n<pre>{html.escape(candidate.notes)}</pre>\n\n"
                f"Give this code to the owner for [Release stable]({SITE}/actions/workflows/stable.yml) "
                "after testing.\n\n"
                f"```text\n{code}\n```\n\nLatest is unchanged. Nothing was submitted to CurseForge.")
    else:
        candidate, file_id = stable(gh, CurseForge(env.get("CURSEFORGE_TOKEN")), commit, inputs)
        summary(f"## {candidate.stable} is [GitHub Latest]({SITE}/releases/tag/{candidate.stable})\n\n"
                f"[Download the tested ZIP]({candidate.link(candidate.stable)}) · "
                f"SHA-256 `{candidate.checksum}`\n\n"
                f"CurseForge file `{file_id}` was submitted for review. "
                "Check public access before announcing it. No further upload is needed.")


if __name__ == "__main__":
    try:
        main(sys.argv[1])
    except Stop as exc:
        summary(f"## Publication stopped\n\n{exc}\n\n"
                "Leave the tags and files in place. Check the run log and "
                f"[release guide]({SITE}/blob/main/docs/releases.md#if-a-run-stops) before retrying.")
        sys.exit(str(exc))
    except (OSError, HTTPException, ValueError, KeyError, TypeError, IndexError):
        sys.exit("Release check or transfer failed. Inspect the draft, tags and submission before retrying.")
