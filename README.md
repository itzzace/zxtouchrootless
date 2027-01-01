# ZXTouch Rootless

Rootless and roothide port of ZXTouch for iOS 15 to 18, maintained by [itzzace](https://github.com/itzzace/zxtouchrootless).

A system-wide touch simulation library for iOS. It simulates touches, plays back recordings, and runs automation scripts without injecting into any app process.

Forked from [IOS13-SimulateTouch](https://github.com/xuan32546/IOS13-SimulateTouch) by xuan32546.

Discord: https://discord.gg/acSXfyz

---

## Compatibility

| Jailbreak | iOS | Status |
|-----------|-----|--------|
| Roothide / Serotonin | 15.8, 16.6.1 | Working |
| Dopamine (rootless) | 16.4.1, 16.6.1 | Working |
| NathanLR (rootless, semi-untethered) | 16.5.1 to 16.6.1 | Working, install `_rootless.deb` |
| Dopamine 3 (rootless) | 17.0 to 17.7 | Working, tested on 17.6 |
| Dopamine 3 (rootless) | 18.x | Working, tested on 18.5 |

iOS 17 is tested on an iPad 7th generation running 17.6 with Dopamine 3 and ElleKit.

iOS 18 is tested on 18.5 with Dopamine 3. iOS 18 does not let SpringBoard start processes, so on 18 scripts are run by zxtouch-runner, a small background daemon the package installs. It runs as `mobile`, so scripts have the same permissions they have on earlier versions.

---

## What this fork changes

Compared to the original ZXTouch:

- Runs on iOS 15 to 18 under rootless (Dopamine, Dopamine 3, NathanLR) and roothide (Serotonin)
- `image_match` rebuilt on `Accelerate.framework`, so OpenCV is gone and the package stays small
- Color picker, color searcher, OCR, and volume-down stop all work again
- Python scripts auto-detect Procursus Python 3.8 to 3.12, prefer versioned interpreters over the `python3` symlink, and report real tracebacks
- Adds a rebuilt panel and script browser, dark mode, a recording editor, a remote dashboard, iOS Shortcuts actions, and button-pattern automation triggers
- The "Script Finished" popup can be turned off in Settings, then Script

---

## Requirements

Python 3 from Procursus is required for `.py` scripts on every jailbreak. Install it from Sileo by searching for `python3`. ZXTouch no longer ships its own runtime: the bundled `python3.7` aborted at dyld load on rootless because its libpython dylib pointed at a `/usr/lib` path that does not exist there.

Dopamine and Dopamine 3 (rootless):

- iOS 15.0 to 18
- [Dopamine](https://ellekit.space/dopamine/), with Dopamine 3 for iOS 17 and 18

NathanLR (rootless, iOS 16.5.1 to 16.6.1):

- Semi-untethered, so reopen the [NathanLR](https://www.nathanlr.com/) app after each reboot to reactivate tweaks
- Install the `_rootless.deb`, because NathanLR uses the rootless bootstrap under `/var/jb` rather than roothide

Roothide and Serotonin:

- iOS 15.0 to 16.6.1
- [Serotonin](https://github.com/roothide/Serotonin) or another roothide-compatible jailbreak

---

## Installation

From GitHub releases:

1. Download the latest `.deb` from [Releases](https://github.com/itzzace/zxtouchrootless/releases). Use `*_rootless.deb` for Dopamine and NathanLR, or `*_roothide.deb` for Roothide and Serotonin.
2. Install it with Filza, or over SSH:

```sh
dpkg -i <file>.deb && killall -9 SpringBoard
```

From GitHub Actions, for the latest build:

1. Open [Actions](https://github.com/itzzace/zxtouchrootless/actions)
2. Open the most recent successful run
3. Download the `ZXTouch-rootless-deb` or `ZXTouch-roothide-deb` artifact

---

## Demo videos (original)

Remote controlling:
[![Watch the video](img/remote_control_demo.jpg)](https://youtu.be/gdSGO6rJIL4)

Instant controlling (PUBG Mobile):
[![Watch the video](img/pubg_mobile_demo.jpg)](https://youtu.be/XvvWHL6B3Tk)

Recording and playback:
[![Watch the video](img/record_playback.jpg)](https://youtu.be/WeYMx4z8N2M)

Demo #4: [OCR](https://youtu.be/xt4BvgsSGkc)

Demo #5: [Touch Indicator](https://youtu.be/AU7zG_-W2tM)

Demo #6: [Color Picker](https://youtu.be/tserB05_B9E)

---

## Usage

After installation the tweak listens on port 6000. Send commands in the defined format from any language. A Python client is included for convenience.

### Panel (volume button)

Double-click volume down to open or close the panel.

- Tap a script to run it once
- Tap ••• next to a script to choose how many times it runs, how long it waits between runs and, for recordings, how fast it plays
- The button at the top records, saves the recording, or stops the script that is running
- Drag the top of the panel to move it
- Pick takes a picture of the screen to read from. Tap a spot to copy its coordinates or color, or drag a box to copy the area or save it as an image. Saving also copies the `image_match()` line that uses it. Images go into the `images` folder next to your scripts
- When you save a recording, ZXTouch asks what to call it
- Settings, then Theme, sets light, dark, or the same as the device for both the app and the panel

### Scripts and examples

Example scripts install with the `.deb` under `/var/mobile/Library/ZXTouch/scripts/examples/`.

The app keeps a script registry at `/var/mobile/Library/ZXTouch/config/tweak/script_registry.plist`, which it uses for script metadata, icons, README previews, and trigger script selection.

### In the app

- The script that is running shows a stop button and, when it repeats, which run it is on
- Tap ••• next to a script to rename, duplicate, share, or delete it, or to change its play settings. Scripts are shared as a zip, which Import File under + opens again
- Open a script's Python file and tap the play button to save and run it. What it prints, and any error, appears under the code

### Recording editor

Tap a `.bdl` bundle whose entry file is a raw recording to open its timeline editor. From there you can:

- Tap a step to edit its coordinates, delay, toast text, app identifier, or raw command
- Reorder steps in edit mode
- Swipe a step to duplicate it, or delete unwanted steps
- Insert a tap, swipe, wait, toast, or app launch
- Save the recording and play the edited result immediately

### Remote dashboard

Enable Settings, then Web Dashboard, and tap the dashboard URL row to copy the private address. Open that address from a phone, tablet, or computer on the same Wi-Fi network.

Scripts searches and filters the library, runs or stops scripts, downloads entries, and controls recording. Assets uploads files such as image-matching templates into a selected script bundle. Logs follows, filters, copies, exports, or clears runtime output. Device shows live service state, display size, orientation, battery, foreground app, and server diagnostics.

The URL contains a private access token. Do not share it outside your local network. Dashboard hosting runs inside SpringBoard, so it remains available when the ZXTouch app is closed.

### Network folder

Turn on Settings, then Network Folder, to open your scripts on a computer on the same Wi-Fi. It is off until you turn it on, and it has its own password. On a Mac, choose Go, then Connect to Server in Finder, and enter the address the app shows. Anyone with the address and password can change your scripts, and files are not encrypted on the way, so only use it on a network you trust.

### Automation triggers

Open Settings, then Automation, in the app to assign actions to button click patterns. Volume Up, Volume Down, and the Home Button can each be set to 1-5 clicks and run Open Panel or Stop, Toggle Panel, Stop Script, Toggle Recording, or a selected `.bdl` script.

---

## Documentation (Python)

### Installation

On an iOS device, the ZXTouch Python module installs with the `.deb`.

On a computer, for remote control, copy the `zxtouch` folder from [`layout/usr/share/zxtouch/python`](layout/usr/share/zxtouch/python) next to your script, or into your Python `site-packages` directory. Use the copy from the same version as the one on your device.

### Create a ZXTouch instance

```python
from zxtouch.client import zxtouch
device = zxtouch("127.0.0.1")
```

### Control it from a computer

Scripts on the device can always connect. Other devices cannot until you turn it on:

1. In the app, open Settings and turn on Remote Control.
2. Tap Password to copy it, change it, or make a new random one.
3. Pass it to the client:

```python
device = zxtouch("192.168.1.5", password="k7mp-x2qd-9fha")
```

The password can be anything you like. Leave it blank for none, in which case anyone on your Wi-Fi can control the device. Changing it, or turning Remote Control off, disconnects everyone who is connected from another device.

The password is not sent over the network, but the commands after it are not encrypted. Someone who records a login can also try to guess a short password, so use a long one on networks you do not trust.

If you wrote your own client, log in before the first command on every connection, including video streams:

```text
client: 33\r\n
server: 0;;challenge;;<nonce>\r\n    (or 0;;ready\r\n if there is no password)
client: 33<proof>\r\n
server: 0\r\n                        (or -1;;<message>\r\n, then it disconnects)
```

`proof` is the lowercase hex HMAC-SHA256 of `zxtouch-auth:<nonce>`, with the password as the key.

---

## Instance methods

### API status

| Method | Status |
|--------|--------|
| `tap` / `swipe` | New, not tested on a device yet |
| `find_image` / `find_color` / `find_text` and their `wait_for_` and `tap_` versions | New, not tested on a device yet |
| `open_app` / `close_app` / `front_app` / `is_app_open` | New, tested in the iOS 17, 18 and 27 simulators only |
| `press_button` / `lock` / `unlock` / `is_locked` | New, tested in the iOS 17, 18 and 27 simulators only. Unlocking with a passcode is untested |
| `schedule` / `schedules` / `unschedule` | New, tested in the iOS 17, 18 and 27 simulators only |
| `ask_form` / `keep_awake` / `play_sound` / `vibrate` / `open_url` / `save_screenshot` / `add_to_photos` / `app_info` / `memory_used` / `respring` | New, tested in the iOS 17, 18 and 27 simulators only. Vibrating is untested |
| `touch` / `touch_with_list` | Working |
| `switch_to_app` | Working |
| `show_alert_box` | Working |
| `prompt_input` | Working |
| `run_shell_command` | Working |
| `show_toast` | Working |
| `pick_color` | Working |
| `search_color` | Working |
| `accurate_usleep` | Working |
| `play_script` / `force_stop_script_play` | Working |
| `get_screen_size` / `get_screen_orientation` / `get_screen_scale` | Working |
| `get_device_info` / `get_battery_info` | Working |
| `start_touch_recording` / `stop_touch_recording` | Working |
| `ocr` / `get_supported_ocr_languages` | Working |
| `image_match` | Working (Accelerate.framework, no OpenCV) |
| `screenshot` | Working (direct in-memory JPEG over TCP) |
| `open_video_stream` | Working (hardware H.264 Annex-B / MJPEG over dedicated TCP) |
| `insert_text` / `show_keyboard` / `hide_keyboard` / `move_cursor` | Working (via appdelegate tweak) |

---

## Easy commands

These cover what most scripts do. They wait, look and tap for you, and they use the same pixels as `touch()`, `screenshot()` and the Pick button in the panel.

```python
from zxtouch.client import zxtouch

device = zxtouch("127.0.0.1")

device.tap(390, 844)                            # tap a spot
device.tap(390, 844, duration=1)                # press and hold for a second
device.swipe(600, 2000, 600, 800)               # drag from one spot to another

device.tap_text("Claim", timeout=10)            # wait up to 10 seconds for it, then tap it
device.tap_image("button.png", timeout=10)      # button.png is next to your script

if device.find_color("#ff3b30", region=(0, 0, 400, 200)):
    print("There is a red badge")

device.disconnect()
```

| Command | What it does |
|---------|--------------|
| `tap(x, y, duration=0.05, finger_index=1)` | Taps a spot |
| `swipe(start_x, start_y, end_x, end_y, duration=0.3, finger_index=1)` | Drags from one spot to another |
| `find_image(path, region=None, threshold=0.8, other_sizes=False, turned=False, inside=None)` | Finds an image |
| `find_images(..., limit=20)` | Finds every copy of an image, best match first |
| `find_color(color, also=(), region=None, tolerance=10)` | Finds a color, or a pattern of colors |
| `find_colors(..., limit=20, spacing=10)` | Finds every spot with the color or pattern |
| `find_text(text, region=None, exact=False, fast=False, languages=())` | Finds a line of text |
| `wait_for_image` / `wait_for_color` / `wait_for_text` | Keep looking until it shows up. Add `timeout=10` and `interval=0.3` |
| `tap_image` / `tap_color` / `tap_text` | Tap the middle of it. Add `timeout=10` to wait for it first |

- Everything that finds something returns a `Match` with `x`, `y`, `width`, `height`, `center`, `score` and `text`, or `None` if it is not there. Real problems, like a missing image file, raise an error
- A `region` is `(x, y, width, height)`. Searching a smaller part of the screen is faster
- Colors can be `(255, 59, 48)` or `"#ff3b30"`. Each part can be off by `tolerance`
- `find_image` also compares colors, so a red button and a blue one with the same icon are not mixed up. `other_sizes=True` finds larger and smaller versions too, but takes longer
- `turned=True` finds an image at any angle, and the match says which in `angle`. `inside="shot.png"` looks in a saved picture instead of on the screen
- `find_text` ignores capital letters. It returns the whole line, so `tap_text` taps the middle of that line

A pattern is one color plus others at fixed distances from it. It is a quick way to recognize a button or icon without an image:

```python
# A red spot with white 20 pixels to the right of it and black 15 pixels below it
spot = device.find_color("#ff3b30", also=[("#ffffff", 20, 0), ("#000000", 0, 15)])
if spot:
    device.tap(*spot.center)
```

---

## Apps, buttons and the lock screen

```python
device.open_app("com.apple.Preferences")        # waits until it is on the screen
device.close_app("com.apple.Preferences")       # closes it completely
device.front_app()                              # "com.apple.springboard" is the home screen
device.is_app_open("com.apple.Preferences")     # also true in the background

device.press_button("home")                     # home, power, volume_up or volume_down
device.press_button("volume_down", duration=1)  # hold it for a second
device.press_button(["power", "volume_up"])      # several at once

device.lock()
device.unlock()                                 # turns on the screen and opens the lock screen
device.unlock("123456")                         # if the device has a passcode
device.is_locked()
```

- If something does not work, these raise an error that says why
- After a wrong passcode, `unlock()` refuses to try again until you unlock the device by hand, so a script can't get it disabled
- A passcode in a script can be read by anyone who can open the script. Take it out before you share it
- The power button stops after 3 quick presses, because 5 can call emergency services

---

## Schedule

Scripts can start by themselves. In the app, tap ••• on a script, then Schedule. From Python:

```python
device.schedule("Daily reward", daily="08:30")
device.schedule("Daily reward", daily=["08:30", "20:00"])
device.schedule("Daily reward", daily="08:30", days=["mon", "fri"])
device.schedule("Games/Farm", every=2 * 60 * 60)          # seconds, 60 or more
device.schedule("Games/Farm", at_start=True)              # when the home screen starts

for item in device.schedules():
    print(item["script"], item["when"], item["next"])
device.unschedule("Daily reward")
```

- Each script has one schedule. Setting it again replaces it
- The device wakes up and opens the lock screen first. If it has a passcode, start your script with `device.unlock("your passcode")`. Recordings are skipped while the device is locked with a passcode
- If another script is running, the scheduled one waits up to 30 minutes for it
- A run that is missed by more than 10 minutes, because the device was off or not jailbroken, is skipped
- Skipped runs are written to the log

---

## Ask for settings

`ask_form()` asks several things in one popup. The starting values decide what each question looks like:

```python
answers = device.ask_form("Farm settings", {
    "Name": "Player 1",         # text
    "Runs": 10,                 # a number
    "Sound": True,              # a switch
    "Server": ["US", "EU"],     # pick one
}, message="Used for the whole run.", button="Start", remember=True)

if answers is None:
    raise SystemExit            # it was cancelled
print(answers["Runs"])
```

`remember=True` starts with the last answers next time. Don't use it for passwords, because the answers are saved on the device.

---

## Other tools

```python
device.keep_awake()                              # the screen stays on until the script ends
device.play_sound("ding.mp3", volume=0.5)        # also stop_sound, pause_sound and resume_sound
device.vibrate()                                 # iPhone only
device.open_url("https://example.com")

device.save_screenshot("shot.png")               # next to your script
device.save_screenshot("button.png", region=(100, 200, 300, 150))
device.add_to_photos("shot.png")

device.app_info("com.apple.Preferences")         # name, version, app_folder and data_folder
device.memory_used("com.apple.Preferences")      # in MB
device.respring()                                # this ends the script too
```

---

## Touch

`touch()` and `touch_with_list()` use pixels from the top-left of the current screen image, in the same orientation and resolution as `screenshot()` and `ocr()`. `get_screen_size()` returns that image's width and height. For example, on an iPhone 8 Plus in portrait, pass coordinates from the 1242×2208 image directly. Remove any manual screen-to-touch scaling or rotation in existing scripts. If the app rotates after a screenshot or OCR call, locate the target again before tapping.

```python
def touch(type, finger_index, x, y):
	"""Perform a touch event
	
	Args:
		type: touch event type. Import from zxtouch.touchtypes
		finger_index: finger index 1-19
		x: x coordinate
		y: y coordinate
	"""
```

```python
def touch_with_list(self, touch_list: list):
    """Perform multiple touch events simultaneously
    
    Args:
    	touch_list: [{"type": ?, "finger_index": ?, "x": ?, "y": ?}, ...]
    """
```

Code example:

```python
from zxtouch.client import zxtouch
from zxtouch.touchtypes import *
import time

device = zxtouch("127.0.0.1")

device.touch(TOUCH_DOWN, 5, 400, 400)
time.sleep(1)
device.touch(TOUCH_MOVE, 5, 400, 600)
time.sleep(1)
device.touch(TOUCH_UP, 5, 400, 600)
time.sleep(1)

# Multitouch
device.touch_with_list([
    {"type": TOUCH_DOWN, "finger_index": 1, "x": 300, "y": 300},
    {"type": TOUCH_DOWN, "finger_index": 2, "x": 500, "y": 500}
])
time.sleep(1)
device.touch_with_list([
    {"type": TOUCH_UP, "finger_index": 1, "x": 300, "y": 300},
    {"type": TOUCH_UP, "finger_index": 2, "x": 500, "y": 500}
])

device.disconnect()
```

---

## Bring application to foreground

```python
def switch_to_app(bundle_identifier):
	"""Bring an application to foreground
	
	Args:
		bundle_identifier: bundle ID of the app (e.g. "com.apple.springboard")
	
	Returns:
		Result tuple (success, error_or_empty)
	"""
```

---

## Show alert box

```python
def show_alert_box(title, content, duration):
    """Show a system-wide alert box

    Args:
        title: alert title
        content: alert message
        duration: seconds before auto-dismiss (0 = manual dismiss only)

    Returns:
        Result tuple (success, error_or_empty)
    """
```

---

## Prompt for user input

```python
def prompt_input(title, message="", placeholder="", default_value="", secure=False):
    """Show a native input dialog and return the entered text

    Args:
        title: dialog title
        message: optional message shown above the text field
        placeholder: optional text field placeholder
        default_value: optional starting value
        secure: True to hide typed text, useful for passwords

    Returns:
        Result tuple. On success, result[1] is the entered string.
        Cancel returns (False, error_or_empty).
    """
```

Code example:

```python
from zxtouch.client import zxtouch

device = zxtouch("127.0.0.1")
success, value = device.prompt_input(
    "Search",
    "What should the script look for?",
    placeholder="Type a keyword"
)

if success:
    device.show_toast(0, "You entered: " + value, 2)
```

---

## Run shell command

```python
def run_shell_command(command, decode=True, timeout=None):
    """Run a shell command on the device and capture its exit code and output

    Args:
        command: shell command string passed directly to `sh -c`
        decode: if True (default), decode stdout/stderr as UTF-8 strings;
                if False, return raw bytes
        timeout: seconds before the command is stopped (default: no limit)

    Returns:
        Result tuple. On execution, result is:
        (True, {"exit_code": int, "stdout": str | bytes, "stderr": str | bytes})
        On spawn failure or timeout, returns (False, error_message).
    """
```

Code example:

```python
from zxtouch.client import zxtouch

device = zxtouch("127.0.0.1")
ok, result = device.run_shell_command("whoami && ls /tmp")
if ok:
    print("exit:", result["exit_code"])
    print("stdout:", result["stdout"])
    print("stderr:", result["stderr"])
```

The wire response for `TASK_RUN_SHELL` (`13<command>\r\n`) is a single CRLF-terminated line:
`0;;<exit_code>;;<base64_stdout>;;<base64_stderr>\r\n` (up to 256 KiB captured per stream),
or `-1;;<error_message>\r\n` if the shell could not be started or timed out.
To set a time limit, send `TASK_RUN_SHELL_TIMEOUT` (`32<milliseconds>;;<command>\r\n`) instead. The reply is the same.

---

## Image matching

```python
def image_match(template_path, acceptable_value=0.8, max_try_times=2, scaleRation=0.8):
    """Find an image on the screen. find_image() is easier to use
	
    Args:
    	template_path: absolute path to template image on device
    	acceptable_value: similarity threshold (0-1)
    	scaleRation: how much smaller and larger each try goes
    	max_try_times: how many steps of size to try. 0 only looks for the exact size
        
    Returns:
        Result tuple. On success, result[1] is a dict: {"x", "y", "width", "height"}
        If no match found, returns (False, error_message)
    """
```

It uses the same search as `find_image()`, so it also compares colors. If a script depends on a low `acceptable_value`, check that the value still fits.

---

## Toast

```python
def show_toast(toast_type, content, duration, position=0, fontSize=0):
	"""Show a toast notification
	
	Args:
        toast_type: TOAST_SUCCESS / TOAST_ERROR / TOAST_WARNING / TOAST_MESSAGE
        content: text to display
        duration: seconds to show
        position: TOAST_TOP (default) or TOAST_BOTTOM
	
	Returns:
        Result tuple (success, error_or_empty)
	"""
```

---

## Color picker

```python
def pick_color(x, y):
    """Get the RGB value of a pixel on screen
	
    Args:
   		x: x coordinate
   		y: y coordinate

    Returns:
        Result tuple. On success, result[1] is {"red", "green", "blue"} (values as strings)
    """
```

---

## Color searcher

```python
def search_color(region, red_min, red_max, green_min, green_max, blue_min, blue_max, pixel_to_skip=0):
    """Search for a color in a screen region

    Args:
        region: (x, y, width, height) tuple
        red_min/red_max: red channel range (0-255)
        green_min/green_max: green channel range (0-255)
        blue_min/blue_max: blue channel range (0-255)
        pixel_to_skip: pixels to skip between checks (0 = check every pixel)

    Returns:
        Result tuple. On success, result[1] is {"x", "y", "red", "green", "blue"}
    """
```

---

## Accurate sleep

```python
def accurate_usleep(microseconds):
    """Sleep for an accurate duration
	
    Args:
    	microseconds: time to sleep in microseconds
        
    Returns:
        Result tuple (success, error_or_empty)
    """
```

---

## Play a script

```python
def play_script(script_absolute_path):
    """Play a ZXTouch script (.bdl folder)
	
    Args:
    	script_absolute_path: absolute path to the .bdl script folder
    	        
    Returns:
        Result tuple (success, error_or_empty)
    """
```

---

## Force stop script playing

```python
def force_stop_script_play():
    """Force stop the currently running script
	
    Returns:
        Result tuple (success, error_or_empty)
    """
```

---

## Hide keyboard

If the keyboard is showing, hide it.

```python
def hide_keyboard():
    """Hide the keyboard

    Returns:
        Result tuple (success, error_or_empty)
    """
```

---

## Show keyboard

If the keyboard is hidden, show it.

```python
def show_keyboard():
    """Show the keyboard

    Returns:
        Result tuple (success, error_or_empty)
    """
```

---

## Text input

Insert text into the current text field. Use `"\b"` to delete a character.

```python
def insert_text(text):
    """Insert text into the focused text field

    Args:
        text: text to insert (\b = backspace/delete)

    Returns:
        Result tuple (success, error_or_empty)
    """
```

---

## Move cursor

```python
def move_cursor(offset):
    """Move the text cursor

    Args:
        offset: relative positions to move.
                Negative = move left, positive = move right.

    Returns:
        Result tuple (success, error_or_empty)
    """
```

---

## Get screen size

```python
def get_screen_size():
    """Get the rendered screen image size in pixels in its current orientation
	
    Returns:
        Result tuple. On success, result[1] is {"width", "height"}
    """
```

---

## Screenshot

`screenshot()` returns the current display as raw JPEG bytes at the device’s rendered size and in the current app orientation. It sends the image directly over the
existing ZXTouch TCP connection. No file is created on the iOS device and SSH
is not required. Pillow is optional and is only needed if your own code wants
to decode the returned JPEG.

```python
from io import BytesIO

from PIL import Image
from zxtouch.client import zxtouch

device = zxtouch("192.168.1.5", password="k7mp-x2qd-9fha")

data = device.screenshot()

image = Image.open(BytesIO(data))
image.load()
image.show()

device.disconnect()
```

The wire response is `0;;image/jpeg;;<CONTENT_LENGTH>\r\n` followed immediately
by exactly `CONTENT_LENGTH` raw JPEG bytes. Server errors remain text responses
in the form `-1;;<message>\r\n`.

---

## Live video stream

`open_video_stream()` opens a dedicated TCP connection to the same ZXTouch port (`6000`) and streams framed hardware-encoded H.264 Annex-B (default) or MJPEG directly from SpringBoard's display surface, leaving the control connection free for `touch()`, `ocr()`, and `screenshot()`.

```python
import sys
from zxtouch.client import zxtouch

device = zxtouch("127.0.0.1")

with device.open_video_stream(codec="h264", fps=30, max_dim=1280, rotate="auto") as stream:
    # Pipe straight to: ffplay -fflags nobuffer -flags low_delay -f h264 -i pipe:0
    stream.write_annexb(sys.stdout.buffer)
```

Parameters:

- `codec`: `"h264"` (default, VideoToolbox hardware encoder, Annex-B with SPS/PPS on every IDR) or `"mjpeg"`
- `fps`: `1`–`60` (default `30` for H.264, `15` for MJPEG)
- `max_dim`: `160`–`4096` max long edge in pixels without upscaling (default `1280` for H.264, `960` for MJPEG)
- `bitrate`: `100000`–`50000000` bps (`h264` only, default `4000000`)
- `quality`: `1`–`100` (`mjpeg` only, default `75`)
- `rotate`: `"auto"` (default — rotates on device into upright display coordinates matching `screenshot()` and `touch()`) or `"raw"` (encodes in raw display-surface orientation without recreating the encoder on rotation and reports `frame.rotation_cw` / `frame.rotation_degrees`)

Wire format (`TASK_VIDEO_STREAM = 31`, must be the first command on a dedicated TCP connection):

- Handshake reply: `0;;video/h264;;1;;32;;<width>;;<height>;;<fps>;;<orientation>;;<rotation_cw>\r\n` (or `-1;;<message>\r\n` on error).
- Each frame: 32-byte big-endian `ZXVF` header (`!4sBBHHHBBBBQII`: magic, version, flags, header size, width, height, orientation, codec, `rotation_cw`, reserved, `pts_us`, `payload_length`, sequence) followed by `payload_length` bytes. Close the socket to stop streaming.

---

## Get screen orientation

```python
def get_screen_orientation():
    """Get current screen orientation
	
    Returns:
        Result tuple. On success, result[1] is an orientation int as string.
        1 = Portrait, 2 = PortraitUpsideDown, 3 = LandscapeLeft, 4 = LandscapeRight
    """
```

---

## Get screen scale

```python
def get_screen_scale():
    """Get screen scale factor (e.g. 2.0 for Retina)
	
    Returns:
        Result tuple. On success, result[1] is a float as string.
    """
```

---

## Get device information

```python
def get_device_info():
    """Get device information
	
    Returns:
        Result tuple. On success, result[1] is:
        {"name", "system_name", "system_version", "model", "identifier_for_vendor"}
    """
```

---

## Get battery information

```python
def get_battery_info():
    """Get battery information
	
    Returns:
        Result tuple. On success, result[1] is:
        {"battery_state", "battery_level", "battery_state_string"}
    """
```

---

## Start touch recording

```python
def start_touch_recording():
    """Start recording touch events
    A green dot appears at the top of the screen while recording.
	
    Returns:
        Result tuple (success, error_or_empty)
    """
```

---

## Stop touch recording

```python
def stop_touch_recording():
    """Stop recording touch events
    You can also double-click volume down to stop.
	
    Returns:
        Result tuple (success, error_or_empty)
    """
```

---

## OCR

The region and returned bounds use screen image pixels, with the origin at the top left of the full image. Use `(0, 0, 0, 0)` to recognize the whole screen. Pass a point from the result directly to `touch()`. To tap the center of a result, convert its coordinate strings to numbers first.

```python
ok, results = device.ocr((0, 0, 0, 0), languages=["en-US"])
if ok:
    key = next((item for item in results if item["text"].strip() == "R0"), None)
    if key:
        x = float(key["x"]) + float(key["width"]) / 2
        y = float(key["y"]) + float(key["height"]) / 2
        device.touch(TOUCH_DOWN, 1, x, y)
        device.touch(TOUCH_UP, 1, x, y)
```

```python
def ocr(self, region, custom_words=[], minimum_height="", recognition_level=0, languages=[], auto_correct=0, debug_image_path=""):
    """Recognize text in a screen region

    Args:
        region: (x, y, width, height) tuple
        custom_words: extra words to supplement recognition
        minimum_height: min text height relative to image height (default 1/32)
        recognition_level: 0 = accurate, 1 = fast
        languages: list of language codes in priority order (default: English)
        auto_correct: 0 = off, 1 = on
        debug_image_path: path to save debug image (leave blank to skip)

    Returns:
        Result tuple. On success, result[1] is a list of recognized text strings.
    """
```

```python
def get_supported_ocr_languages(self, recognition_level):
    """Get list of languages supported by OCR

    Args:
        recognition_level: 0 = accurate, 1 = fast

    Returns:
        Result tuple. On success, result[1] is a list of language codes.
    """
```

---

## Building from source

Every push to `main` triggers a GitHub Actions build. Xcode compiles the app on a macOS runner, Theos builds the tweak, and both `.deb` files are uploaded as artifacts, so you do not need a Mac.

See [`.github/workflows/build.yml`](.github/workflows/build.yml).

---

## Credits

| | |
|--|--|
| iOS 15 to 18 rootless and roothide port | [itzzace](https://github.com/itzzace) |
| Original ZXTouch | [xuan32546](https://github.com/xuan32546) |
