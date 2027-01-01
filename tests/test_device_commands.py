import base64
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime
from pathlib import Path
from unittest import mock

from test_screenshot import make_device
from zxtouch import control

APP = "com.example.game"


class DeviceCommandsTests(unittest.TestCase):
    def device(self, *replies):
        return make_device([reply + b"\r\n" for reply in replies])

    def test_apps(self):
        device = self.device(b"0;;1", b"0;;0", b"0;;1", b"0;;com.example.game;;0;;1")
        self.assertTrue(device.close_app(APP))
        self.assertFalse(device.close_app(APP))
        self.assertTrue(device.is_app_open(APP))
        self.assertEqual(device.front_app(), APP)
        self.assertEqual(device.s.sent, [b"341;;com.example.game\r\n"] * 2 + [b"342;;com.example.game\r\n", b"343\r\n"])
        with self.assertRaisesRegex(RuntimeError, "no app"):
            self.device(b"-1;;There is no app with the identifier x").close_app("x")
        with self.assertRaises(ValueError):
            self.device().close_app("a;;b")

    def test_open_app_waits_for_it(self):
        home, game = b"0;;com.apple.springboard;;0;;1", b"0;;com.example.game;;0;;1"
        with mock.patch.object(control.time, "sleep"):
            self.assertTrue(self.device(b"0", home, home, game).open_app(APP))
            self.assertFalse(self.device(b"0", home).open_app(APP, timeout=0))

    def test_buttons(self):
        device = self.device(b"0;;", b"0;;")
        device.press_button("home")
        device.press_button("volume_up", duration=1.5)
        self.assertEqual(device.s.sent, [b"344;;home;;50\r\n", b"344;;volume_up;;1500\r\n"])
        device = self.device(b"0;;")
        device.press_button(["power", "volume_up"])
        self.assertEqual(device.s.sent, [b"344;;power,volume_up;;50\r\n"])
        for bad in ("camera", [], ["home", "camera"]):
            with self.assertRaises(ValueError):
                self.device().press_button(bad)

    def test_lock_screen(self):
        device = self.device(b"0;;com.apple.springboard;;1;;0", b"0;;", b"0;;", b"0;;")
        self.assertTrue(device.is_locked())
        device.lock()
        device.unlock()
        device.unlock("a;;b 1")
        self.assertEqual(device.s.sent[1:], [b"345\r\n", b"346;;\r\n", b"346;;a;;b 1\r\n"])
        with self.assertRaisesRegex(RuntimeError, "not accepted"):
            self.device(b"-1;;The passcode was not accepted.").unlock("1")

    def scheduled(self, *args, **options):
        device = self.device(b"0;;")
        device.schedule(*args, **options)
        sent = device.s.sent[0].decode().strip()
        self.assertTrue(sent.startswith("351;;"))
        return json.loads(base64.b64decode(sent[5:]))

    def test_schedule(self):
        folder = control.SCRIPTS_FOLDER
        self.assertEqual(self.scheduled("Games/A", daily="08:30", days=["Mon", "friday"]),
                         {"script": folder + "Games/A.bdl", "at_start": False, "kind": "daily", "minutes": [510], "days": [2, 6]})
        self.assertEqual(self.scheduled("/x/A.bdl/", every=90, at_start=True),
                         {"script": "/x/A.bdl", "at_start": True, "kind": "every", "seconds": 90})
        self.assertEqual(self.scheduled("A", daily=["08:00", "20:30"])["minutes"], [480, 1230])
        when = datetime(2030, 1, 2, 3, 4)
        self.assertEqual(self.scheduled("A", once=when)["date"], when.timestamp())
        self.assertEqual(self.scheduled("A", at_start=True), {"script": folder + "A.bdl", "at_start": True})
        for bad in ({}, {"daily": "25:00"}, {"daily": "8"}, {"daily": []}, {"daily": "08:00", "every": 60}, {"every": 60, "days": ["mon"]},
                    {"daily": "08:00", "days": ["someday"]}, {"daily": "08:00", "days": []}):
            with self.subTest(bad), self.assertRaises(ValueError):
                self.device().schedule("A", **bad)

    def test_list_and_remove(self):
        rows = [{"script": "/A.bdl", "when": "Every hour", "at_start": False, "next": 1893553440},
                {"script": "/B.bdl", "when": "When the device starts", "at_start": True, "next": None}]
        device = self.device(b"0;;" + base64.b64encode(json.dumps(rows).encode()), b"0;;")
        found = device.schedules()
        self.assertEqual(found[0]["next"], datetime.fromtimestamp(1893553440))
        self.assertIsNone(found[1]["next"])
        device.unschedule("B")
        self.assertEqual(device.s.sent[1].decode(), "352;;" + control.SCRIPTS_FOLDER + "B.bdl\r\n")


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("clang"), "needs macOS")
class ScheduleRulesTests(unittest.TestCase):
    def test_schedule_rules(self):
        source = Path(__file__).with_name("script_schedule.m")
        with tempfile.TemporaryDirectory() as directory:
            executable = str(Path(directory) / "script_schedule")
            subprocess.run(["clang", "-fobjc-arc", "-Wall", "-Werror", str(source), "-framework", "Foundation",
                            "-o", executable], check=True)
            subprocess.run([executable, str(Path(directory) / "schedule.plist")], check=True, stdout=subprocess.DEVNULL)


if __name__ == "__main__":
    unittest.main()
