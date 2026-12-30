"""Starts the SDK, both from an unpacked release and from its lasting folder.

Python has no window here, so a failure would otherwise not be seen.
"""
import ctypes
import json
import os
import sys
import traceback


def find_root():
    here = os.path.dirname(os.path.abspath(__file__))
    try:
        with open(os.path.join(here, "current.json"), encoding="utf-8") as file:
            return os.path.join(here, "versions", json.load(file)["version"])
    except FileNotFoundError:
        return os.path.dirname(here)


try:
    root = find_root()
    os.environ["BIS_SDK_ROOT"] = root
    sys.path.insert(0, os.path.join(root, "src"))
    from bis_telemetry.launcher import run_launcher

    code = run_launcher(sys.argv[1:])
except Exception:
    problem = traceback.format_exc()
    if "--background" not in sys.argv:
        ctypes.windll.user32.MessageBoxW(None, problem[-1500:], "Back in Service SDK", 0x10)
    code = 1
sys.exit(code)
