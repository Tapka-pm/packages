import hashlib
import json
import shutil
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import uppdates


class UppdatesTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        (self.root / ".github").mkdir()
        self.path = self.root / "packages/act/config.json"
        self.path.parent.mkdir(parents=True)
        shutil.copyfile(ROOT / "packages/act/config.json", self.path)
        self.recipe = json.loads(self.path.read_text("utf-8"))
        self.old = uppdates.current_version(self.recipe)
        self.new = "99.1.0"
        targets = self.recipe["versions"][self.old]["architectures"]
        self.repo, tag, _ = uppdates.asset_parts(targets["x64"]["download"]["url"])
        assets = [{"url": target["download"]["url"].replace("/" + tag + "/", "/v99.1.0/"),
                   "digest": None} for target in targets.values()]
        self.event = {"tag": "v99.1.0", "release_id": 42, "published_at": "2025-02-01T12:00:00Z",
                      "assets": assets, "parsed_assets": []}
        self.cursor = "2026-12-02T01:00:00.123456789Z"

    def fetch(self, repos, since):
        self.assertEqual(repos, [self.repo])
        return {"next_since": self.cursor, "releases": [
            {"type": "github", "repository": self.repo, "versions": [self.event, self.event]}]}

    def verify(self, asset, target, directory, version, previous, architecture):
        return {"url": asset["url"], "sha256": "a" * 64}

    def test_poll_deduplicates_and_preserves_server_cursor_even_when_empty(self):
        self.assertEqual(uppdates.poll(self.root, self.fetch, self.verify), [])
        result = json.loads(self.path.read_text("utf-8"))
        self.assertEqual(set(result["versions"]), {"latest", self.new})
        self.assertEqual(uppdates.current_version(result), self.new)
        entry = result["versions"][self.new]
        for arch, target in entry["architectures"].items():
            self.assertEqual(target["commands"], self.recipe["versions"][self.old]["architectures"][arch]["commands"])
            self.assertIn("/v99.1.0/", target["download"]["url"])
        following = "2026-12-02T02:00:00.000001Z"

        def fetch_empty(repos, since):
            self.assertEqual(since, self.cursor)
            return {"releases": [], "next_since": following}
        uppdates.poll(self.root, fetch_empty, self.verify)
        state = json.loads((self.root / uppdates.STATE).read_text())
        self.assertEqual(state["checkpoints"], [{"since": following, "repositories": [self.repo]}])
        self.assertEqual(state["processed"][self.repo], [42])

    def test_partial_architecture_retries_from_previous_cursor(self):
        before = self.path.read_bytes()
        previous = "2026-12-01T02:00:00.000001Z"
        checkpoints = [{"since": previous, "repositories": [self.repo]}]
        uppdates.write_json(self.root / uppdates.STATE, {"checkpoints": checkpoints, "processed": {}})
        self.event["assets"].pop()
        self.assertTrue(uppdates.poll(self.root, self.fetch, self.verify))
        self.assertEqual(self.path.read_bytes(), before)
        state = json.loads((self.root / uppdates.STATE).read_text())
        self.assertEqual(state["checkpoints"], checkpoints)
        self.assertEqual(state["processed"], {})

    def test_failed_api_call_does_not_persist_state(self):
        def fail(repos, since):
            raise TimeoutError()
        with self.assertRaises(TimeoutError):
            uppdates.poll(self.root, fail, self.verify)
        self.assertFalse((self.root / uppdates.STATE).exists())

    def test_version_lines_variants_and_foreign_assets(self):
        self.assertIsNone(uppdates.candidate("electron-38", "38.1.0", "v38.1.0", "v39.0.0"))
        self.assertIsNone(uppdates.candidate("act", "1.3", "v1.3", "v1.2.9"))
        self.assertIsNone(uppdates.candidate("bitwarden", "1.3", "desktop-v1.3", "cli-v1.4"))
        self.assertEqual(uppdates.candidate("bitwarden", "1.3", "desktop-v1.3", "desktop-v1.4"), "1.4")
        self.assertEqual(uppdates.versioned_name("7zip", "7z2606-arm64.exe", "26.06", "26.07"), "7z2607-arm64.exe")
        self.assertEqual(uppdates.versioned_name("demo", "win32-x64-v2.zip", "2", "3"), "win32-x64-v3.zip")
        self.event["assets"][0]["url"] = self.event["assets"][0]["url"].replace("github.com/", "github.com/foreign/")
        with self.assertRaises(uppdates.ReviewNeeded):
            uppdates.update_recipe(self.path, self.recipe, self.repo, self.event, self.verify)

    def test_archive_contents_and_publisher_checksum(self):
        target = {"install": {"type": "portable", "archive": "zip"}, "commands": {"app": "bin/app.exe"}}
        def download(url, path):
            with zipfile.ZipFile(path, "w") as z:
                z.writestr("bin/App.exe", b"fixture")
            return hashlib.sha256(path.read_bytes()).hexdigest()
        with patch.object(uppdates, "download_hash", download):
            args = (target, self.root, self.new, self.old, "x64")
            self.assertIn("sha256", uppdates.verify_asset({"url": "fixture"}, *args))
            with self.assertRaisesRegex(uppdates.ReviewNeeded, "digest"):
                uppdates.verify_asset({"url": "fixture", "digest": "sha256:" + "0"*64}, *args)
            target["commands"]["app"] = "wrong.exe"
            with self.assertRaisesRegex(uppdates.ReviewNeeded, "missing command"):
                uppdates.verify_asset({"url": "fixture"}, *args)

    @unittest.skipUnless(sys.platform == "win32", "Windows Installer database required")
    def test_msi_metadata_matches_recipe_hook(self):
        import msilib
        from msilib import schema
        from uppdates_msi import verify_msi
        package = ROOT / "packages/arduino-cli"
        family = "{96AEA20C-2FB2-431D-87A4-D7A6E57F70B7}"
        component = "{0C407434-5D0F-428A-A855-D823F6ACCE8D}"
        path = self.root / "test.msi"
        db = msilib.init_database(str(path), schema, "Test", msilib.gen_uuid(), "2.0.0", "Test")
        info = db.GetSummaryInformation(1)
        info.SetProperty(msilib.PID_TEMPLATE, "x64;1033")
        info.Persist()
        del info
        msilib.add_data(db, "Property", [("UpgradeCode", family), ("ALLUSERS", "1")])
        msilib.add_data(db, "Upgrade", [(family, None, "2.0.0", None, 0, None, "OLDPRODUCTS")])
        msilib.add_data(db, "Directory", [("TARGETDIR", None, "SourceDir")])
        msilib.add_data(db, "Component", [("App", component, "TARGETDIR", 256, None, "Exe")])
        msilib.add_data(db, "File", [("Exe", "App", "arduino-cli.exe", 100, None, None, 0, 1)])
        db.Commit()
        db.Close()
        verify_msi(path, package, "2.0.0", "1.0.0", "x64")
        with self.assertRaisesRegex(ValueError, "platform"):
            verify_msi(path, package, "2.0.0", "1.0.0", "arm64")
        with self.assertRaisesRegex(ValueError, "major upgrade"):
            verify_msi(path, package, "2.0.0", "3.0.0", "x64")
