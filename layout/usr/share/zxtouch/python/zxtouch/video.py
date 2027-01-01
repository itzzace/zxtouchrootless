import socket
import struct
from typing import NamedTuple

from zxtouch import datahandler, tasktypes


VIDEO_MAGIC = b"ZXVF"
VIDEO_PROTOCOL_VERSION = 1
VIDEO_HEADER = struct.Struct("!4sBBHHHBBBBQII")
VIDEO_HEADER_SIZE = VIDEO_HEADER.size
MAX_ACCEPTANCE_LINE_BYTES = 1024
MAX_FRAME_PAYLOAD_BYTES = 16 * 1024 * 1024
RECV_CHUNK_SIZE = 65536

CODEC_H264 = 1
CODEC_MJPEG = 2

FLAG_KEYFRAME = 0x01
FLAG_CONFIG = 0x02
FLAG_ORIENTATION = 0x04
FLAG_DISCONTINUITY = 0x08

_CODEC_BY_NAME = {
    "h264": (CODEC_H264, "video/h264"),
    "mjpeg": (CODEC_MJPEG, "video/mjpeg"),
}
_NAME_BY_CODEC_ID = {
    CODEC_H264: "h264",
    CODEC_MJPEG: "mjpeg",
}


class VideoProtocolError(RuntimeError):
    """Raised when the video stream wire framing or metadata is malformed."""


class VideoFrame(NamedTuple):
    data: bytes
    codec: str
    width: int
    height: int
    orientation: int
    rotation_cw: int
    pts_us: int
    is_keyframe: bool
    sequence: int
    flags: int

    @property
    def has_config(self) -> bool:
        return bool(self.flags & FLAG_CONFIG)

    @property
    def orientation_changed(self) -> bool:
        return bool(self.flags & FLAG_ORIENTATION)

    @property
    def discontinuity(self) -> bool:
        return bool(self.flags & FLAG_DISCONTINUITY)

    @property
    def rotation_degrees(self) -> int:
        return (self.rotation_cw & 3) * 90


_VALID_H264_PROFILES = (
    "auto",
    "baseline",
    "constrained_baseline",
    "main",
    "high",
    "constrained_high",
)
_VALID_TRISTATE = ("auto", "on", "off")
_VALID_DOWNSAMPLING = ("auto", "average", "decimate")


def build_video_stream_request(
    *,
    codec="h264",
    fps=None,
    max_dim=None,
    bitrate=None,
    quality=None,
    rotate="auto",
    profile=None,
    llrc=None,
    ltr=None,
    refs=None,
    gop=None,
    max_qp=None,
    vbr_peak=None,
    downsampling=None,
    caps=False,
) -> bytes:
    if codec not in _CODEC_BY_NAME:
        raise ValueError("codec must be 'h264' or 'mjpeg'")
    if rotate not in ("auto", "raw"):
        raise ValueError("rotate must be 'auto' or 'raw'")

    if codec == "h264" and quality is not None:
        raise ValueError("quality is only supported for mjpeg streams")
    if codec == "mjpeg":
        if bitrate is not None:
            raise ValueError("bitrate is only supported for h264 streams")
        if any(x is not None for x in (profile, llrc, ltr, refs, gop, max_qp, vbr_peak)):
            raise ValueError("H.264 encoder options are only supported for h264 streams")

    if fps is None:
        fps = 30 if codec == "h264" else 15
    if not isinstance(fps, int) or isinstance(fps, bool) or not (1 <= fps <= 60):
        raise ValueError("fps must be an integer between 1 and 60")

    if max_dim is None:
        max_dim = 1280 if codec == "h264" else 960
    if not isinstance(max_dim, int) or isinstance(max_dim, bool) or not (160 <= max_dim <= 4096):
        raise ValueError("max_dim must be an integer between 160 and 4096")

    params = [
        "v={}".format(VIDEO_PROTOCOL_VERSION),
        "codec={}".format(codec),
        "fps={}".format(fps),
        "max_dim={}".format(max_dim),
        "rotate={}".format(rotate),
    ]

    if codec == "h264" and bitrate is not None:
        if not isinstance(bitrate, int) or isinstance(bitrate, bool) or not (100_000 <= bitrate <= 50_000_000):
            raise ValueError("bitrate must be an integer between 100000 and 50000000")
        params.append("bitrate={}".format(bitrate))

    if codec == "mjpeg" and quality is not None:
        if not isinstance(quality, int) or isinstance(quality, bool) or not (1 <= quality <= 100):
            raise ValueError("quality must be an integer between 1 and 100")
        params.append("quality={}".format(quality))

    if profile is not None:
        if profile not in _VALID_H264_PROFILES:
            raise ValueError("profile must be one of {}".format(", ".join(_VALID_H264_PROFILES)))
        params.append("profile={}".format(profile))

    if llrc is not None:
        if llrc not in _VALID_TRISTATE:
            raise ValueError("llrc must be 'auto', 'on', or 'off'")
        params.append("llrc={}".format(llrc))

    if ltr is not None:
        if ltr not in _VALID_TRISTATE:
            raise ValueError("ltr must be 'auto', 'on', or 'off'")
        params.append("ltr={}".format(ltr))

    if refs is not None:
        if refs == "auto":
            params.append("refs=auto")
        elif isinstance(refs, int) and not isinstance(refs, bool) and (1 <= refs <= 8):
            params.append("refs={}".format(refs))
        else:
            raise ValueError("refs must be 'auto' or an integer between 1 and 8")

    if gop is not None:
        if not isinstance(gop, int) or isinstance(gop, bool) or not (0 <= gop <= 600):
            raise ValueError("gop must be an integer between 0 and 600")
        params.append("gop={}".format(gop))

    if max_qp is not None:
        if max_qp == "auto":
            params.append("max_qp=auto")
        elif isinstance(max_qp, int) and not isinstance(max_qp, bool) and (10 <= max_qp <= 51):
            params.append("max_qp={}".format(max_qp))
        else:
            raise ValueError("max_qp must be 'auto' or an integer between 10 and 51")

    if vbr_peak is not None:
        if vbr_peak == "auto":
            params.append("vbr_peak=auto")
        elif isinstance(vbr_peak, int) and not isinstance(vbr_peak, bool) and (100 <= vbr_peak <= 300):
            params.append("vbr_peak={}".format(vbr_peak))
        else:
            raise ValueError("vbr_peak must be 'auto' or an integer between 100 and 300")

    if downsampling is not None:
        if downsampling not in _VALID_DOWNSAMPLING:
            raise ValueError("downsampling must be 'auto', 'average', or 'decimate'")
        params.append("downsampling={}".format(downsampling))

    if caps:
        params.append("caps=1")

    return datahandler.format_socket_data(tasktypes.TASK_VIDEO_STREAM, *params)


class VideoStream:
    """Dedicated TCP connection receiving framed H.264 Annex-B or MJPEG video."""

    def __init__(
        self,
        sock,
        *,
        codec: str,
        width: int,
        height: int,
        fps: int,
        orientation: int,
        rotation_cw: int,
        initial_buffer: bytearray,
        capabilities=(),
    ):
        self._sock = sock
        self._buf = initial_buffer
        self._closed = False
        self._last_pts_us = None

        self.codec = codec
        self._codec_id = _CODEC_BY_NAME[codec][0]
        self.width = width
        self.height = height
        self.fps = fps
        self.orientation = orientation
        self.rotation_cw = rotation_cw
        self.capabilities = frozenset(capabilities)

    @property
    def supports_inband_idr(self) -> bool:
        return "idr" in self.capabilities

    def request_idr(self) -> None:
        """Request an immediate IDR frame in-band on the active stream socket."""
        if self._closed:
            raise RuntimeError("Video stream is closed")
        if not self.supports_inband_idr:
            raise RuntimeError("Server did not advertise in-band IDR capability (open with caps=True)")
        self._sock.sendall(b"IDR\r\n")

    @classmethod
    def open(
        cls,
        host: str,
        port: int = 6000,
        *,
        codec: str = "h264",
        fps=None,
        max_dim=None,
        bitrate=None,
        quality=None,
        rotate: str = "auto",
        profile=None,
        llrc=None,
        ltr=None,
        refs=None,
        gop=None,
        max_qp=None,
        vbr_peak=None,
        downsampling=None,
        caps: bool = False,
        timeout: float = 5.0,
    ) -> "VideoStream":
        request = build_video_stream_request(
            codec=codec,
            fps=fps,
            max_dim=max_dim,
            bitrate=bitrate,
            quality=quality,
            rotate=rotate,
            profile=profile,
            llrc=llrc,
            ltr=ltr,
            refs=refs,
            gop=gop,
            max_qp=max_qp,
            vbr_peak=vbr_peak,
            downsampling=downsampling,
            caps=caps,
        )
        sock = socket.create_connection((str(host), int(port)), timeout=timeout)
        buf = bytearray()
        try:
            sock.settimeout(timeout)
            sock.sendall(request)
            line = cls._recv_acceptance_line(sock, buf)
            expected_mime = _CODEC_BY_NAME[codec][1]
            width, height, negotiated_fps, orientation, rotation_cw, capabilities = cls._parse_acceptance_line(
                line, expected_mime
            )
            return cls(
                sock,
                codec=codec,
                width=width,
                height=height,
                fps=negotiated_fps,
                orientation=orientation,
                rotation_cw=rotation_cw,
                initial_buffer=buf,
                capabilities=capabilities,
            )
        except Exception:
            try:
                sock.close()
            except OSError:
                pass
            raise

    @staticmethod
    def _recv_acceptance_line(sock, buf: bytearray) -> bytes:
        delimiter = b"\r\n"
        while True:
            idx = buf.find(delimiter)
            if idx >= 0:
                if idx + 2 > MAX_ACCEPTANCE_LINE_BYTES:
                    raise VideoProtocolError("ZXTouch video acceptance header exceeds 1024 bytes")
                line = bytes(buf[:idx])
                del buf[: idx + 2]
                return line

            if len(buf) >= MAX_ACCEPTANCE_LINE_BYTES:
                raise VideoProtocolError("ZXTouch video acceptance header exceeds 1024 bytes")

            chunk = sock.recv(4096)
            if not chunk:
                raise ConnectionError("ZXTouch video connection closed before handshake completed")
            buf.extend(chunk)

    @staticmethod
    def _parse_acceptance_line(line: bytes, expected_mime: str):
        fields = line.split(b";;")
        if not fields or fields[0] != b"0":
            error_message = "Unknown video stream error"
            if len(fields) >= 2 and fields[1]:
                error_message = fields[1].decode("utf-8", errors="replace")
            raise RuntimeError("ZXTouch video stream failed: {}".format(error_message))

        if len(fields) not in (9, 10):
            raise VideoProtocolError("Malformed ZXTouch video acceptance header")

        try:
            mime = fields[1].decode("ascii")
            version = int(fields[2].decode("ascii"))
            header_size = int(fields[3].decode("ascii"))
            width = int(fields[4].decode("ascii"))
            height = int(fields[5].decode("ascii"))
            fps = int(fields[6].decode("ascii"))
            orientation = int(fields[7].decode("ascii"))
            rotation_cw = int(fields[8].decode("ascii"))
            capabilities = ()
            if len(fields) == 10:
                caps_field = fields[9].decode("ascii")
                if not caps_field.startswith("caps="):
                    raise VideoProtocolError("Malformed ZXTouch video capabilities field")
                raw_caps = caps_field[5:]
                if raw_caps and raw_caps != "none":
                    capabilities = tuple(c for c in raw_caps.split(",") if c)
        except (UnicodeDecodeError, ValueError) as error:
            raise VideoProtocolError("Malformed ZXTouch video acceptance header") from error

        if mime != expected_mime:
            raise VideoProtocolError("Unexpected video MIME type: {}".format(mime))
        if version != VIDEO_PROTOCOL_VERSION:
            raise VideoProtocolError("Unsupported video protocol version: {}".format(version))
        if header_size != VIDEO_HEADER_SIZE:
            raise VideoProtocolError("Unsupported video frame header size: {}".format(header_size))
        if not (2 <= width <= 4096 and width % 2 == 0 and 2 <= height <= 4096 and height % 2 == 0):
            raise VideoProtocolError("Invalid initial video dimensions: {}x{}".format(width, height))
        if not (1 <= fps <= 60):
            raise VideoProtocolError("Invalid negotiated fps: {}".format(fps))
        if not (1 <= orientation <= 4):
            raise VideoProtocolError("Invalid initial orientation: {}".format(orientation))
        if not (0 <= rotation_cw <= 3):
            raise VideoProtocolError("Invalid initial rotation_cw: {}".format(rotation_cw))

        return width, height, fps, orientation, rotation_cw, capabilities

    def _recv_exact(self, size: int, *, allow_clean_eof: bool = False, what: str = "video frame"):
        if size < 0:
            raise ValueError("size must not be negative")
        if size == 0:
            return b""

        while len(self._buf) < size:
            remaining = size - len(self._buf)
            chunk = self._sock.recv(min(remaining, RECV_CHUNK_SIZE))
            if not chunk:
                if allow_clean_eof and len(self._buf) == 0:
                    return None
                raise ConnectionError(
                    "ZXTouch video connection closed after {}/{} {} bytes".format(
                        len(self._buf), size, what
                    )
                )
            self._buf.extend(chunk)

        data = bytes(self._buf[:size])
        del self._buf[:size]
        return data

    def read_frame(self):
        """Read and return the next VideoFrame, or None on clean EOF between frames."""
        if self._closed:
            return None

        try:
            raw_header = self._recv_exact(VIDEO_HEADER_SIZE, allow_clean_eof=True, what="header")
        except Exception:
            self.close()
            raise
        if raw_header is None:
            self.close()
            return None

        (
            magic,
            version,
            flags,
            header_size,
            width,
            height,
            orientation,
            codec_id,
            rotation_cw,
            reserved,
            pts_us,
            payload_length,
            sequence,
        ) = VIDEO_HEADER.unpack(raw_header)

        if magic != VIDEO_MAGIC:
            self.close()
            raise VideoProtocolError("Invalid video frame magic: {!r}".format(magic))
        if version != VIDEO_PROTOCOL_VERSION:
            self.close()
            raise VideoProtocolError("Unsupported video frame version: {}".format(version))
        if header_size != VIDEO_HEADER_SIZE:
            self.close()
            raise VideoProtocolError("Invalid video frame header size: {}".format(header_size))
        if reserved != 0 or (flags & ~0x0F):
            self.close()
            raise VideoProtocolError("Unsupported reserved bits in video frame header")
        if codec_id != self._codec_id:
            self.close()
            raise VideoProtocolError("Unexpected codec id {} in frame header".format(codec_id))
        if not (2 <= width <= 4096 and width % 2 == 0 and 2 <= height <= 4096 and height % 2 == 0):
            self.close()
            raise VideoProtocolError("Invalid video frame dimensions: {}x{}".format(width, height))
        if not (1 <= orientation <= 4):
            self.close()
            raise VideoProtocolError("Invalid video frame orientation: {}".format(orientation))
        if not (0 <= rotation_cw <= 3):
            self.close()
            raise VideoProtocolError("Invalid video frame rotation_cw: {}".format(rotation_cw))
        if payload_length <= 0 or payload_length > MAX_FRAME_PAYLOAD_BYTES:
            self.close()
            raise VideoProtocolError("Invalid video payload length: {}".format(payload_length))
        if self._last_pts_us is not None and pts_us < self._last_pts_us:
            self.close()
            raise VideoProtocolError("Non-monotonic video PTS: {} < {}".format(pts_us, self._last_pts_us))

        try:
            payload = self._recv_exact(payload_length, allow_clean_eof=False, what="payload")
        except Exception:
            self.close()
            raise

        self._last_pts_us = pts_us
        self.width = width
        self.height = height
        self.orientation = orientation
        self.rotation_cw = rotation_cw

        return VideoFrame(
            data=payload,
            codec=_NAME_BY_CODEC_ID[codec_id],
            width=width,
            height=height,
            orientation=orientation,
            rotation_cw=rotation_cw,
            pts_us=pts_us,
            is_keyframe=bool(flags & FLAG_KEYFRAME),
            sequence=sequence,
            flags=flags,
        )

    def __iter__(self):
        return self

    def __next__(self) -> VideoFrame:
        frame = self.read_frame()
        if frame is None:
            raise StopIteration
        return frame

    def iter_annexb(self):
        """Yield raw H.264 Annex-B access unit bytes suitable for ffplay/ffmpeg."""
        if self.codec != "h264":
            raise ValueError("iter_annexb() is only supported for h264 video streams")
        for frame in self:
            yield frame.data

    def write_annexb(self, output):
        """Write raw H.264 Annex-B access units to a binary file-like object."""
        for payload in self.iter_annexb():
            view = memoryview(payload)
            while view:
                written = output.write(view)
                if written is None:
                    break
                if written <= 0:
                    raise OSError("Short write of 0 bytes while writing Annex-B output")
                view = view[written:]
            if hasattr(output, "flush"):
                output.flush()

    def close(self):
        if self._closed:
            return
        self._closed = True
        try:
            self._sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        try:
            self._sock.close()
        except OSError:
            pass

    def __enter__(self) -> "VideoStream":
        return self

    def __exit__(self, exc_type, exc, tb):
        self.close()
        return False
