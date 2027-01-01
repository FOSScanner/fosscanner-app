from pathlib import Path
import os
import re
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
RECIPE = ROOT / "contrib/fdroiddata/metadata/com.fosscanner.app.yml"
AUDITED_EXAMPLES = (
    "camera-0.12.2",
    "camera_android_camerax-0.7.6+1",
    "flutter_plugin_android_lifecycle-2.0.35",
    "flutter_svg-2.5.1",
    "image_picker-1.2.4",
    "image_picker_android-0.8.13+19",
    "path_provider-2.1.6",
    "path_provider_android-2.3.1",
    "url_launcher-6.3.3",
    "url_launcher_android-6.3.32",
)


def example_cleanup_command():
    # Read this known folded YAML scalar without adding a YAML test dependency.
    match = re.search(
        r"^      - (for package in [^\n]+(?:\n        [^\n]+)*)",
        RECIPE.read_text(),
        re.MULTILINE,
    )
    if match is None:
        raise AssertionError("Expected the audited example-cleanup loop")
    return " ".join(line.strip() for line in match.group(1).splitlines())


class FdroidRecipeTest(unittest.TestCase):
    def test_example_cleanup_tracks_reviewed_locked_packages(self):
        command = example_cleanup_command()
        packages = command.split(" in ", 1)[1].split("; do", 1)[0].split()
        self.assertEqual(packages, list(AUDITED_EXAMPLES))
        lock = (ROOT / "pubspec.lock").read_text()
        for package in packages:
            name, version = package.rsplit("-", 1)
            with self.subTest(package=package):
                block = re.search(
                    rf"^  {re.escape(name)}:\n((?:    [^\n]*\n)+)",
                    lock,
                    re.MULTILINE,
                )
                self.assertIsNotNone(block)
                self.assertIn(f'version: "{version}"', block.group(1))

    @unittest.skipUnless(shutil.which("bash"), "F-Droid cleanup requires Bash")
    def test_example_cleanup_preserves_runtime_and_unlisted_files(self):
        with tempfile.TemporaryDirectory(prefix="fdroid cache ") as directory:
            cache = Path(directory)
            retained = []
            deleted = []
            for package in (*AUDITED_EXAMPLES, "unlisted-package-1.0"):
                for relative in (
                    "example/android/build.gradle.kts",
                    "example/android/settings.gradle.kts",
                    "lib/runtime.dart",
                ):
                    path = cache / "hosted/pub.dev" / package / relative
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_text("fixture")
                    if package in AUDITED_EXAMPLES and relative.endswith("/build.gradle.kts"):
                        deleted.append(path)
                    else:
                        retained.append(path)
            # Missing example scripts are normal, so repeating must be harmless.
            for _ in range(2):
                subprocess.run(
                    ["bash", "-eu", "-o", "pipefail", "-c", example_cleanup_command()],
                    env={**os.environ, "PUB_CACHE": str(cache)},
                    check=True,
                    capture_output=True,
                    timeout=10,
                )
                self.assertTrue(all(not path.exists() for path in deleted))
                self.assertTrue(all(path.read_text() == "fixture" for path in retained))


if __name__ == "__main__":
    unittest.main()
