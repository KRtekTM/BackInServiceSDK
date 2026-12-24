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


def fname_raw(obj, off):
    b = read(obj + off, 8)
    if len(b) != 8:
        return None
    idx, num = struct.unpack("<II", b)
    return idx, num, FNAMES.get(idx)


def fstring(obj, off):
    b = read(obj + off, 16)
    if len(b) != 16:
        return None
    ptr, num, mx = struct.unpack("<Qii", b)
    if ptr == 0 or num <= 0 or num > 256:
        return {"ptr": hex(ptr), "num": num, "max": mx, "text": None}
    raw = read(ptr, num * 2)
    try:
        text = raw.decode("utf-16le").rstrip("\x00")
    except Exception:
        text = raw.hex()
    return {"ptr": hex(ptr), "num": num, "max": mx, "text": text}


def uobj_name(obj):
    b = read(obj, 0x28)
    if len(b) < 0x28:
        return None
    flags = struct.unpack_from("<I", b, 0x08)[0]
    cls = struct.unpack_from("<Q", b, 0x10)[0]
    idx, num = struct.unpack_from("<II", b, 0x18)
    name = FNAMES.get(idx, f"#{idx}")
    if num:
        name = f"{name}_{num-1}"
    return {"flags": hex(flags), "class": hex(cls), "name": name}


TRAINS = [
    0x21F000D8030,
    0x21F008B66A0,
    0x21F00B34D10,
    0x21F016A0060,
    0x21F016A19F0,
    0x21F016ACCE0,
]

print("=== train identity + strings ===")
for obj in TRAINS:
    print(hex(obj), uobj_name(obj))
    print("  evidencni", fname_raw(obj, 0xD34), "bytes", read(obj + 0xD34, 8).hex())
    print("  Destinace", fstring(obj, 0xE60))
    print("  StaniceID", fname_raw(obj, 0x12A0), "bytes", read(obj + 0x12A0, 8).hex())
    print("  LastStanice", fname_raw(obj, 0x12E8), "bytes", read(obj + 0x12E8, 8).hex())
    print("  isPossess byte", read(obj + 0xC34, 1).hex(), "isReverse", read(obj + 0xB49, 1).hex())
    print("  parking brake", read(obj + 0x173C, 1).hex(), "Service Ride", read(obj + 0x16C5, 1).hex())

# Walk train class for more telemetry-like names
print("=== all train property names ===")
cls = 0x21F25FA4DE0
seen_cls = set()
while cls and cls not in seen_cls:
    seen_cls.add(cls)
    blob = read(cls, 0x80)
    name_idx = struct.unpack_from("<I", blob, 0x18)[0]
    super_cls = struct.unpack_from("<Q", blob, 0x40)[0]
    child = struct.unpack_from("<Q", blob, 0x50)[0]
    print("CLASS", FNAMES.get(name_idx), hex(cls))
    cur = child
    seen = set()
    while cur and cur not in seen:
        seen.add(cur)
        b = read(cur, 0x50)
        if len(b) < 0x48:
            break
        pname = FNAMES.get(struct.unpack_from("<I", b, 0x20)[0], "?")
        off = struct.unpack_from("<i", read(cur, 0x48), 0x44)[0]
        esize = struct.unpack_from("<i", read(cur, 0x40), 0x34)[0]
        low = pname.lower()
        if any(
            k in low
            for k in (
                "speed",
                "stanic",
                "door",
                "brake",
                "possess",
                "vagon",
                "destin",
                "evid",
                "smer",
                "konec",
                "time",
                "jizd",
                "timetable",
                "cislo",
                "linka",
                "smer",
            )
        ):
            print(f"  {pname} off=0x{off:x} size={esize}")
        cur = struct.unpack_from("<Q", b, 0x18)[0]
    cls = super_cls if super_cls > 0x10000 else 0

# Find PlayerController / possessed pawn by scanning for class names in FName pool
print("=== fname hits ===")
for idx, name in FNAMES.items():
    if name in {
        "PlayerController",
        "BP_PlayerController_C",
        "Pawn",
        "AcknowledgedPawn",
        "PossessedBy",
        "BP_Train_8172_C",
        "timetable_C",
        "Konecna1",
        "Konecna2",
    }:
        print(hex(idx), name)

k32.CloseHandle(h)
