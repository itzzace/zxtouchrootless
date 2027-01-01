"""Short commands for the things most scripts do: tap, swipe, and find something on the screen."""
import os
import sys
import time

from zxtouch import colorsearchtasktypes, datahandler, tasktypes
from zxtouch.auth import is_local
from zxtouch.touchtypes import TOUCH_DOWN, TOUCH_MOVE, TOUCH_UP

WHOLE_SCREEN = (0, 0, 0, 0)


class Match:
    """Something found on the screen, in pixels from the top-left."""

    def __init__(self, x, y, width=1, height=1, score=1.0, text="", angle=0):
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.score = score
        self.text = text
        self.angle = angle

    @property
    def center(self):
        """The middle of it, as (x, y)."""
        return self.x + self.width // 2, self.y + self.height // 2

    def __repr__(self):
        text = ", text={!r}".format(self.text) if self.text else ""
        return "Match(x={}, y={}, width={}, height={}, score={:.2f}{})".format(
            self.x, self.y, self.width, self.height, self.score, text)


def _color(value):
    """Accept (255, 0, 0) or "#ff0000"."""
    if isinstance(value, str):
        digits = value.lstrip("#")
        if len(digits) != 6:
            raise ValueError('A color should look like (255, 0, 0) or "#ff0000"')
        value = [int(digits[i:i + 2], 16) for i in (0, 2, 4)]
    red, green, blue = (int(part) for part in value)
    if not all(0 <= part <= 255 for part in (red, green, blue)):
        raise ValueError("Each part of a color has to be between 0 and 255")
    return red, green, blue


def _region(region):
    if region is None:
        return WHOLE_SCREEN
    if len(region) != 4:
        raise ValueError("The region should be (x, y, width, height)")
    return tuple(int(part) for part in region)


class EasyCommands:
    """Part of the zxtouch class. Errors are raised, and "not found" is None."""

    def tap(self, x, y, duration=0.05, finger_index=1):
        """Tap a spot. Use a longer duration, in seconds, to press and hold."""
        self.touch(TOUCH_DOWN, finger_index, x, y)
        try:
            time.sleep(duration)
        finally:
            self.touch(TOUCH_UP, finger_index, x, y)

    def swipe(self, start_x, start_y, end_x, end_y, duration=0.3, finger_index=1):
        """Drag a finger from one spot to another. A longer duration scrolls more gently."""
        steps = max(2, int(duration * 60))
        x, y = start_x, start_y
        started = time.monotonic()
        self.touch(TOUCH_DOWN, finger_index, x, y)
        try:
            for step in range(1, steps + 1):
                time.sleep(max(0, started + duration * step / steps - time.monotonic()))
                x = start_x + (end_x - start_x) * step / steps
                y = start_y + (end_y - start_y) * step / steps
                self.touch(TOUCH_MOVE, finger_index, x, y)
        finally:
            self.touch(TOUCH_UP, finger_index, x, y)

    def find_image(self, path, region=None, threshold=0.8, other_sizes=False, turned=False, inside=None):
        """Find an image on the screen.

        :param path: image file. On the device, a plain name like "button.png" means next to your script.
        :param region: (x, y, width, height) to look in. None looks at the whole screen.
        :param threshold: how alike it has to be, from 0 to 1
        :param other_sizes: also look for larger and smaller versions. This is slower.
        :param turned: also find it when it is turned. This is slower too. The Match has the angle.
        :param inside: look in this picture instead of on the screen
        :return: a Match, or None
        """
        found = self.find_images(path, region, threshold, other_sizes, turned, inside, limit=1)
        return found[0] if found else None

    def find_images(self, path, region=None, threshold=0.8, other_sizes=False, turned=False, inside=None, limit=20):
        """Find every copy of an image, best match first. Takes the same options as find_image().

        :param limit: stop after this many, up to 100
        :return: a list of Match
        """
        if not 0 < threshold <= 1:
            raise ValueError("The threshold has to be above 0 and no more than 1")
        if turned and other_sizes:
            raise ValueError("Use either other_sizes or turned, not both")
        extra = [] if inside is None else [self._image_path(inside)]
        rows = self._search(
            tasktypes.TASK_TEMPLATE_MATCH, self._image_path(path), 2 if turned else int(bool(other_sizes)),
            threshold, self._limit(limit), *_region(region), *extra)
        return [Match(int(x), int(y), int(width), int(height), float(score), angle=float(angle))
                for x, y, width, height, score, angle in rows]

    def find_color(self, color, also=(), region=None, tolerance=10):
        """Find a color, or a pattern of colors, on the screen.

        :param color: (red, green, blue) or "#ff0000"
        :param also: more colors that have to be around it, as (color, x offset, y offset)
        :param region: (x, y, width, height) to look in. None looks at the whole screen.
        :param tolerance: how far off each of red, green and blue can be
        :return: a Match, or None
        """
        found = self.find_colors(color, also, region, tolerance, limit=1)
        return found[0] if found else None

    def find_colors(self, color, also=(), region=None, tolerance=10, limit=20, spacing=10):
        """Find every spot with a color or pattern, top to bottom. Takes the same options as find_color().

        :param limit: stop after this many, up to 100
        :param spacing: spots closer together than this many pixels count as one
        :return: a list of Match
        """
        points = [_color(color) + (0, 0)]
        points += [_color(extra) + (int(dx), int(dy)) for extra, dx, dy in also]
        rows = self._search(
            tasktypes.TASK_COLOR_SEARCHER, colorsearchtasktypes.SEARCH_RGB_PATTERN, *_region(region),
            int(tolerance), self._limit(limit), int(spacing),
            *(",,".join(map(str, point)) for point in points))
        return [Match(int(x), int(y)) for x, y in rows]

    def find_text(self, text, region=None, exact=False, fast=False, languages=()):
        """Find text on the screen. Capital letters don't matter.

        :param region: (x, y, width, height) to look in. None looks at the whole screen.
        :param exact: the whole line has to be the text, instead of only containing it
        :param fast: read quicker but less accurately
        :param languages: for example ["en-US"]. See get_supported_ocr_languages().
        :return: a Match for the line of text, or None
        """
        wanted = " ".join(str(text).split()).casefold()
        if not wanted:
            raise ValueError("There is no text to look for")
        ok, lines = self.ocr(_region(region), recognition_level=1 if fast else 0, languages=languages)
        if not ok:
            raise RuntimeError(lines)
        for line in lines:
            read = " ".join(line["text"].split()).casefold()
            if read == wanted or (not exact and wanted in read):
                x, y, width, height = (int(float(line[key])) for key in ("x", "y", "width", "height"))
                return Match(x, y, width, height, text=line["text"])
        return None

    def wait_for_image(self, path, timeout=10, interval=0.3, **options):
        """Wait until an image shows up. Returns a Match, or None after `timeout` seconds.

        Takes the same options as find_image().
        """
        return self._wait(lambda: self.find_image(path, **options), timeout, interval)

    def wait_for_color(self, color, timeout=10, interval=0.3, **options):
        """Wait until a color shows up. Takes the same options as find_color()."""
        return self._wait(lambda: self.find_color(color, **options), timeout, interval)

    def wait_for_text(self, text, timeout=10, interval=0.3, **options):
        """Wait until text shows up. Takes the same options as find_text()."""
        return self._wait(lambda: self.find_text(text, **options), timeout, interval)

    def tap_image(self, path, timeout=0, **options):
        """Tap the middle of an image. Returns the Match it tapped, or None if it was not there.

        :param timeout: seconds to wait for it to show up. 0 looks once.
        """
        return self._tap_match(self.wait_for_image(path, timeout, **options))

    def tap_color(self, color, timeout=0, **options):
        """Tap the first spot with a color. Works like tap_image()."""
        return self._tap_match(self.wait_for_color(color, timeout, **options))

    def tap_text(self, text, timeout=0, **options):
        """Tap the middle of a line of text. Works like tap_image()."""
        return self._tap_match(self.wait_for_text(text, timeout, **options))

    def _tap_match(self, match):
        if match:
            self.tap(*match.center)
        return match

    @staticmethod
    def _wait(look, timeout, interval):
        """Look at least once, and once more when the time is up."""
        ends = time.monotonic() + timeout
        while True:
            last_look = time.monotonic() >= ends
            found = look()
            if found or last_look:
                return found
            time.sleep(max(0, min(interval, ends - time.monotonic())))

    @staticmethod
    def _limit(limit):
        if not 1 <= limit <= 100:
            raise ValueError("The limit has to be between 1 and 100")
        return int(limit)

    def _image_path(self, path):
        return self._file_path(path)

    def _file_path(self, path):
        """A plain name means next to the script."""
        path = os.fspath(path)
        if ";;" in path or "\r" in path or "\n" in path:
            raise ValueError("A file path can't contain ;; or line breaks")
        if path.startswith("/"):
            return path
        if not is_local(getattr(self, "_host", "")):
            raise ValueError("From a computer, use the full path of the file on the device")
        script = getattr(sys.modules.get("__main__"), "__file__", None)
        folder = os.path.dirname(os.path.abspath(script)) if script else os.getcwd()
        return os.path.join(folder, path)

    def _search(self, task, *fields):
        self.s.sendall(datahandler.format_socket_data(task, *fields))
        ok, rows = self._recv_response()
        if not ok:
            raise RuntimeError(rows)
        return [row.split(",,") for row in rows if row]
