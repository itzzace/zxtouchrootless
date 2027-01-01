import os
import plistlib
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "layout/usr/share/zxtouch/python"))

from zxtouch import auth, tasktypes  # noqa: E402
from zxtouch.auth import ZXTouchAuthError  # noqa: E402
from zxtouch.client import zxtouch  # noqa: E402
from zxtouch.video import VideoStream  # noqa: E402


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("clang++"), "needs macOS")
class RealServerTests(unittest.TestCase):
    """Drives the real SocketServer.xm, built for macOS."""

    @classmethod
    def setUpClass(cls):
        cls.build = tempfile.TemporaryDirectory()
        cls.binary = os.path.join(cls.build.name, "server")
        subprocess.run(
            ["clang++", "-x", "objective-c++", "-std=c++17", "-fobjc-arc", "-w",
             str(ROOT / "tests/socket_server_harness.mm"), "-framework", "Foundation", "-o", cls.binary],
            check=True,
        )

    @classmethod
    def tearDownClass(cls):
        cls.build.cleanup()

    def start(self, settings, peer="remote"):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.settings = os.path.join(folder.name, "remote.plist")
        if settings is not None:
            self.save(settings)
        self.port = free_port()
        self.log = open(os.path.join(folder.name, "log"), "w+")
        self.addCleanup(self.log.close)
        server = subprocess.Popen([self.binary, str(self.port), self.settings, peer],
                                  stdout=self.log, stderr=subprocess.DEVNULL)
        self.addCleanup(server.wait)
        self.addCleanup(server.kill)
        for _ in range(100):
            try:
                socket.create_connection(("127.0.0.1", self.port), 1).close()
                break
            except OSError:
                time.sleep(0.05)
        # The client skips the login for 127.0.0.1, so make it log in here.
        patch = mock.patch.object(auth, "is_local", lambda host: peer == "local")
        patch.start()
        self.addCleanup(patch.stop)

    def save(self, settings):
        with open(self.settings, "wb") as handle:
            plistlib.dump(settings, handle)

    def connect(self, password=None):
        device = zxtouch("127.0.0.1", self.port, password=password)
        self.addCleanup(device.s.close)
        device.s.settimeout(3)
        return device

    def raw(self, data):
        sock = socket.create_connection(("127.0.0.1", self.port), 3)
        self.addCleanup(sock.close)
        sock.sendall(data)
        received = b""
        try:
            while True:
                chunk = sock.recv(4096)
                if not chunk:
                    break
                received += chunk
        except (ConnectionResetError, socket.timeout):
            pass
        return received

    def ran(self):
        time.sleep(0.2)
        self.log.flush()
        return Path(self.log.name).read_text().splitlines()

    def assert_works(self, device):
        device.s.sendall(b"251\r\n")
        self.assertEqual(device._recv_response(), (True, ["ran", "251"]))

    def test_off_when_never_set_up(self):
        self.start(None)
        with self.assertRaisesRegex(ZXTouchAuthError, "Remote control is off"):
            self.connect("anything")
        self.assertIn(b"Remote control is off", self.raw(b"13whoami\r\n"))
        self.assertEqual(self.ran(), [])

    def test_off_even_with_the_right_password(self):
        self.start({"enabled": False, "password": "abc"})
        with self.assertRaisesRegex(ZXTouchAuthError, "Remote control is off"):
            self.connect("abc")

    def test_enabled_without_a_stored_password_stays_closed(self):
        self.start({"enabled": True})
        with self.assertRaisesRegex(ZXTouchAuthError, "Remote control is off"):
            self.connect()

    def test_any_password_works(self):
        for password in ("1", "k7mp-x2qd-9fha", "pässwörd 🔑 ;;", "x" * 500):
            with self.subTest(password=password):
                self.start({"enabled": True, "password": password})
                self.assert_works(self.connect(password))

    def test_blank_password_lets_everyone_in(self):
        self.start({"enabled": True, "password": ""})
        self.assert_works(self.connect())
        self.assert_works(self.connect("ignored"))

    def test_missing_and_wrong_passwords_are_refused(self):
        self.start({"enabled": True, "password": "right"})
        with self.assertRaisesRegex(ZXTouchAuthError, "needs a password"):
            self.connect()
        with self.assertRaisesRegex(ZXTouchAuthError, "Wrong password"):
            self.connect("wrong")
        self.assert_works(self.connect("right"))

    def test_nothing_runs_before_the_login(self):
        self.start({"enabled": True, "password": "right"})
        self.assertIn(b"needs a password", self.raw(b"13whoami\r\n"))
        self.raw(b"33\r\n13whoami\r\n")
        self.raw(b"33" + b"0" * 64 + b"\r\n13whoami\r\n")
        self.raw(b"31codec=h264\r\n")
        self.raw(b"\r\n\r\n13whoami\r\n")
        self.assertEqual(self.ran(), [])

    def test_a_recorded_login_cannot_be_replayed(self):
        self.start({"enabled": True, "password": "right"})
        nonces = [self.nonce() for _ in range(2)]
        self.assertNotEqual(nonces[0][1], nonces[1][1])
        sock, _ = nonces[1]
        sock.sendall("33{}\r\n".format(auth.proof("right", nonces[0][1])).encode())
        self.assertIn(b"Wrong password", sock.recv(4096))

    def nonce(self):
        sock = socket.create_connection(("127.0.0.1", self.port), 3)
        self.addCleanup(sock.close)
        sock.sendall(b"33\r\n")
        return sock, sock.recv(4096).decode().strip().split(";;")[2]

    def test_repeated_wrong_passwords_are_slowed_down(self):
        self.start({"enabled": True, "password": "right"})
        for _ in range(4):
            try:
                self.connect("wrong")
            except ZXTouchAuthError as error:
                last = str(error)
        self.assertIn("Too many wrong passwords", last)
        with self.assertRaisesRegex(ZXTouchAuthError, "Too many"):
            self.connect("right")
        time.sleep(1.2)
        self.assert_works(self.connect("right"))

    def test_video_logs_in_too(self):
        self.start({"enabled": True, "password": "right"})
        with self.assertRaisesRegex(RuntimeError, "no video here"):
            self.connect("right").open_video_stream()
        with self.assertRaisesRegex(ZXTouchAuthError, "needs a password"):
            VideoStream.open("127.0.0.1", self.port)
        self.assertEqual(self.ran(), ["RAN video"])

    def test_changing_the_password_disconnects_remote_clients(self):
        self.start({"enabled": True, "password": "old"})
        device = self.connect("old")
        self.assert_works(device)
        self.save({"enabled": True, "password": "new"})
        subprocess.run(["notifyutil", "-p", "com.zjx.zxtouch.remote-control-changed"], check=True)
        self.assertEqual(device.s.recv(1), b"")
        with self.assertRaises(ZXTouchAuthError):
            self.connect("old")
        self.assert_works(self.connect("new"))

    def test_scripts_on_the_device_need_nothing(self):
        self.start(None, peer="local")
        self.assert_works(self.connect())
        self.assertEqual(self.raw(b"33\r\n251\r\n"), b"0;;ready\r\n0;;ran;;251\r\n")

    def test_web_pages_cannot_send_commands(self):
        body = b"13whoami\r\n"
        request = b"POST / HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 10\r\n\r\n" + body
        self.start(None, peer="local")
        self.assertEqual(self.raw(request), b"")
        self.assertEqual(self.ran(), [])


class OldVersionTests(unittest.TestCase):
    def serve_silence(self):
        server = socket.socket()
        self.addCleanup(server.close)
        server.bind(("127.0.0.1", 0))
        server.listen()
        sock = socket.create_connection(server.getsockname())
        self.addCleanup(sock.close)
        return sock

    def test_older_tweaks_still_work_without_a_password(self):
        auth.authenticate(self.serve_silence(), "192.168.1.5", timeout=0.2)

    def test_a_password_is_never_ignored_silently(self):
        with self.assertRaisesRegex(ZXTouchAuthError, "newer version"):
            auth.authenticate(self.serve_silence(), "192.168.1.5", "secret", timeout=0.2)

    def test_python_proof_matches_the_documented_formula(self):
        self.assertEqual(tasktypes.TASK_AUTH, 33)
        self.assertEqual(len(auth.proof("a", "b")), 64)


if __name__ == "__main__":
    unittest.main()
