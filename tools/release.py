"""Owner-dispatched releases. The publisher reads data only and never executes the ZIP."""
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


def owner_dispatch(env, task):
    require(env.get("GITHUB_REPOSITORY") == REPO
            and env.get("GITHUB_REPOSITORY_ID") == str(REPO_ID)
            and env.get("GITHUB_REPOSITORY_OWNER_ID") == str(OWNER_ID)
            and env.get("GITHUB_ACTOR_ID") == str(OWNER_ID)
            and env.get("GITHUB_ACTOR") == env.get("GITHUB_TRIGGERING_ACTOR") == OWNER
            and env.get("GITHUB_EVENT_NAME") == "workflow_dispatch"
            and env.get("GITHUB_RUN_ATTEMPT") == "1"
            and env.get("GITHUB_REF") == "refs/heads/main"
            and env.get("GITHUB_REF_PROTECTED") == "true"
            and env.get("GITHUB_WORKFLOW_REF") == f"{REPO}/.github/workflows/{task}.yml@refs/heads/main"
            and re.fullmatch("[a-f0-9]{40}", env.get("GITHUB_SHA", ""))
            and env.get("GITHUB_WORKFLOW_SHA") == env["GITHUB_SHA"],
            "Use a new owner dispatch on protected main.")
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


def check_release(gh, candidate, record, *, draft, receipt=None):
    """Compare the two stored assets by ID and content. Never extract or run either file."""
    tag = record["tag"]
    release = gh.api(f"/releases/{record['release']}")
    expected = candidate.description(tag, receipt)
    require(release["draft"] is draft and release["tag_name"] == tag
            and release["author"]["id"] == OWNER_ID
            and all(release[k] == v for k, v in expected.items())
            and candidate.record(tag, release) == record, "The release or its attachments changed.")
    files = {}
    for asset in release["assets"]:
        name = asset["name"]
        require(asset["state"] == "uploaded" and asset["uploader"]["id"] == OWNER_ID
                and 0 < asset["size"] <= MAX_ZIP, "Check the asset owner and upload state.")
        data = gh.api(f"/releases/assets/{asset['id']}", binary=True)
        require(len(data) == asset["size"] and asset["digest"] == "sha256:" + digest(data),
                "GitHub asset digest or size changed.")
        files[name] = data
    archive = files[candidate.archive]
    require(digest(archive) == candidate.checksum and files[candidate.sidecar] == candidate.checksum_file,
            "The ZIP or checksum no longer matches the tested build.")
    if not draft:
        public = request("github.com", "GET", urlsplit(candidate.link(tag)).path, {}, binary=True)
        require(public == archive, "The public download does not match the reviewed ZIP.")
    return archive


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
    check_release(gh, candidate, record, draft=True)
    require(gh.read_tag(tag) == candidate.reservation(tag), "Check the reservation before continuing.")
    return record


def publish(gh, candidate, record, receipt=None):
    tag = record["tag"]
    stable = tag == candidate.stable
    require((stable and number(receipt)) or (not stable and receipt is None),
            "Only a confirmed CurseForge submission can become Latest.")
    require(gh.read_tag(tag) == candidate.reservation(tag), "The reserved version changed.")
    check_release(gh, candidate, record, draft=True, receipt=receipt)
    gh.check_main(candidate.commit)
    gh.api(f"/releases/{record['release']}", "PATCH",
           {"draft": False, "prerelease": not stable, "make_latest": "true" if stable else "false"})
    check_release(gh, candidate, record, draft=False, receipt=receipt)
    if stable:
        require(gh.api("/releases/latest")["id"] == record["release"],
                "Verify GitHub Latest. Do not submit to CurseForge again.")


def history(gh, version, *, promotion=False):
    """Check every page, including draft releases and reserved tags without published releases."""
    current = version_key(version)
    stable = "v" + version
    tags = {t["name"] for t in gh.all("/tags")}
    releases = {r["tag_name"]: r for r in gh.all("/releases")}
    for name, release in releases.items():
        if release["draft"] and re.fullmatch(rf"v{VERSION}", name):
            require(promotion and name == stable, "Reconcile the previous stable draft first.")
    tests = []
    for name in tags | releases.keys():
        if re.fullmatch(rf"v{VERSION}", name):
            if promotion and name == stable:
                continue
            require(current > version_key(name[1:]), "A stable version at least this new exists.")
            require(name in releases and not releases[name]["draft"],
                    "An earlier stable reservation needs inspection.")
        match = re.fullmatch(PLAYTEST, name)
        if match and match[1] == version:
            require(name in tags and name in releases and not releases[name]["draft"]
                    and releases[name]["prerelease"], "Check the unfinished playtest first.")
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
    record = prepare(gh, candidate, tag, data)
    publish(gh, candidate, record)
    return candidate, review_code(record)


def confirmed_playtest(gh, commit, code):
    tag, _, fingerprint = code.partition("@")
    require(re.fullmatch(PLAYTEST, tag) and re.fullmatch("[a-f0-9]{24}", fingerprint),
            "Copy the entire review code from Create playtest.")
    reservation = gh.read_tag(tag)
    candidate = Candidate(**reservation["candidate"])
    require(candidate.playtest == tag and candidate.commit == commit
            and reservation == candidate.reservation(tag), "The playtest record or revision changed.")
    record = candidate.record(tag, gh.api(f"/releases/tags/{tag}"))
    require(review_code(record) == code, "The code or playtest attachments changed.")
    run = gh.api(f"/actions/runs/{candidate.run}", checks=True)
    require(run["id"] == candidate.run and run["repository"]["id"] == REPO_ID
            and run["actor"]["id"] == run["triggering_actor"]["id"] == OWNER_ID
            and run["event"] == "workflow_dispatch" and run["run_attempt"] == 1
            and run["head_branch"] == "main" and run["head_sha"] == commit
            and run["path"] in (".github/workflows/playtest.yml", ".github/workflows/playtest.yml@main",
                                ".github/workflows/playtest.yml@refs/heads/main")
            and run["status"] == "completed" and run["conclusion"] == "success",
            "The original playtest workflow did not pass on this revision.")
    return candidate, check_release(gh, candidate, record, draft=False)


def stable(gh, cf, commit, inputs):
    require(inputs.get("approve") is True or inputs.get("approve") == "true",
            "Confirm the in-game test and both destinations.")
    gh.check_main(commit)
    code, separator, recovery = inputs["code"].strip().partition("+verified-file-")
    candidate, data = confirmed_playtest(gh, commit, code)
    tag = candidate.stable
    tests, reserved, draft = history(gh, candidate.version, promotion=True)
    require(tests and tests[-1][2] == candidate.playtest, "Review the newest playtest of this version.")
    if reserved or draft:
        # Never infer that a missing response means the upload failed.
        require(reserved and draft and draft["draft"], "This version is already released or reserved.")
        require(gh.read_tag(tag) == candidate.reservation(tag),
                "The reservation belongs to another build.")
        require(separator and re.fullmatch("[1-9][0-9]{0,17}", recovery),
                "Submission status unknown. Verify the file on CurseForge before GitHub-only recovery.")
        # Recovery requires a new owner confirmation of the exact file ID, independent of the draft.
        receipt = int(recovery)
        record = candidate.record(tag, draft)
        if draft["body"] == candidate.description(tag)["body"]:
            check_release(gh, candidate, record, draft=True)
            gh.api(f"/releases/{record['release']}", "PATCH",
                   {"body": candidate.description(tag, receipt)["body"]})
        else:
            require(draft["body"] == candidate.description(tag, receipt)["body"],
                    "The saved receipt does not match the owner's confirmation.")
    else:
        require(not separator, "Recovery requires a previously reserved release.")
        cf.verify_game(candidate.game)
        record = prepare(gh, candidate, tag, data)
        gh.check_main(commit)
        # Only the run that created the protected ref may send this request.
        try:
            receipt = cf.submit(candidate, data)
        except Exception:
            raise Stop("Upload outcome unknown. Check the CurseForge file list. Do not resubmit.") from None
        require(number(receipt), "Missing file ID. Check the CurseForge file list.")
        print(f"CurseForge file ID {receipt}. Submitted for review. Do not upload twice.", flush=True)
        gh.api(f"/releases/{record['release']}", "PATCH",
               {"body": candidate.description(tag, receipt)["body"]})
    publish(gh, candidate, record, receipt)
    return candidate, receipt


def summary(text):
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
    commit = owner_dispatch(env, task)
    inputs = json.loads(Path(env["GITHUB_EVENT_PATH"]).read_bytes())["inputs"]
    gh = GitHub(env.get("RELEASE_TOKEN"), env.get("CHECKS_TOKEN"))
    if task == "playtest":
        version = inputs["version"]
        version_key(version)
        path = temp / "verified" / f"ShiftHeal-{version}.zip"
        require(path.is_file() and not path.is_symlink() and 0 < path.stat().st_size <= MAX_ZIP,
                "Check that the version matches the addon on main.")
        candidate, code = playtest(gh, commit, int(env["GITHUB_RUN_ID"]), inputs,
                                   path.read_bytes(), env["REVIEWED_DIGEST"])
        summary(f"## {candidate.playtest} is ready for testing\n\n"
                f"**Share this [direct ZIP download]({candidate.link(candidate.playtest)})** "
                f"or the [playtest page]({SITE}/releases/tag/{candidate.playtest}).\n\n"
                f"Test `{candidate.archive}` on WoW Forever {candidate.game}. "
                f"Check the [notes]({SITE}/releases/tag/{candidate.playtest}) and "
                f"[CurseForge listing]({LISTING}) before approving.\n\n"
                f"SHA-256 `{candidate.checksum}`\n\n"
                f"After testing, copy this code to [Release stable]({SITE}/actions/workflows/stable.yml).\n\n"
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
        sys.exit(str(exc))
    except (OSError, HTTPException, ValueError, KeyError, TypeError, IndexError):
        sys.exit("Release check or transfer failed. Inspect the draft, tags and submission before retrying.")
