"""Sounds, links, pictures, forms and other small things scripts can ask for."""
import base64
import json
import os
import sys

from zxtouch import tasktypes


class ToolCommands:
    """Part of the zxtouch class. Problems are raised as errors."""

    def keep_awake(self, on=True):
        """Keep the screen from turning off. Ends by itself when the script does."""
        self._tool(1, int(bool(on)))

    def vibrate(self):
        """Vibrate once. Does nothing on an iPad."""
        self._tool(2)

    def play_sound(self, path, volume=1.0, times=1):
        """Play a sound file without waiting for it to end.

        :param path: a plain name like "ding.mp3" means next to your script
        :param volume: from 0 to 1, on top of the volume of the device
        :param times: how often to play it. Use a big number to keep going until the script ends.
        """
        self._tool(3, "play", float(volume), int(times), self._file_path(path))

    def stop_sound(self):
        """Stop the sound that is playing."""
        self._tool(3, "stop")

    def pause_sound(self):
        """Pause the sound that is playing."""
        self._tool(3, "pause")

    def resume_sound(self):
        """Go on with a paused sound."""
        self._tool(3, "resume")

    def open_url(self, url):
        """Open a link, like "https://example.com", in the app it belongs to."""
        url = str(url)
        if "\r" in url or "\n" in url:
            raise ValueError("A link can't contain line breaks")
        self._tool(4, url)

    def save_screenshot(self, path, region=None):
        """Save the screen, or part of it, as a PNG on the device. Returns the full path.

        Pictures saved like this work well with find_image().

        :param path: a plain name like "shot.png" means next to your script
        :param region: (x, y, width, height). None saves the whole screen.
        """
        x, y, width, height = (0, 0, 0, 0) if region is None else (int(part) for part in region)
        path = self._file_path(path)
        self._tool(5, x, y, width, height, path)
        return path

    def add_to_photos(self, path):
        """Add a picture to Photos."""
        self._tool(6, self._file_path(path))

    def app_info(self, bundle_identifier):
        """Details of an app, as a dict with name, version, app_folder and data_folder."""
        return json.loads(base64.b64decode(self._tool(7, self._app(bundle_identifier))[0]))

    def respring(self):
        """Restart the home screen. This also ends the script."""
        self._tool(8)

    def memory_used(self, bundle_identifier=None):
        """Memory in MB. For an app that is one number, and 0 if it is not running.

        Without an app, returns (used, total) for the whole device.
        """
        if bundle_identifier is None:
            used, total = self._tool(9)
            return float(used), float(total)
        return float(self._tool(9, self._app(bundle_identifier))[0])

    def ask_form(self, title, fields, message="", button="OK", remember=False):
        """Ask several things in one popup.

            answers = device.ask_form("Farm", {
                "Name": "Gavin",              # text
                "Runs": 10,                   # number
                "Sound": True,                # switch
                "Server": ["US", "EU"],       # pick one
            })

        :param fields: a dict of questions and their starting values. The kind of value decides the kind of question.
        :param button: the text on the button that finishes it
        :param remember: start with the last answers next time
        :return: a dict with the answers, or None if it was cancelled
        """
        questions = []
        for name, value in fields.items():
            question = {"name": str(name)}
            if isinstance(value, bool):
                question.update(type="switch", value=value)
            elif isinstance(value, (int, float)):
                question.update(type="number", value=value, whole=isinstance(value, int))
            elif isinstance(value, str):
                question.update(type="text", value=value)
            elif isinstance(value, (list, tuple)) and value and all(isinstance(option, str) for option in value):
                question.update(type="choice", options=list(value), value=value[0])
            else:
                raise ValueError("{!r} should be text, a number, True, False, or a list of texts".format(name))
            questions.append(question)
        if not questions:
            raise ValueError("The form has no questions")
        form = {"title": str(title), "message": str(message), "button": str(button), "fields": questions}
        if remember:
            script = getattr(sys.modules.get("__main__"), "__file__", None) or ""
            form["remember"] = "{}|{}".format(os.path.abspath(script), title)
        answer = self._tool(10, base64.b64encode(json.dumps(form).encode()).decode())[0]
        if not answer:
            return None
        given = json.loads(base64.b64decode(answer))
        return {name: self._same_kind(given[str(name)], value) for name, value in fields.items()}

    @staticmethod
    def _same_kind(answer, value):
        """JSON does not keep True apart from 1, or 2.0 apart from 2."""
        if isinstance(value, (bool, int, float)):
            return type(value)(answer)
        return answer

    def _tool(self, *fields):
        return self._ask(tasktypes.TASK_SCRIPT_TOOL, fields)
