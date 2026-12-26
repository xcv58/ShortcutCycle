"""Exercise media comparisons with the labels shown on the Mac version page."""
import tempfile
import unittest
from pathlib import Path

import app_store_release_audit as audit


class StoreMediaTests(unittest.TestCase):
    def setUp(self):
        manifest = audit.load_release_manifest(audit.RELEASE_MANIFEST_PATH)
        self.local = {"manifest": manifest, "project": {}}
        for key, field in (("previewVideos", "preview_videos"), ("screenshots", "screenshots")):
            self.local[field] = [{"name": Path(p).name} for p in manifest["media"][key]]

    def compare(self, snapshot):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "mac.txt"
            path.write_text(snapshot)
            actual = audit.parse_asc_snapshot(path)
        return {f.code: f.severity for f in audit.audit_against_asc(self.local, actual)}

    def test_saved_mac_media(self):
        snapshot = """button App Preview ShortcutCycle.mp4
container App Preview ShortcutCycle.mp4
button Screenshot 01-Browsers.png
button Screenshot 02-Groups.png
button Screenshot 03-Preview.png
button Screenshot 04-Cycling.png
button Screenshot 05-Menu-Bar.png
button Screenshot 06-Backups.png
text 1 of 3 App Previews
text 6 of 10 App Screenshots
text Upload your builds using one of several tools."""
        results = self.compare(snapshot)
        for kind in ("preview", "screenshot"):
            self.assertEqual(results[f"asc_{kind}_count"], "pass")
            self.assertEqual(results[f"asc_{kind}_order"], "pass")
        self.assertEqual(results["asc_build_missing"], "block")

    def test_previous_counts_do_not_pass(self):
        results = self.compare("3 of 3 App Previews\n10 of 10 Screenshots")
        self.assertEqual(results["asc_preview_count"], "block")
        self.assertEqual(results["asc_screenshot_count"], "block")

    def test_reordered_screenshots_are_reported(self):
        names = [item["name"] for item in self.local["screenshots"]]
        snapshot = "\n".join(f"button Screenshot {name}" for name in reversed(names))
        results = self.compare(snapshot + "\n6 of 10 App Screenshots")
        self.assertEqual(results["asc_screenshot_count"], "pass")
        self.assertEqual(results["asc_screenshot_order_differs"], "warn")


if __name__ == "__main__":
    unittest.main()
