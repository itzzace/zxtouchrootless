import hashlib
import hmac
import socket

from zxtouch import tasktypes


class ZXTouchAuthError(ConnectionError):
    """The device refused the connection. The message says what to do about it."""


def is_local(host):
    host = str(host).strip().lower()
    return host in ("localhost", "::1") or host.startswith("127.")


def proof(password, nonce):
    message = "zxtouch-auth:" + nonce
    return hmac.new(password.encode("utf-8"), message.encode("ascii"), hashlib.sha256).hexdigest()


def _read_line(sock):
    # One byte at a time so nothing that follows the reply is swallowed.
    line = bytearray()
    while not line.endswith(b"\r\n"):
        byte = sock.recv(1)
        if not byte:
            raise ZXTouchAuthError("ZXTouch closed the connection before answering")
        line.extend(byte)
        if len(line) > 1024:
            raise ZXTouchAuthError("Unexpected reply from ZXTouch")
    return line[:-2].decode("utf-8", errors="replace").split(";;")


def authenticate(sock, host, password=None, timeout=5.0):
    """Log in to a device over the network. Does nothing for a script on the device itself."""
    if is_local(host):
        return
    password = "" if password is None else str(password)
    previous = sock.gettimeout()
    sock.settimeout(timeout)
    try:
        sock.sendall("{}\r\n".format(tasktypes.TASK_AUTH).encode())
        try:
            reply = _read_line(sock)
        except socket.timeout:
            if password:
                raise ZXTouchAuthError("No answer from ZXTouch. Passwords need a newer version on the device.")
            return  # Versions without remote passwords ignore the request.

        if reply[0] == "0" and reply[1:2] == ["challenge"] and len(reply) == 3:
            if not password:
                raise ZXTouchAuthError(
                    "This device needs a password. Find it in the ZXTouch app, under Settings, "
                    'then use zxtouch("{}", password="...")'.format(host)
                )
            sock.sendall("{}{}\r\n".format(tasktypes.TASK_AUTH, proof(password, reply[2])).encode())
            reply = _read_line(sock)

        if reply[0] != "0":
            raise ZXTouchAuthError(reply[1] if len(reply) > 1 else "ZXTouch refused the connection")
    finally:
        sock.settimeout(previous)
