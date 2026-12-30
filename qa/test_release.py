"""Offline contract tests. No external credentials or requests are used."""
from contextlib import redirect_stdout
from email import policy
from email.parser import BytesParser
from io import StringIO
import json
import os
from pathlib import Path
import re
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from urllib.parse import parse_qs

from tools import release as ship


COMMIT = "a" * 40
FILE = b"synthetic approved ZIP bytes"
INPUTS = {"version": "1.2.3", "game": "1.60.1", "channel": "Beta", "notes": "Easier party setup."}


class Services:
    """Persist remote records independently of the runner. A new dispatch reuses this state."""
    def __init__(self):
        self.owner = {"id": ship.OWNER_ID}
        self.repo = {"id": ship.REPO_ID, "owner": self.owner, "visibility": "public",
                     "full_name": ship.REPO, "default_branch": "main"}
        self.run = {"id": 25, "head_sha": COMMIT, "status": "completed", "conclusion": "success",
                    "head_branch": "main", "path": ".github/workflows/playtest.yml",
                    "event": "workflow_dispatch", "actor": self.owner, "triggering_actor": self.owner,
                    "run_attempt": 1, "repository": self.repo}
        self.game = {"name": "1.60.1", "gameVersionTypeID": 88568, "id": 17053}
        self.versions = [self.game]
        self.tags, self.objects, self.releases, self.files = {}, {}, {}, {}
        self.requests, self.submissions = [], []
        self.tip = COMMIT
        self.latest = None
        self.lose_receipt = self.lose_publish = self.bad_public = False

    def request(self, host, method, path, headers, data=None, *, binary=False):
        self.requests.append((host, method, path))
        if host == "wow.curseforge.com":
            assert headers["X-Api-Token"] == "example-curse" and "Authorization" not in headers
            if (method, path) == ("GET", "/api/game/versions"):
                return self.versions
            assert (method, path) == ("POST", "/api/projects/1906568/upload-file")
            assert self.latest is None
            head = f"Content-Type: {headers['Content-Type']}\r\n\r\n".encode()
            parts = list(BytesParser(policy=policy.default).parsebytes(head + data).iter_parts())
            assert [p.get_param("name", header="content-disposition") for p in parts] == ["metadata", "file"]
            metadata = json.loads(parts[0].get_payload(decode=True))
            assert "v" + metadata["displayName"].split()[-1] in self.tags
            self.submissions.append((metadata, parts[1].get_filename(), parts[1].get_payload(decode=True)))
            if self.lose_receipt:
                raise TimeoutError()
            return {"id": 123456}
        if host == "github.com":
            assert not headers and binary and method == "GET"
            for r in self.releases.values():
                if not r["draft"]:
                    for asset in r["assets"]:
                        if path == f"/{ship.REPO}/releases/download/{r['tag_name']}/{asset['name']}":
                            return b"wrong" if self.bad_public else self.files[asset["id"]]
            raise AssertionError("Missing public download")
        assert headers["Authorization"] == ("Bearer reader" if "/actions/runs/" in path else "Bearer publisher")
        assert "X-Api-Token" not in headers
        if path == "/user":
            return self.owner
        assert path.startswith(ship.API)
        route = path[len(ship.API):]
        if host == "uploads.github.com":
            rid, name = re.fullmatch(r"/releases/(\d+)/assets\?name=(.+)", route).groups()
            release = self.releases[int(rid)]
            assert method == "POST" and release["draft"]
            key = 500 + len(self.files)
            self.files[key] = data
            asset = {"name": name, "id": key, "uploader": self.owner, "state": "uploaded",
                     "size": len(data), "digest": "sha256:" + ship.digest(data)}
            release["assets"].append(asset)
            return asset
        assert host == "api.github.com"
        payload = json.loads(data) if data is not None else None
        if method == "GET":
            if route == "":
                return self.repo
            if route == "/git/ref/heads/main":
                return {"object": {"sha": self.tip}}
            if route.startswith("/git/ref/tags/"):
                return self.tags[route.split("/")[-1]]
            if route.startswith("/git/tags/"):
                return self.objects[route.split("/")[-1]]
            if route == "/actions/runs/25":
                return self.run
            if route.startswith(("/tags?", "/releases?")):
                collection, query = route.split("?", 1)
                params = parse_qs(query, strict_parsing=True)
                page = int(params["page"][0])
                size = int(params["per_page"][0])
                assert page >= 1 and 1 <= size <= 100
                rows = ([{"name": key} for key in self.tags] if collection == "/tags"
                        else list(self.releases.values()))
                return rows[(page - 1) * size:page * size]
            if route.startswith("/releases/tags/"):
                tag = route.split("/")[-1]
                return next(r for r in self.releases.values() if not r["draft"] and r["tag_name"] == tag)
            if route == "/releases/latest":
                return self.releases[self.latest]
            if route.startswith("/releases/assets/"):
                assert binary
                return self.files[int(route.split("/")[-1])]
            if route.startswith("/releases/"):
                return self.releases[int(route.split("/")[-1])]
        if method == "POST" and route == "/releases":
            assert payload["draft"] and payload["make_latest"] == "false"
            tag = payload["tag_name"]
            ref = self.tags[tag]["object"]
            assert ref["type"] == "tag" and self.objects[ref["sha"]]["tag"] == tag
            assert "target_commitish" not in payload
            rid = len(self.releases) + 1
            self.releases[rid] = dict(payload, id=rid, assets=[], author=self.owner)
            return self.releases[rid]
        if method == "POST" and route == "/git/tags":
            key = ship.digest(data)[:40]
            self.objects[key] = {"tag": payload["tag"], "sha": key, "message": payload["message"] + "\n",
                                 "object": {"type": payload["type"], "sha": payload["object"]}}
            return self.objects[key]
        if method == "POST" and route == "/git/refs":
            name = payload["ref"].removeprefix("refs/tags/")
            if name in self.tags:
                raise ship.Stop("Already reserved")
            self.tags[name] = {"ref": payload["ref"], "object": {"type": "tag", "sha": payload["sha"]}}
            return self.tags[name]
        if method == "PATCH" and route.startswith("/releases/"):
            r = self.releases[int(route.split("/")[-1])]
            assert r["draft"]
            if payload.get("draft") is False:
                assert r["tag_name"] in self.tags and len(r["assets"]) == 2
                if payload["make_latest"] == "true":
                    assert "123456" in r["body"] and len(self.submissions) == 1
                    if self.lose_publish:
                        raise TimeoutError()
                    self.latest = r["id"]
            r.update(payload)
            return r
        raise AssertionError((method, route))


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.remote = Services()
        fake = patch.object(ship, "request", side_effect=self.remote.request)
        fake.start()
        self.addCleanup(fake.stop)
        self.gh = ship.GitHub("publisher", "reader")
        self.cf = ship.CurseForge("example-curse")

    def create(self, **inputs):
        return ship.playtest(self.gh, COMMIT, 25, dict(INPUTS, **inputs), FILE, ship.digest(FILE))

    def promote(self, code, approved="true"):
        with redirect_stdout(StringIO()):
            return ship.stable(self.gh, self.cf, COMMIT, {"code": code, "approve": approved})

    def test_beta_then_rc_then_one_approval(self):
        beta, stale = self.create()
        self.assertEqual(beta.playtest, "v1.2.3-beta.1")
        self.assertEqual(self.create()[0].playtest, "v1.2.3-beta.2")
        rc, code = self.create(channel="RC")
        self.assertEqual(rc.playtest, "v1.2.3-rc.1")
        self.assertIsNone(self.remote.latest)
        self.assertFalse(any(h == "wow.curseforge.com" for h, _, _ in self.remote.requests))
        with self.assertRaises(ship.Stop):
            self.promote(stale)
        with self.assertRaises(ship.Stop):
            self.promote(code, "false")
        self.assertEqual(self.remote.submissions, [])
        self.assertEqual(self.promote(code), (rc, 123456))
        self.assertEqual(self.remote.submissions, [
            ({"displayName": "ShiftHeal Forever 1.2.3", "gameVersions": [17053], "changelogType": "text",
              "changelog": INPUTS["notes"], "releaseType": "release", "isMarkedForManualRelease": False},
             "ShiftHeal-1.2.3.zip", FILE)])
        latest = self.remote.releases[self.remote.latest]
        self.assertEqual(latest["tag_name"], "v1.2.3")
        self.assertFalse(latest["draft"] or latest["prerelease"])
        self.assertEqual(self.remote.files[latest["assets"][0]["id"]], FILE)
        self.assertIn("releases/download/v1.2.3/ShiftHeal-1.2.3.zip", latest["body"])
        self.assertIn("123456", latest["body"])
        with self.assertRaises(ship.Stop):
            self.promote(code)
        with self.assertRaises(ship.Stop):
            self.create()
        self.assertEqual(len(self.remote.submissions), 1)

    def test_both_reservations_are_verified_before_the_drafts(self):
        candidate, code = self.create()
        self.promote(code)
        events = [(method, path) for _, method, path in self.remote.requests]
        posts = [i for i, event in enumerate(events) if event == ("POST", ship.API + "/releases")]
        self.assertEqual(len(posts), 2)
        for tag, pos in zip((candidate.playtest, candidate.stable), posts):
            obj = self.remote.tags[tag]["object"]["sha"]
            read = ("GET", ship.API + "/git/tags/" + obj)
            self.assertLess(events.index(read), pos)
            self.assertEqual(self.gh.read_tag(tag), candidate.reservation(tag))

    def test_failed_reservation_creates_no_draft_or_submission(self):
        with patch.object(self.gh, "reserve", side_effect=ship.Stop("reservation failed")):
            with self.assertRaisesRegex(ship.Stop, "reservation failed"):
                self.create()
        self.assertFalse(self.remote.releases)
        _, code = self.create()
        with patch.object(self.gh, "reserve", side_effect=ship.Stop("reservation failed")):
            with self.assertRaisesRegex(ship.Stop, "reservation failed"):
                self.promote(code)
        self.assertEqual(list(self.remote.releases), [1])
        self.assertFalse(self.remote.submissions)

    def test_newest_playtest_on_second_page_governs_approval(self):
        for index in range(99):
            name = f"archive-{index}"
            self.remote.tags[name] = {}
            self.remote.releases[index + 1] = {"tag_name": name, "draft": False, "assets": []}
        _, old = self.create()
        newest, code = self.create()
        self.assertEqual(newest.playtest, "v1.2.3-beta.2")
        self.remote.requests.clear()
        with self.assertRaisesRegex(ship.Stop, "newest"):
            self.promote(old)
        self.assertFalse(self.remote.submissions)
        for name in ("tags", "releases"):
            paths = [p for _, method, p in self.remote.requests
                     if method == "GET" and p.startswith(f"{ship.API}/{name}?")]
            self.assertEqual(paths, [f"{ship.API}/{name}?per_page=100&page={n}" for n in (1, 2)])
        self.assertEqual(self.promote(code), (newest, 123456))
        self.assertEqual(len(self.remote.submissions), 1)

    def test_lost_receipt_never_retries_even_after_draft_removal(self):
        _, code = self.create()
        self.remote.lose_receipt = True
        with self.assertRaisesRegex(ship.Stop, "unknown"):
            self.promote(code)
        self.remote.lose_receipt = False
        with self.assertRaisesRegex(ship.Stop, "unknown"):
            self.promote(code)
        del self.remote.releases[2]
        with self.assertRaises(ship.Stop):
            self.promote(code)
        self.assertEqual(len(self.remote.submissions), 1)
        self.assertIsNone(self.remote.latest)

    def test_saved_receipt_resumes_only_the_github_step(self):
        _, code = self.create()
        self.remote.lose_publish = True
        with self.assertRaises(TimeoutError):
            self.promote(code)
        self.assertIn("123456", self.remote.releases[2]["body"])
        self.assertIsNone(self.remote.latest)
        self.remote.lose_publish = False
        with self.assertRaises(ship.Stop):
            self.promote(code)
        with self.assertRaises(ship.Stop):
            self.promote(code + "+verified-file-765432")
        self.assertEqual(self.promote(code + "+verified-file-123456")[1], 123456)
        self.assertEqual(len(self.remote.submissions), 1)
        self.assertEqual(self.remote.latest, 2)

    def test_explicit_reconciliation_never_starts_an_upload(self):
        _, code = self.create()
        verified = code + "+verified-file-123456"
        with self.assertRaises(ship.Stop):
            self.promote(verified)
        self.assertEqual(self.remote.submissions, [])
        self.remote.lose_receipt = True
        with self.assertRaises(ship.Stop):
            self.promote(code)
        self.assertEqual(self.promote(verified)[1], 123456)
        self.assertEqual(len(self.remote.submissions), 1)

    def test_main_moves_during_reservation(self):
        _, code = self.create()
        reserve = self.gh.reserve

        def move(record):
            reserve(record)
            self.remote.tip = "b" * 40

        with patch.object(self.gh, "reserve", move), self.assertRaises(ship.Stop):
            self.promote(code)
        self.assertFalse(self.remote.submissions)
        self.assertIsNone(self.remote.latest)

    def test_refuse_stale_or_edited_playtest_before_submission(self):
        _, code = self.create()
        with self.assertRaises(ship.Stop):
            self.promote(code + "0")
        original = self.remote.releases[1]
        for key, data, change in (
            ("notes", original, {"body": "changed"}),
            ("title", original, {"name": "changed"}),
            ("release ID", original, {"id": 111}),
            ("asset ID", original["assets"][0], {"id": 600}),
            ("readback", self.remote.files, {500: b"changed"}),
            ("sidecar", self.remote.files, {501: b"changed"}),
            ("workflow", self.remote.run, {"path": ".github/workflows/other.yml"}),
            ("failed run", self.remote.run, {"conclusion": "failure"}),
            ("other author", self.remote.run, {"actor": {"id": 1}}),
            ("rerun", self.remote.run, {"run_attempt": 2}),
            ("wrong repository", self.remote.repo, {"id": 1}),
        ):
            with self.subTest(key), patch.dict(data, change), self.assertRaises(ship.Stop):
                self.promote(code)
        self.remote.bad_public = True
        with self.assertRaises(ship.Stop):
            self.promote(code)
        self.remote.tip = "b" * 40
        with self.assertRaises(ship.Stop):
            self.promote(code)
        self.assertEqual(self.remote.submissions, [])
        self.assertEqual(len(self.remote.tags), 1)

    def test_reject_changed_payload_and_missing_inputs(self):
        for change in ({"version": "1.2.3-beta.1"}, {"channel": "stable"}, {"game": "1.0"},
                       {"notes": " "}, {"notes": "a\nb"}):
            with self.subTest(change), self.assertRaises(ship.Stop):
                self.create(**change)
        with self.assertRaises(ship.Stop):
            ship.playtest(self.gh, COMMIT, 25, INPUTS, FILE, "0" * 64)
        self.assertEqual(self.remote.releases, {})
        self.create()
        with self.assertRaises(ship.Stop):
            ship.playtest(self.gh, COMMIT, 25, INPUTS, b"different", ship.digest(b"different"))
        self.assertEqual(len(self.remote.releases), 1)

    def test_live_version_match_must_be_unique_and_forever(self):
        _, code = self.create()
        row = self.remote.game
        for rows in ([], [dict(row, gameVersionTypeID=42)], [dict(row, id=1)],
                     [dict(row, name="1.60.2")], [row, dict(row, id=2)]):
            with self.subTest(rows), self.assertRaises(ship.Stop):
                self.remote.versions = rows
                self.promote(code)
        self.assertEqual(self.remote.submissions, [])
        self.assertEqual(len(self.remote.releases), 1)

    def test_cli_summary_code_is_usable_for_promotion(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            event = root / "dispatch.json"
            summary = root / "summary.md"
            install = root / "verified"
            install.mkdir()
            (install / "ShiftHeal-1.2.3.zip").write_bytes(FILE)
            env = {
                "GITHUB_REPOSITORY": ship.REPO, "GITHUB_REPOSITORY_ID": str(ship.REPO_ID),
                "GITHUB_REPOSITORY_OWNER_ID": str(ship.OWNER_ID), "GITHUB_ACTOR_ID": str(ship.OWNER_ID),
                "GITHUB_ACTOR": ship.OWNER, "GITHUB_TRIGGERING_ACTOR": ship.OWNER,
                "GITHUB_RUN_ATTEMPT": "1", "GITHUB_EVENT_NAME": "workflow_dispatch",
                "GITHUB_REF": "refs/heads/main", "GITHUB_REF_PROTECTED": "true",
                "GITHUB_SHA": COMMIT, "GITHUB_WORKFLOW_SHA": COMMIT, "GITHUB_RUN_ID": "25",
                "GITHUB_WORKFLOW_REF": f"{ship.REPO}/.github/workflows/playtest.yml@refs/heads/main",
                "GITHUB_STEP_SUMMARY": str(summary), "GITHUB_EVENT_PATH": str(event),
                "RELEASE_TOKEN": "publisher", "REVIEWED_DIGEST": ship.digest(FILE), "RUNNER_TEMP": tmp,
            }
            for key in ("GITHUB_ACTOR", "GITHUB_TRIGGERING_ACTOR", "GITHUB_RUN_ATTEMPT",
                        "GITHUB_REF", "GITHUB_REF_PROTECTED", "GITHUB_WORKFLOW_REF",
                        "GITHUB_WORKFLOW_SHA", "GITHUB_REPOSITORY_ID", "GITHUB_EVENT_NAME"):
                with self.subTest(key), self.assertRaises(ship.Stop):
                    ship.owner_dispatch(dict(env, **{key: "wrong"}), "playtest")
            event.write_bytes(ship.encode({"inputs": INPUTS}))
            with patch.dict(os.environ, env, clear=True):
                ship.main("playtest")
            guide = summary.read_text(encoding="utf-8")
            self.assertIn("releases/download/v1.2.3-beta.1/ShiftHeal-1.2.3.zip", guide)
            code = re.search(r"v1\.2\.3-beta\.1@[a-f0-9]{24}", guide)[0]
            event.write_bytes(ship.encode({"inputs": {"code": code, "approve": "true"}}))
            env.update(GITHUB_WORKFLOW_REF=f"{ship.REPO}/.github/workflows/stable.yml@refs/heads/main",
                       CHECKS_TOKEN="reader", CURSEFORGE_TOKEN="example-curse")
            self.remote.run["path"] += "@main"
            with patch.dict(os.environ, env, clear=True), redirect_stdout(StringIO()):
                ship.main("stable")
            self.assertIn("123456", summary.read_text(encoding="utf-8"))

    def test_review_gate_rejects_pending_files_and_wrong_zip(self):
        with TemporaryDirectory() as tmp:
            folder = Path(tmp) / "1.2.3"
            folder.mkdir()
            name = "ShiftHeal-1.2.3.zip"
            path = folder / name
            path.write_bytes(FILE)
            checksum = ship.digest(FILE)
            info = {"name": name, "bytes": len(FILE), "sha256": checksum, "all_source_files_match": True,
                    "same_zip_as_local_build": True, "sidecar_matches": True, "manifest_matches": True}
            report = {"version": "1.2.3", "working_id": "ShiftHeal", "project_license": "MIT",
                      "strict_check": "passed", "notice_verified": True, "pending_provenance_count": 0,
                      "pending_inventory": [], "two_matching_in_memory_builds": True,
                      "local_build_sha256": checksum, "engineering_zip": info}
            self.assertEqual(ship.reviewed_package(report, Path(tmp)), (name, checksum))
            for patch_data in ({"strict_check": "blocked"}, {"pending_provenance_count": 1},
                               {"pending_inventory": ["x"]}, {"notice_verified": False}):
                with self.assertRaises(ship.Stop):
                    ship.reviewed_package(dict(report, **patch_data), Path(tmp))
            path.write_bytes(b"other")
            with self.assertRaises(ship.Stop):
                ship.reviewed_package(report, Path(tmp))

    def test_different_forever_target_uses_only_the_selected_version(self):
        self.remote.versions.append({"id": 17629, "gameVersionTypeID": 88568, "name": "1.60.2"})
        candidate, code = self.create(game="1.60.2")
        self.assertIn("1.60.2", self.remote.releases[1]["body"])
        self.assertEqual(self.promote(code)[0], candidate)
        self.assertEqual(self.remote.submissions[0][0]["gameVersions"], [17629])


class TransferTests(unittest.TestCase):
    @patch.object(ship, "HTTPSConnection")
    def test_signed_download_does_not_forward_authorization(self, connection):
        first = connection.return_value.getresponse.return_value
        first.status = 302
        first.getheader.return_value = "https://release-assets.githubusercontent.com/file?signature=example"
        other = unittest.mock.MagicMock()
        other.getresponse.return_value.status = 200
        other.getresponse.return_value.read.return_value = FILE
        connection.side_effect = [connection.return_value, other]
        result = ship.GitHub("example").api("/releases/assets/1", binary=True)
        self.assertEqual(result, FILE)
        self.assertNotIn("Authorization", other.request.call_args.kwargs["headers"])

    @patch.object(ship, "HTTPSConnection")
    def test_submission_never_follows_a_redirect(self, connection):
        connection.return_value.getresponse.return_value.status = 302
        with self.assertRaises(ship.Stop):
            ship.request("wow.curseforge.com", "POST", "/api/projects/1906568/upload-file", {}, FILE)
        self.assertEqual(connection.call_count, 1)
