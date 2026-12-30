"""Whether the graphics card of this computer is a weak one, for the light variant of Brno.

Asked of Windows (DXGI), where the game takes its list of cards from as well. The game runs on
the strongest one; one built into the processor counts only when there is no other.
"""

from __future__ import annotations

import ctypes
import re
import sys
from functools import lru_cache

# With less memory of its own the card has no room for the full square: it took 9 GB of a card
# with 11, and what does not fit is fetched from the slow memory of the computer.
LEAST_GB = 6
SOFTWARE = 2
# A part of the processor often reports a piece of the common memory as its own.
BUILT_IN = re.compile(r"\b(U?HD|Iris(\(R\))?( Xe| Plus)?|Vega \d+|Radeon(\(TM\))?( R\d| \d{3}M| Vega \d+)?|Arc(\(TM\))?( \d{3}[VT])?) Graphics\b", re.IGNORECASE)


class _Desc(ctypes.Structure):
    _fields_ = [("name", ctypes.c_wchar * 128), ("vendor", ctypes.c_uint32), ("device", ctypes.c_uint32), ("subsystem", ctypes.c_uint32),
                ("revision", ctypes.c_uint32), ("memory", ctypes.c_size_t), ("system", ctypes.c_size_t), ("shared", ctypes.c_size_t),
                ("luid_low", ctypes.c_uint32), ("luid_high", ctypes.c_int32), ("flags", ctypes.c_uint32)]


def _method(item: ctypes.c_void_p, index: int, *kinds):
    table = ctypes.cast(item, ctypes.POINTER(ctypes.POINTER(ctypes.c_void_p))).contents
    return ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, *kinds)(table[index])


@lru_cache(maxsize=1)
def cards() -> tuple[tuple[str, int], ...]:
    """Name and own memory in bytes of every card, none when Windows does not say."""
    if sys.platform != "win32":
        return ()
    found: list[tuple[str, int]] = []
    try:
        # IID_IDXGIFactory1
        wanted = (ctypes.c_ubyte * 16)(0x78, 0xAE, 0x0A, 0x77, 0x6F, 0xF2, 0xBA, 0x4D, 0xA8, 0x29, 0x25, 0x3C, 0x83, 0xD1, 0xB3, 0x87)
        factory = ctypes.c_void_p()
        if ctypes.WinDLL("dxgi").CreateDXGIFactory1(ctypes.byref(wanted), ctypes.byref(factory)) != 0:
            return ()
        try:
            for index in range(16):
                adapter = ctypes.c_void_p()
                if _method(factory, 12, ctypes.c_uint, ctypes.c_void_p)(factory, index, ctypes.byref(adapter)) != 0:
                    break
                try:
                    desc = _Desc()
                    if _method(adapter, 10, ctypes.c_void_p)(adapter, ctypes.byref(desc)) == 0 and not desc.flags & SOFTWARE:
                        found.append((desc.name, desc.memory))
                finally:
                    _method(adapter, 2)(adapter)
        finally:
            _method(factory, 2)(factory)
    except (OSError, AttributeError, ValueError):
        return ()
    return tuple(found)


def weak(found: tuple[tuple[str, int], ...] | None = None) -> bool | None:
    """True for a card built in or with little memory, None when nothing is known."""
    found = cards() if found is None else found
    if not found:
        return None
    return max((memory for name, memory in found if not BUILT_IN.search(name)), default=0) < (LEAST_GB - 0.5) * 1024 ** 3
