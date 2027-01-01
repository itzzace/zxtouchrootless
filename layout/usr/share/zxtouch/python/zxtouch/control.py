"""Commands for apps, buttons, the lock screen, and scripts that start by themselves."""
import base64
import json
import time
from datetime import datetime

from zxtouch import datahandler, tasktypes

HOME_SCREEN = "com.apple.springboard"
SCRIPTS_FOLDER = "/var/mobile/Library/ZXTouch/scripts/"
BUTTONS = ("home", "power", "volume_up", "volume_down")
DAYS = ("sun", "mon", "tue", "wed", "thu", "fri", "sat")


def _script_path(script):
    """Accept a full path, or a name from the script list like "Games/Daily reward"."""
    script = str(script).rstrip("/")
    if not script or ";;" in script or "\r" in script or "\n" in script:
        raise ValueError("That is not a script name")
    if not script.endswith(".bdl"):
        script += ".bdl"
    return script if script.startswith("/") else SCRIPTS_FOLDER + script


def _minutes(clock):
    """Turn "08:30" into minutes after midnight."""
    try:
        hours, minutes = (int(part) for part in str(clock).split(":"))
    except ValueError:
        hours, minutes = -1, -1
    if not (0 <= hours < 24 and 0 <= minutes < 60):
        raise ValueError('The time should look like "08:30" or "20:15"')
    return hours * 60 + minutes


class DeviceCommands:
    """Part of the zxtouch class. Problems are raised as errors."""

    def front_app(self):
        """The identifier of the app on the screen. The home screen is "com.apple.springboard"."""
        return self._control(3)[0]

    def is_app_open(self, bundle_identifier):
        """Whether an app is running, on the screen or in the background."""
        return self._control(2, self._app(bundle_identifier))[0] == "1"

    def open_app(self, bundle_identifier, timeout=10):
        """Open an app and wait until it is on the screen. Returns False if it never got there."""
        ok, error = self.switch_to_app(self._app(bundle_identifier))
        if not ok:
            raise RuntimeError(error)
        ends = time.monotonic() + timeout
        while self.front_app() != bundle_identifier:
            if time.monotonic() >= ends:
                return False
            time.sleep(0.2)
        return True

    def close_app(self, bundle_identifier):
        """Close an app completely. Returns False if it was not open."""
        return self._control(1, self._app(bundle_identifier))[0] == "1"

    def press_button(self, button, duration=0.05):
        """Press "home", "power", "volume_up" or "volume_down".

        :param button: one of those, or a list to press together
        :param duration: seconds to hold it
        """
        buttons = [button] if isinstance(button, str) else list(button)
        if not buttons or any(name not in BUTTONS for name in buttons):
            raise ValueError("The button has to be one of: " + ", ".join(BUTTONS))
        self._control(4, ",".join(buttons), int(duration * 1000))

    def is_locked(self):
        """Whether the device is on the lock screen."""
        return self._control(3)[1] == "1"

    def lock(self):
        """Lock the device and turn off the screen."""
        self._control(5)

    def unlock(self, passcode=""):
        """Turn on the screen and open the lock screen.

        After a wrong passcode it refuses to try again until the device is unlocked by hand,
        so a script can't get the device disabled.

        :param passcode: only needed if the device has one. Anyone who can read the script can read it.
        """
        passcode = str(passcode)
        if "\r" in passcode or "\n" in passcode:
            raise ValueError("The passcode can't contain line breaks")
        self._control(6, passcode)

    def schedule(self, script, daily=None, days=None, every=None, once=None, at_start=False):
        """Start a script by itself. Each script has one schedule, and this replaces it.

        :param script: a name from the script list, like "Games/Daily reward", or a full path
        :param daily: a time like "08:30", or a list of times
        :param days: with daily, only on these days, like ["mon", "fri"]
        :param every: seconds between runs, 60 or more
        :param once: a datetime, in the device's own time if it has no time zone
        :param at_start: also run it when the home screen starts
        """
        if sum(option is not None for option in (daily, every, once)) > 1:
            raise ValueError("Use only one of daily, every and once")
        if days is not None and daily is None:
            raise ValueError("days only works together with daily")
        request = {"script": _script_path(script), "at_start": bool(at_start)}
        if daily is not None:
            times = [daily] if isinstance(daily, str) else list(daily)
            if not times:
                raise ValueError("Give at least one time")
            request.update(kind="daily", minutes=[_minutes(time_of_day) for time_of_day in times])
            if days is not None:
                names = [str(day).lower()[:3] for day in days]
                if not names or any(name not in DAYS for name in names):
                    raise ValueError("Days should be names like mon, tue or wed")
                request["days"] = [DAYS.index(name) + 1 for name in names]
        elif every is not None:
            request.update(kind="every", seconds=int(every))
        elif once is not None:
            request.update(kind="once", date=once.timestamp())
        elif not at_start:
            raise ValueError("Say when to run it, with daily, every, once or at_start")
        self._schedule(1, base64.b64encode(json.dumps(request).encode()).decode())

    def schedules(self):
        """List what is scheduled, as dicts with script, when, at_start and next (a datetime or None)."""
        found = json.loads(base64.b64decode(self._schedule(3)[0]))
        for item in found:
            item["next"] = datetime.fromtimestamp(item["next"]) if item["next"] else None
        return found

    def unschedule(self, script):
        """Stop starting a script by itself."""
        self._schedule(2, _script_path(script))

    @staticmethod
    def _app(bundle_identifier):
        bundle_identifier = str(bundle_identifier)
        if not bundle_identifier or ";;" in bundle_identifier or "\r" in bundle_identifier or "\n" in bundle_identifier:
            raise ValueError("That is not an app identifier")
        return bundle_identifier

    def _control(self, *fields):
        return self._ask(tasktypes.TASK_DEVICE_CONTROL, fields)

    def _schedule(self, *fields):
        return self._ask(tasktypes.TASK_SCHEDULE, fields)

    def _ask(self, task, fields):
        self.s.sendall(datahandler.format_socket_data(task, *fields))
        ok, answer = self._recv_response()
        if not ok:
            raise RuntimeError(answer)
        return answer
