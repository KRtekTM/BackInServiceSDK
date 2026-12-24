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


def load_fnames():
    meta = read(0x7FF72F5B6948, 8)
    current_block, cursor = struct.unpack("<II", meta)
    raw = read(0x7FF72F5B6950, 8 * (current_block + 1))
    blocks = [struct.unpack_from("<Q", raw, i * 8)[0] for i in range(current_block + 1)]
    names = {}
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
            names[(bi << 16) | (i >> 1)] = name
            i += 2 + nbytes
            if i % 2:
                i += 1
    return names


FNAMES = load_fnames()


def fname(obj, off):
    idx, num = struct.unpack("<II", read(obj + off, 8))
    base = FNAMES.get(idx, f"#{idx}")
    return f"{base}_{num-1}" if num else base


def decode_ftext(addr):
    p = struct.unpack_from("<Q", read(addr, 8))[0]
    if not p:
        return None
    for hoff in range(0, 0x40, 8):
        chunk = read(p + hoff, 16)
        if len(chunk) != 16:
            continue
        sp, num, mx = struct.unpack("<Qii", chunk)
        if sp and 0 < num <= 128 and mx >= num:
            try:
                text = read(sp, num * 2).decode("utf-16le").rstrip("\x00")
            except Exception:
                continue
            if text and any(ch.isalnum() for ch in text):
                return text
    return None


for obj, label in (
    (0x21FB5610060, "possessed cab"),
    (0x21F993E66A0, "other 8171 cab"),
):
    print("====", label, hex(obj))
    print(" Speed", struct.unpack("<d", read(obj + 0xAE8, 8))[0])
    print(" Speedometer", struct.unpack("<d", read(obj + 0xE40, 8))[0])
    print(" current_speed", struct.unpack("<d", read(obj + 0xDC0, 8))[0])
    print(" speedLIMIT", struct.unpack("<d", read(obj + 0x1270, 8))[0])
    print(" brake_pressure", struct.unpack("<d", read(obj + 0x11F0, 8))[0])
    print(" isPossess", read(obj + 0xC8C, 1)[0])
    print(" CabinON", read(obj + 0x11D9, 1)[0])
    print(" parking", read(obj + 0x179C, 1)[0])
    print(" Destinace", decode_ftext(obj + 0xEB8))
    print(" evidencni", fname(obj, 0xE2C))
    print(" konecna1/2", fname(obj, 0x1304), fname(obj, 0x130C))
    print(" smer1", read(obj + 0x1300, 1)[0])
    print(" pocet_vagonu", struct.unpack("<i", read(obj + 0x13C0, 4))[0])
    print(" StaniceID", fname(obj, 0x12F8), "Last", fname(obj, 0x1340))
    ctrl = struct.unpack("<Q", read(obj + 0x2D8, 8))[0]
    print(" Controller", hex(ctrl))

print("Poradove texts", decode_ftext(0x21FDB04DF60 + 0x4E8))
k32.CloseHandle(h)
