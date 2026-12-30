"""One launcher at a time: starting it again shows the window that is already there.

The game starts the SDK without a window, so the player would otherwise open a
second one next to it.
"""

from __future__ import annotations

import ctypes
import hashlib
import sys

from .paths import feed_dir

_MODIFY = 0x0002


def _name() -> str:
    # Two players on one computer, as in tests, have different folders.
    return "Local\\BackInServiceSDK.launcher." + hashlib.sha256(str(feed_dir()).casefold().encode()).hexdigest()[:16]


def _kernel():
    kernel = ctypes.WinDLL("kernel32")
    for function in (kernel.CreateEventW, kernel.OpenEventW):
        function.restype = ctypes.c_void_p
    kernel.CreateEventW.argtypes = (ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_wchar_p)
    kernel.OpenEventW.argtypes = (ctypes.c_uint32, ctypes.c_int, ctypes.c_wchar_p)
    for function in (kernel.SetEvent, kernel.CloseHandle):
        function.argtypes = (ctypes.c_void_p,)
    kernel.WaitForSingleObject.argtypes = (ctypes.c_void_p, ctypes.c_uint32)
    return kernel


def call_running(*, show: bool) -> bool:
    """Whether a launcher already runs. ``show`` asks it for its window."""
    if sys.platform != "win32":
        return False
    kernel = _kernel()
    event = kernel.OpenEventW(_MODIFY, 0, _name())
    if not event:
        return False
    if show:
        kernel.SetEvent(event)
    kernel.CloseHandle(event)
    return True


class Calls:
    """Held by the running launcher for as long as it lives."""

    def __init__(self) -> None:
        self._kernel = _kernel() if sys.platform == "win32" else None
        self._event = self._kernel.CreateEventW(None, 0, 0, _name()) if self._kernel else None

    def called(self) -> bool:
        return bool(self._event) and self._kernel.WaitForSingleObject(self._event, 0) == 0

    def close(self) -> None:
        if self._event:
            self._kernel.CloseHandle(self._event)
            self._event = None
