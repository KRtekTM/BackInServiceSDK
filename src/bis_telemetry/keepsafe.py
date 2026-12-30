"""Room passwords on the disk: only this Windows user can read them back."""

from __future__ import annotations

import base64
import ctypes
import os


class _Blob(ctypes.Structure):
    _fields_ = [("size", ctypes.c_uint32), ("data", ctypes.POINTER(ctypes.c_char))]


def _crypt(function: str, data: bytes) -> bytes | None:
    if os.name != "nt":
        return None
    crypt32, kernel32 = ctypes.WinDLL("crypt32"), ctypes.WinDLL("kernel32")
    buffer = ctypes.create_string_buffer(data, len(data))
    source, target = _Blob(len(data), ctypes.cast(buffer, ctypes.POINTER(ctypes.c_char))), _Blob()
    call = getattr(crypt32, function)
    call.argtypes = [ctypes.POINTER(_Blob), ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p,
                     ctypes.c_uint32, ctypes.POINTER(_Blob)]
    kernel32.LocalFree.argtypes = [ctypes.c_void_p]
    # 1: never open a window to ask the user for something.
    if not call(ctypes.byref(source), None, None, None, None, 1, ctypes.byref(target)):
        return None
    try:
        return ctypes.string_at(target.data, target.size)
    finally:
        kernel32.LocalFree(ctypes.cast(target.data, ctypes.c_void_p))


def protect(text: str) -> str:
    """The text for a settings file, empty where it could only be kept readable."""
    sealed = _crypt("CryptProtectData", text.encode("utf-8")) if text else None
    return base64.b64encode(sealed).decode("ascii") if sealed else ""


def reveal(sealed: str) -> str:
    try:
        plain = _crypt("CryptUnprotectData", base64.b64decode(sealed, validate=True)) if sealed else None
        return plain.decode("utf-8") if plain else ""
    except (ValueError, UnicodeError):
        return ""
