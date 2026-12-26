import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "colors.py"
MAGICK = shutil.which("magick") or shutil.which("convert")


@unittest.skipUnless(MAGICK, "ImageMagick is not installed")
class ColorsTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.folder = self.root / "walls"
        self.folder.mkdir()
        self.cache = self.root / "cache.json"

    def picture(self, name):
        plain = self.root / "plain.jpg"
        subprocess.run([MAGICK, "-size", "64x64", "xc:#d01010", str(plain)], check=True)
        plain.rename(self.folder / name)

    def colors(self, **env):
        out = subprocess.run(["python3", str(SCRIPT), str(self.folder), str(self.cache)],
                             env=dict(os.environ, **env), capture_output=True, text=True, check=True)
        return json.loads(out.stdout)

    def test_a_percent_sign_in_the_name(self):
        self.picture("a%d b.jpg")
        self.assertEqual(self.colors(), {"a%d b.jpg": ["red"]})

    def test_a_failure_is_tried_again_the_next_day(self):
        self.picture("a.jpg")
        broken = self.root / "bin"
        broken.mkdir()
        for name in ("magick", "convert"):
            (broken / name).write_text("#!/bin/sh\nexit 1\n")
            (broken / name).chmod(0o755)
        self.assertEqual(self.colors(PATH=f"{broken}:{os.environ['PATH']}"), {"a.jpg": []})
        self.assertEqual(self.colors(), {"a.jpg": []})
        cache = json.loads(self.cache.read_text())
        cache["a.jpg"]["failed"] -= 90000
        self.cache.write_text(json.dumps(cache))
        self.assertEqual(self.colors(), {"a.jpg": ["red"]})

    def test_failures_remembered_by_older_versions_are_tried_again(self):
        self.picture("a.jpg")
        self.cache.write_text(json.dumps({"a.jpg": {"m": (self.folder / "a.jpg").stat().st_mtime_ns, "c": []}}))
        self.assertEqual(self.colors(), {"a.jpg": ["red"]})


if __name__ == "__main__":
    unittest.main()
