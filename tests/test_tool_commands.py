import base64
import json
import os
import sys
import unittest
from unittest import mock

from test_screenshot import make_device


def packed(value):
    return base64.b64encode(json.dumps(value).encode())


class ToolCommandsTests(unittest.TestCase):
    def device(self, *replies):
        device = make_device([reply + b"\r\n" for reply in replies])
        device._host = "127.0.0.1"
        script = mock.patch.object(sys.modules["__main__"], "__file__", "/s/My.bdl/main.py", create=True)
        script.start()
        self.addCleanup(script.stop)
        return device

    def test_simple_commands(self):
        device = self.device(*[b"0;;"] * 9)
        device.keep_awake()
        device.keep_awake(False)
        device.vibrate()
        device.play_sound("ding.mp3", volume=0.5, times=3)
        device.stop_sound()
        device.open_url("https://example.com/?a=1;;2")
        self.assertEqual(device.save_screenshot("shot.png", region=(1, 2, 3, 4)), "/s/My.bdl/shot.png")
        device.add_to_photos("/p/a.png")
        device.respring()
        self.assertEqual([line.decode().strip() for line in device.s.sent], [
            "361;;1", "361;;0", "362", "363;;play;;0.5;;3;;/s/My.bdl/ding.mp3", "363;;stop",
            "364;;https://example.com/?a=1;;2", "365;;1;;2;;3;;4;;/s/My.bdl/shot.png", "366;;/p/a.png", "368"])
        with self.assertRaisesRegex(RuntimeError, "Sound not found"):
            self.device(b"-1;;Sound not found: /x").play_sound("/x")

    def test_app_info_and_memory(self):
        info = {"name": "Game", "version": "1.2", "app_folder": "/a", "data_folder": "/d"}
        device = self.device(b"0;;" + packed(info), b"0;;512.5", b"0;;1500.0;;3000.0")
        self.assertEqual(device.app_info("com.game"), info)
        self.assertEqual(device.memory_used("com.game"), 512.5)
        self.assertEqual(device.memory_used(), (1500.0, 3000.0))
        self.assertEqual(device.s.sent, [b"367;;com.game\r\n", b"369;;com.game\r\n", b"369\r\n"])

    def test_form(self):
        given = {"Name": "Ann", "Runs": 3, "Speed": 2, "Sound": 1, "Server": "EU"}
        device = self.device(b"0;;" + packed(given))
        answers = device.ask_form("Farm", {"Name": "", "Runs": 10, "Speed": 1.5, "Sound": False, "Server": ["US", "EU"]},
                                  message="Hi", remember=True)
        self.assertEqual(answers, {"Name": "Ann", "Runs": 3, "Speed": 2.0, "Sound": True, "Server": "EU"})
        self.assertEqual([type(value) for value in answers.values()], [str, int, float, bool, str])
        sent = device.s.sent[0].decode().strip()
        self.assertTrue(sent.startswith("3610;;"))
        self.assertEqual(json.loads(base64.b64decode(sent[6:])), {
            "title": "Farm", "message": "Hi", "button": "OK", "remember": os.path.abspath("/s/My.bdl/main.py") + "|Farm",
            "fields": [{"name": "Name", "type": "text", "value": ""},
                       {"name": "Runs", "type": "number", "value": 10, "whole": True},
                       {"name": "Speed", "type": "number", "value": 1.5, "whole": False},
                       {"name": "Sound", "type": "switch", "value": False},
                       {"name": "Server", "type": "choice", "options": ["US", "EU"], "value": "US"}]})
        self.assertIsNone(self.device(b"0;;").ask_form("Farm", {"Name": ""}))
        for bad in ({}, {"A": None}, {"A": []}, {"A": [1, 2]}):
            with self.assertRaises(ValueError):
                self.device().ask_form("Farm", bad)


if __name__ == "__main__":
    unittest.main()
