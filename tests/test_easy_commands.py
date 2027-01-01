import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from test_screenshot import make_device
from zxtouch import easy
from zxtouch.client import Match


class FakeClock:
    """Time that only moves when something sleeps."""

    def __init__(self):
        self.now = 100.0

    def monotonic(self):
        return self.now

    def sleep(self, seconds):
        self.now += max(0, seconds)


class EasyCommandsTests(unittest.TestCase):
    def setUp(self):
        self.clock = FakeClock()
        patch = mock.patch.object(easy, "time", self.clock)
        patch.start()
        self.addCleanup(patch.stop)

    def device(self, *replies, host="127.0.0.1"):
        device = make_device([reply + b"\r\n" for reply in replies])
        device._host = host
        return device

    def test_tap_holds_then_lifts(self):
        device = self.device()
        device.tap(10, 20, duration=2)
        self.assertEqual(device.s.sent, [b"1011010010000200\r\n", b"1010010010000200\r\n"])
        self.assertEqual(self.clock.now, 102)

    def test_finger_lifts_when_the_script_is_stopped(self):
        for action in (lambda d: d.tap(10, 20), lambda d: d.swipe(10, 20, 30, 40)):
            device = self.device()
            with mock.patch.object(self.clock, "sleep", side_effect=KeyboardInterrupt):
                with self.assertRaises(KeyboardInterrupt):
                    action(device)
            self.assertEqual(device.s.sent[-1], b"1010010010000200\r\n")

    def test_swipe_moves_evenly_to_the_end(self):
        device = self.device()
        device.swipe(0, 100, 60, 400, duration=0.5)
        self.assertEqual(device.s.sent[0], b"1011010000001000\r\n")
        self.assertEqual(device.s.sent[15], b"1012010030002500\r\n")
        self.assertEqual(device.s.sent[-2:], [b"1012010060004000\r\n", b"1010010060004000\r\n"])
        self.assertAlmostEqual(self.clock.now, 100.5)

    def test_find_images(self):
        device = self.device(b"0;;10,,20,,30,,41,,0.987,,0.0;;5,,6,,30,,41,,0.850,,0.0")
        found = device.find_images("/a b.png", region=(1, 2, 3, 4), threshold=0.7, other_sizes=True, limit=5)
        self.assertEqual(device.s.sent, [b"21/a b.png;;1;;0.7;;5;;1;;2;;3;;4\r\n"])
        self.assertEqual([(m.x, m.y, m.width, m.height, m.score) for m in found],
                         [(10, 20, 30, 41, 0.987), (5, 6, 30, 41, 0.85)])
        self.assertEqual(found[0].center, (25, 40))

    def test_turned_images_and_saved_pictures(self):
        device = self.device(b"0;;10,,20,,30,,41,,0.9,,37.5", b"0;;")
        self.assertEqual(device.find_image("/a.png", turned=True).angle, 37.5)
        device.find_image("/a.png", inside="/shot.png")
        self.assertEqual(device.s.sent, [b"21/a.png;;2;;0.8;;1;;0;;0;;0;;0\r\n", b"21/a.png;;0;;0.8;;1;;0;;0;;0;;0;;/shot.png\r\n"])
        with self.assertRaises(ValueError):
            self.device().find_image("/a.png", turned=True, other_sizes=True)

    def test_not_found_is_none_and_errors_are_raised(self):
        self.assertIsNone(self.device(b"0;;").find_image("/a.png"))
        self.assertEqual(self.device(b"0;;").find_colors("#000000"), [])
        with self.assertRaisesRegex(RuntimeError, "Image not found"):
            self.device(b"-1;;Image not found: /a.png").tap_image("/a.png")
        with self.assertRaisesRegex(RuntimeError, "no screenshot"):
            self.device(b"-1;;no screenshot").find_text("hi")

    def test_image_names_are_next_to_the_script(self):
        device = self.device(b"0;;")
        with mock.patch.object(sys.modules["__main__"], "__file__", "/scripts/My.bdl/main.py", create=True):
            device.find_image("button.png")
        self.assertTrue(device.s.sent[0].startswith(b"21/scripts/My.bdl/button.png;;"))
        with self.assertRaisesRegex(ValueError, "full path"):
            self.device(host="192.168.1.5").find_image("button.png")
        with self.assertRaises(ValueError):
            self.device().find_image("/a;;b.png")

    def test_find_color(self):
        device = self.device(b"0;;7,,8", b"0;;7,,8")
        match = device.find_color("#ff0010", also=[((1, 2, 3), -4, 5)], region=(0, 1, 2, 3), tolerance=6)
        device.find_color((255, 0, 16))
        self.assertEqual(device.s.sent, [
            b"282;;0;;1;;2;;3;;6;;1;;10;;255,,0,,16,,0,,0;;1,,2,,3,,-4,,5\r\n",
            b"282;;0;;0;;0;;0;;10;;1;;10;;255,,0,,16,,0,,0\r\n",
        ])
        self.assertEqual(match.center, (7, 8))
        for bad in ("#fff", (1, 2), (0, 0, 256)):
            with self.assertRaises(ValueError):
                self.device().find_color(bad)

    def test_find_text(self):
        reply = "0;;Claim  Reward,,now,,10,,20,,30,,40;;claim,,1,,2,,3,,4".encode()
        self.assertEqual(self.device(reply).find_text("claim reward").text, "Claim  Reward,,now")
        self.assertEqual(self.device(reply).find_text("CLAIM", exact=True).x, 1)
        self.assertIsNone(self.device(reply).find_text("nope"))
        with self.assertRaises(ValueError):
            self.device().find_text("  ")

    def test_waiting(self):
        device = self.device(b"0;;", b"0;;", b"0;;7,,8")
        self.assertEqual(device.wait_for_color("#000000", timeout=5, interval=1).x, 7)
        self.assertEqual(self.clock.now, 102)

        device = self.device(*[b"0;;"] * 20)
        self.assertIsNone(device.wait_for_color("#000000", timeout=2.5, interval=1))
        self.assertEqual(self.clock.now, 104.5)
        self.assertEqual(len(device.s.sent), 4)     # at 0, 1, 2 and 2.5 seconds

    def test_tap_what_was_found(self):
        device = self.device(b"0;;10,,20,,30,,40,,0.9,,0.0", b"0;;")
        self.assertIsInstance(device.tap_image("/a.png"), Match)
        self.assertEqual(device.s.sent[1:], [b"1011010025000400\r\n", b"1010010025000400\r\n"])
        self.assertIsNone(device.tap_image("/a.png"))
        self.assertEqual(len(device.s.sent), 4)

    def test_limits(self):
        for bad in (0, 101):
            with self.assertRaises(ValueError):
                self.device().find_images("/a.png", limit=bad)


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("clang"), "needs macOS")
class ScreenSearchTests(unittest.TestCase):
    def test_native_search(self):
        source = Path(__file__).with_name("screen_search.c")
        with tempfile.TemporaryDirectory() as directory:
            executable = str(Path(directory) / "screen_search")
            subprocess.run(["clang", "-O1", "-g", "-Wall", "-Wextra", "-Werror", "-fsanitize=address,undefined",
                            str(source), "-framework", "Accelerate", "-o", executable], check=True)
            subprocess.run([executable], check=True, stdout=subprocess.DEVNULL)


if __name__ == "__main__":
    unittest.main()
