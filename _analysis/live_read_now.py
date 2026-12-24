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


def fname_at(obj, off):
    b = read(obj + off, 8)
    if len(b) != 8:
        return None
    idx, num = struct.unpack("<II", b)
    base = FNAMES.get(idx, f"#{idx}")
    return f"{base}_{num-1}" if num else base


def f64(obj, off):
    b = read(obj + off, 8)
    return struct.unpack("<d", b)[0] if len(b) == 8 else None


def i32(obj, off):
    b = read(obj + off, 4)
    return struct.unpack("<i", b)[0] if len(b) == 4 else None


def u8(obj, off):
    b = read(obj + off, 1)
    return b[0] if b else None


def timespan(obj, off):
    b = read(obj + off, 8)
    if len(b) != 8:
        return None
    ticks = struct.unpack("<q", b)[0]
    total = ticks // 10_000_000
    return f"{(total // 3600) % 24:02d}:{(total // 60) % 60:02d}:{total % 60:02d}"


# Live offsets from current UClass FProperty.Offset_Internal
TRAINS = [
    (0x21F000D8030, "BP_Train_Master_TM_NewOVRDRW_V2_C_7"),
    (0x21F008B66A0, "BP_Train_Master_TM_NewOVRDRW_V2_C_2"),
    (0x21F00B34D10, "BP_Train_Master_TM_NewOVRDRW_V2_C_1"),
    (0x21F016A0060, "BP_Train_Master_TM_NewOVRDRW_V2_C_3"),
    (0x21F016A19F0, "BP_Train_Master_TM_NewOVRDRW_V2_C_5"),
    (0x21F016ACCE0, "BP_Train_Master_TM_NewOVRDRW_V2_C_6"),
]

print("=== TRAINS live offsets ===")
for obj, name in TRAINS:
    print(name, hex(obj))
    print("  Speed", f64(obj, 0xA90))
    print("  Speedometer", f64(obj, 0xDE8))
    print("  current_speed", f64(obj, 0xD68))
    print("  speedLIMIT", f64(obj, 0x1218))
    print("  Max Speed", f64(obj, 0xB90))
    print("  isPossess?", u8(obj, 0xC34))
    print("  is Door Open?", u8(obj, 0xC53))
    print("  is Brake?", u8(obj, 0xB39))
    print("  evidencni_cislo", fname_at(obj, 0xD34))
    print("  Destinace ptrs", read(obj + 0xE60, 16).hex())
    print("  StaniceID", fname_at(obj, 0x12A0))
    print("  LastStanice", fname_at(obj, 0x12E8))
    print("  smer1", u8(obj, 0x12A8))
    print("  pocet_vagonu", i32(obj, 0x1368))

clock = 0x21F069A9A00
print("=== CLOCK ===")
print("  Current Time", timespan(clock, 0x2D0))
print("  isMetroOpen?", u8(clock, 0x2DB))

# Find Konecna offsets
cls = 0x21F25FA4DE0
child = struct.unpack_from("<Q", read(cls, 0x58), 0x50)[0]
cur = child
seen = set()
print("=== extra names ===")
while cur and cur not in seen:
    seen.add(cur)
    b = read(cur, 0x50)
    name = FNAMES.get(struct.unpack_from("<I", b, 0x20)[0], "?")
    if name in {"Konecna1", "Konecna2", "isReverse?", "parking brake on?", "Service Ride"}:
        off = struct.unpack_from("<i", read(cur, 0x48), 0x44)[0]
        print(name, hex(off), off)
    cur = struct.unpack_from("<Q", b, 0x18)[0]

k32.CloseHandle(h)
