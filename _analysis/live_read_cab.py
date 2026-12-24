import ctypes
import ctypes.wintypes as w
import struct
import time

pid = 45140
k32 = ctypes.WinDLL("kernel32", use_last_error=True)
MEM_COMMIT = 0x1000
PAGE_GUARD = 0x100


class MBI(ctypes.Structure):
    _fields_ = [
        ("BaseAddress", ctypes.c_ulonglong),
        ("AllocationBase", ctypes.c_ulonglong),
        ("AllocationProtect", w.DWORD),
        ("PartitionId", w.WORD),
        ("RegionSize", ctypes.c_ulonglong),
        ("State", w.DWORD),
        ("Protect", w.DWORD),
        ("Type", w.DWORD),
    ]


k32.VirtualQueryEx.argtypes = [
    w.HANDLE,
    ctypes.c_ulonglong,
    ctypes.POINTER(MBI),
    ctypes.c_size_t,
]
k32.VirtualQueryEx.restype = ctypes.c_size_t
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


def ptr(obj, off):
    b = read(obj + off, 8)
    return struct.unpack("<Q", b)[0] if len(b) == 8 else 0


def uobj(obj):
    b = read(obj, 0x28)
    if len(b) < 0x28:
        return None
    flags = struct.unpack_from("<I", b, 0x08)[0]
    cls = struct.unpack_from("<Q", b, 0x10)[0]
    idx, num = struct.unpack_from("<II", b, 0x18)
    name = FNAMES.get(idx, f"#{idx}")
    if num:
        name = f"{name}_{num-1}"
    cname = None
    if cls:
        cb = read(cls, 0x20)
        if len(cb) >= 0x20:
            cidx = struct.unpack_from("<I", cb, 0x18)[0]
            cname = FNAMES.get(cidx)
    return {"addr": hex(obj), "flags": hex(flags), "name": name, "class": cname}


def decode_text(obj, off):
    raw = read(obj + off, 24)
    info = {"raw": raw.hex()}
    if len(raw) < 16:
        return info
    p0 = struct.unpack_from("<Q", raw, 0)[0]
    info["p0"] = hex(p0)
    if p0:
        inner = read(p0, 64)
        info["p0_bytes"] = inner.hex()
        # try FString at common FTextHistory offsets
        for hoff in (0x00, 0x08, 0x10, 0x18, 0x20, 0x28):
            if hoff + 16 > len(inner) and p0:
                chunk = read(p0 + hoff, 16)
            else:
                chunk = inner[hoff : hoff + 16] if hoff + 16 <= len(inner) else read(p0 + hoff, 16)
            if len(chunk) != 16:
                continue
            sp, num, mx = struct.unpack("<Qii", chunk)
            if sp and 0 < num <= 128 and mx >= num:
                data = read(sp, num * 2)
                try:
                    text = data.decode("utf-16le").rstrip("\x00")
                except Exception:
                    continue
                if text and all(32 <= ord(ch) < 0x3000 or ch in "\t" for ch in text):
                    info.setdefault("candidates", []).append(
                        {"at": hex(hoff), "text": text, "num": num, "max": mx}
                    )
    return info


TRAINS = [
    0x21F000D8030,
    0x21F008B66A0,
    0x21F00B34D10,
    0x21F016A0060,
    0x21F016A19F0,
    0x21F016ACCE0,
]


def snapshot(obj):
    return {
        "id": uobj(obj),
        "Speed": f64(obj, 0xA90),
        "Speedometer": f64(obj, 0xDE8),
        "current_speed": f64(obj, 0xD68),
        "AbsoluteSpeed": f64(obj, 0x1158),
        "speedLIMIT": f64(obj, 0x1218),
        "Max Speed": f64(obj, 0xB90),
        "brake_pressure": f64(obj, 0x1198),
        "isPossess": u8(obj, 0xC34),
        "isDoorOpen": u8(obj, 0xC53),
        "isBrake": u8(obj, 0xB39),
        "parking": u8(obj, 0x173C),
        "service": u8(obj, 0x16C5),
        "evidencni": fname(obj, 0xDD4),
        "Poradove": ptr(obj, 0x6F0),
        "StaniceID": fname(obj, 0x12A0),
        "LastStanice": fname(obj, 0x12E8),
        "konecna1": fname(obj, 0x12AC),
        "konecna2": fname(obj, 0x12B4),
        "smer1": u8(obj, 0x12A8),
        "pocet_vagonu": i32(obj, 0x1368),
        "timetable": ptr(obj, 0x12C8),
        "Destinace": decode_text(obj, 0xE60),
    }


print("=== SNAPSHOT 1 ===")
for obj in TRAINS:
    s = snapshot(obj)
    print(s["id"]["name"], hex(obj))
    for k, v in s.items():
        if k == "id":
            continue
        if k == "timetable" and v:
            print("  timetable", hex(v), uobj(v))
        elif k == "Poradove" and v:
            print("  Poradove_cislo", hex(v), uobj(v) if v > 0x10000 else v)
        else:
            print(f"  {k}: {v}")

time.sleep(2)
print("=== SNAPSHOT 2 after 2s ===")
for obj in TRAINS:
    print(
        uobj(obj)["name"],
        "Speed",
        f64(obj, 0xA90),
        "Speedometer",
        f64(obj, 0xDE8),
        "current_speed",
        f64(obj, 0xD68),
        "possess",
        u8(obj, 0xC34),
    )

clock = 0x21F069A9A00
ticks = struct.unpack("<q", read(clock + 0x2D0, 8))[0]
total = ticks // 10_000_000
print(
    "CLOCK",
    f"{(total // 3600) % 24:02d}:{(total // 60) % 60:02d}:{total % 60:02d}",
    "open",
    u8(clock, 0x2DB),
)

# Find PlayerController-like names
print("=== controller-like fnames ===")
want = []
for idx, name in FNAMES.items():
    low = name.lower()
    if "playercontroller" in low or name.endswith("Controller_C") or "BP_Metro" in name:
        want.append((idx, name))
for idx, name in sorted(want, key=lambda x: x[1])[:80]:
    print(hex(idx), name)

# Pawn Controller property offset
print("=== Pawn/Controller properties ===")
for cls, label in ((0x7FF4530FBC00, "Pawn"),):
    blob = read(cls, 0x80)
    child = struct.unpack_from("<Q", blob, 0x50)[0]
    cur = child
    seen = set()
    while cur and cur not in seen:
        seen.add(cur)
        b = read(cur, 0x50)
        pname = FNAMES.get(struct.unpack_from("<I", b, 0x20)[0], "?")
        off = struct.unpack_from("<i", read(cur, 0x48), 0x44)[0]
        if pname in {"Controller", "PlayerState", "AIControllerClass", "AutoPossessPlayer"}:
            print(label, pname, hex(off))
        cur = struct.unpack_from("<Q", b, 0x18)[0]

k32.CloseHandle(h)
