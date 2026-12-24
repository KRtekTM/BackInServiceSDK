import ctypes
import ctypes.wintypes as w
import struct

pid = 45140
k32 = ctypes.WinDLL("kernel32", use_last_error=True)
k32.ReadProcessMemory.argtypes = [
    w.HANDLE,
    ctypes.c_ulonglong,
    ctypes.c_void_p,
    ctypes.c_size_t,
    ctypes.POINTER(ctypes.c_size_t),
]
k32.ReadProcessMemory.restype = w.BOOL
h = k32.OpenProcess(0x0010 | 0x0400, False, pid)


def read(addr, n):
    buf = (ctypes.c_char * n)()
    got = ctypes.c_size_t(0)
    ok = k32.ReadProcessMemory(h, addr, buf, n, ctypes.byref(got))
    return bytes(buf[: got.value]) if ok else b""


meta = read(0x7FF72F5B6948, 8)
current_block, cursor = struct.unpack("<II", meta)
raw = read(0x7FF72F5B6950, 8 * (current_block + 1))
blocks = [struct.unpack_from("<Q", raw, i * 8)[0] for i in range(current_block + 1)]
print("CurrentBlock", current_block, "Cursor", cursor)
hits = []
for bi, bp in enumerate(blocks):
    if not bp:
        continue
    size = cursor if bi == current_block else 0x20000
    data = read(bp, size)
    i = 0
    while i + 2 < len(data):
        header = struct.unpack_from("<H", data, i)[0]
        wide = header & 1
        length = header >> 6
        if length == 0 or length > 1024:
            i += 2
            continue
        nbytes = length * (2 if wide else 1)
        raw_name = data[i + 2 : i + 2 + nbytes]
        if len(raw_name) < nbytes:
            break
        try:
            name = raw_name.decode("utf-16le" if wide else "utf-8")
        except Exception:
            i += 2
            continue
        low = name.lower()
        if (
            name.endswith("_C")
            and (
                "train" in low
                or "timetable" in low
                or "hud" in low
                or "controller" in low
                or "metro" in low
                or "stanic" in low
            )
        ) or name in {"Pawn", "Character", "PlayerController"}:
            hits.append(((bi << 16) | (i >> 1), name))
        i += 2 + nbytes
        if i % 2:
            i += 1

for idx, name in hits:
    print(hex(idx), name)
print("count", len(hits))
k32.CloseHandle(h)
