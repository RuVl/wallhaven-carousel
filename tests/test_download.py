import os
from pathlib import Path
import signal
import subprocess
import tempfile
import time
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "download.sh"
IMAGE = "\\377\\330image"


class DownloadTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.folder = self.root / "new folder"
        self.dest = self.folder / "wallhaven-test.jpg"
        self.calls = self.root / "calls"
        # Body N of TEST_BODIES (separated by |) answers call N, the last one the rest
        binary = self.root / "dms"
        binary.write_text(
            '#!/bin/sh\n'
            'while [ "$#" -gt 0 ]; do\n'
            '  case "$1" in -o) output=$2 ;; --timeout) echo "$2" >> "$TEST_CALLS" ;; esac\n'
            '  shift\n'
            'done\n'
            'n=$(wc -l < "$TEST_CALLS")\n'
            'body=$(printf "%s" "$TEST_BODIES" | cut -d "|" -f "$n")\n'
            'printf "$body" > "$output"\n'
            '[ "$body" != stalled ] || exec /bin/sleep 20\n'
            'sleep "${TEST_SLEEP-0}"\n'
            'exit "${TEST_EXIT-0}"\n'
        )
        binary.chmod(0o755)
        (self.root / "sleep").write_text('#!/bin/sh\n[ "$1" = 1 ] || exec /bin/sleep "$1"\n')
        (self.root / "sleep").chmod(0o755)
        self.env = dict(os.environ, PATH=f"{self.root}:{os.environ['PATH']}", TEST_CALLS=str(self.calls))

    def command(self, *copy, seconds="60"):
        return ["sh", str(SCRIPT), str(self.dest), "https://w.wallhaven.cc/full/test.jpg", "test-agent", seconds, *map(str, copy)]

    def run_download(self, *copy, bodies=IMAGE, **env):
        return subprocess.run(self.command(*copy), env=dict(self.env, TEST_BODIES=bodies, **env), capture_output=True).returncode

    def files(self):
        return sorted(p.name for p in self.folder.iterdir())

    def test_saves_into_a_new_folder(self):
        self.assertEqual(self.run_download(), 0)
        self.assertEqual(self.files(), ["wallhaven-test.jpg"])
        self.assertEqual(self.dest.read_bytes(), b"\xff\xd8image")

    def test_empty_and_html_answers_are_not_wallpapers(self):
        self.assertEqual(self.run_download(bodies="|<html>|" + IMAGE), 0)
        self.assertEqual(self.dest.read_bytes(), b"\xff\xd8image")
        self.dest.unlink()
        self.calls.unlink()
        self.assertEqual(self.run_download(bodies="<html>|<html>|<html>"), 1)
        self.assertEqual(self.files(), [])

    def test_all_tries_share_the_time_limit(self):
        self.assertEqual(self.run_download(TEST_EXIT="1", bodies="a|a|a"), 1)
        limits = [int(n) for n in self.calls.read_text().split()]
        self.assertEqual(len(limits), 3)
        self.assertGreaterEqual(limits[0], 59)
        self.assertLessEqual(limits[0], 60)
        self.assertEqual(self.files(), [])

    def test_a_stalled_try_is_given_up_and_repeated(self):
        started = time.monotonic()
        self.assertEqual(self.run_download(bodies="stalled|" + IMAGE, FETCH_STALL="2"), 0)
        self.assertLess(time.monotonic() - started, 10)
        self.assertEqual(self.dest.read_bytes(), b"\xff\xd8image")

    def test_uses_the_previewed_original(self):
        copy = self.root / "preview.jpg"
        copy.write_bytes(b"\xff\xd8preview")
        self.assertEqual(self.run_download(copy), 0)
        self.assertEqual(self.dest.read_bytes(), b"\xff\xd8preview")
        self.assertFalse(self.calls.exists())

    def test_a_missing_original_is_downloaded(self):
        self.assertEqual(self.run_download(self.root / "gone.jpg"), 0)
        self.assertEqual(self.dest.read_bytes(), b"\xff\xd8image")

    def test_an_interrupted_download_leaves_nothing(self):
        process = subprocess.Popen(self.command(), env=dict(self.env, TEST_BODIES=IMAGE, TEST_SLEEP="20"))
        part = Path(str(self.dest) + ".part")
        for _ in range(100):
            if part.exists():
                break
            time.sleep(0.02)
        self.assertTrue(part.exists())
        process.send_signal(signal.SIGTERM)
        self.assertEqual(process.wait(timeout=5), 1)
        self.assertEqual(self.files(), [])


if __name__ == "__main__":
    unittest.main()
