"""Typing of national characters into Tk fields on Windows.

Tk reads a typed key as a byte in the code page of the keyboard layout, but
until the layout is switched it decodes the byte with the code page of the
input language. With a Czech keyboard listed under English (common for
programmers) "ěčřů" thus becomes "ìèøù". Telling Tk the character set of the
layout itself, before it decodes the key, makes both sides agree.
"""

from __future__ import annotations

import sys
import tkinter as tk
from tkinter import ttk

_TAG = "BisKeyboardCharset"
_WM_INPUTLANGCHANGE = 0x0051
_LOCALE_ANSI_CODE_PAGE = 0x20001004  # LOCALE_RETURN_NUMBER | LOCALE_IDEFAULTANSICODEPAGE
_TCI_SRCCODEPAGE = 2


def _user32():
    import ctypes

    user32 = ctypes.WinDLL("user32")
    user32.GetKeyboardLayout.argtypes = [ctypes.c_uint]
    user32.GetKeyboardLayout.restype = ctypes.c_void_p
    user32.GetKeyboardLayoutNameW.argtypes = [ctypes.c_wchar_p]
    user32.SendMessageW.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_size_t, ctypes.c_void_p]
    user32.SendMessageW.restype = ctypes.c_ssize_t
    return user32


def keyboard_charset(user32=None) -> int | None:
    """The Windows character set of the active layout, None when unknown."""
    import ctypes

    class CharsetInfo(ctypes.Structure):
        _fields_ = [
            ("charset", ctypes.c_uint),
            ("code_page", ctypes.c_uint),
            ("signature", ctypes.c_uint32 * 6),
        ]

    name = ctypes.create_unicode_buffer(9)
    if not (user32 or _user32()).GetKeyboardLayoutNameW(name):
        return None
    try:
        language = int(name.value, 16) & 0xFFFF  # "00010405" is Czech QWERTY
    except ValueError:
        return None
    code_page = ctypes.c_uint()
    if not ctypes.WinDLL("kernel32").GetLocaleInfoW(
        language, _LOCALE_ANSI_CODE_PAGE, ctypes.byref(code_page), 2
    ) or not code_page.value:
        return None  # a language without an ANSI code page
    info = CharsetInfo()
    translate = ctypes.WinDLL("gdi32").TranslateCharsetInfo
    translate.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint]
    if not translate(code_page.value, ctypes.byref(info), _TCI_SRCCODEPAGE):
        return None
    return info.charset


def fix_typing(root: tk.Misc) -> None:
    """Every entry below ``root`` types what the keyboard says."""
    if sys.platform != "win32":
        return
    user32 = _user32()
    charsets: dict[int | None, int | None] = {}

    def announce(window: str) -> None:
        layout = user32.GetKeyboardLayout(0)
        if layout not in charsets:
            charsets[layout] = keyboard_charset(user32)
        charset = charsets[layout]
        if charset is not None:
            handle = int(str(root.tk.call("winfo", "id", window)), 16)
            user32.SendMessageW(handle, _WM_INPUTLANGCHANGE, charset, layout)

    # Before the first key is typed. A layout switched later is announced by
    # Windows itself, correctly. Not on every key: that disturbs dead keys.
    root.tk.call("bind", _TAG, "<FocusIn>", f"{root.register(announce)} %W")
    announce(str(root))

    def tag(widget: tk.Misc) -> None:
        if isinstance(widget, (tk.Entry, ttk.Entry)) and _TAG not in widget.bindtags():
            widget.bindtags((_TAG, *widget.bindtags()))
        for child in widget.winfo_children():
            tag(child)

    tag(root)
