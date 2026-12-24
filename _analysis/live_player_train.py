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
EXE_BASE = 0x7FF726D60000
EXE_END = EXE_BASE + 0x93AF000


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
NAME_TO_IDX = {}
for idx, name in FNAMES.items():
    NAME_TO_IDX.setdefault(name, idx)


def uobj(obj):
    if not obj:
        return None
    b = read(obj, 0x28)
    if len(b) < 0x28:
        return None
    vtable = struct.unpack_from("<Q", b, 0x00)[0]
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
            cname = FNAMES.get(struct.unpack_from("<I", cb, 0x18)[0])
    return {
        "addr": hex(obj),
        "name": name,
        "class": cname,
        "flags": hex(flags),
        "vtable_ok": EXE_BASE <= vtable < EXE_END,
    }


def fname(obj, off):
    idx, num = struct.unpack("<II", read(obj + off, 8))
    base = FNAMES.get(idx, f"#{idx}")
    return f"{base}_{num-1}" if num else base


def f64(obj, off):
    return struct.unpack("<d", read(obj + off, 8))[0]


def i32(obj, off):
    return struct.unpack("<i", read(obj + off, 4))[0]


def u8(obj, off):
    return read(obj + off, 1)[0]


def ptr(obj, off):
    return struct.unpack("<Q", read(obj + off, 8))[0]


def decode_text(obj, off):
    raw = read(obj + off, 16)
    p0 = struct.unpack_from("<Q", raw, 0)[0]
    if not p0:
        return None
    inner = read(p0, 64)
    for hoff in (0x00, 0x08, 0x10, 0x18, 0x20, 0x28, 0x30):
        chunk = read(p0 + hoff, 16)
        if len(chunk) != 16:
            continue
        sp, num, mx = struct.unpack("<Qii", chunk)
        if sp and 0 < num <= 128 and mx >= num:
            data = read(sp, num * 2)
            try:
                text = data.decode("utf-16le").rstrip("\x00")
            except Exception:
                continue
            if text:
                return text
    return raw.hex()


def textblock_text(widget):
    # UTextBlock::Text is typically FText. Walk class for 'Text'
    if not widget:
        return None
    cls = ptr(widget, 0x10)
    seen = set()
    text_off = None
    while cls and cls not in seen:
        seen.add(cls)
        blob = read(cls, 0x58)
        super_cls = struct.unpack_from("<Q", blob, 0x40)[0]
        child = struct.unpack_from("<Q", blob, 0x50)[0]
        cur = child
        seenf = set()
        while cur and cur not in seenf:
            seenf.add(cur)
            b = read(cur, 0x50)
            pname = FNAMES.get(struct.unpack_from("<I", b, 0x20)[0], "?")
            off = struct.unpack_from("<i", read(cur, 0x48), 0x44)[0]
            if pname == "Text":
                text_off = off
                break
            cur = struct.unpack_from("<Q", b, 0x18)[0]
        if text_off is not None:
            break
        cls = super_cls if super_cls > 0x10000 else 0
    if text_off is None:
        return {"widget": uobj(widget), "text_off": None}
    return {"widget": uobj(widget), "text_off": hex(text_off), "text": decode_text(widget, text_off)}


PC = 0x21F05697B90
pawn = ptr(PC, 0x350)
print("AcknowledgedPawn", hex(pawn), uobj(pawn))
print("Pawn", hex(ptr(PC, 0x2E8)), uobj(ptr(PC, 0x2E8)))
print("Controller on pawn", uobj(ptr(pawn, 0x2D8)))

OFF = {
    "Speed": 0xAE8,
    "is Brake?": 0xB91,
    "Max Speed": 0xBE8,
    "isPossess?": 0xC8C,
    "is Door Open?": 0xCAB,
    "IsRightDoorOpen?": None,
    "current_speed": 0xDC0,
    "evidencni_cislo": 0xE2C,
    "Speedometer": 0xE40,
    "Destinace": 0xEB8,
    "AbsoluteSpeed": 0x11B0,
    "brake_pressure": 0x11F0,
    "speedLIMIT": 0x1270,
    "StaniceID": 0x12F8,
    "smer1": 0x1300,
    "konecna1": 0x1304,
    "konecna2": 0x130C,
    "timetable": 0x1320,
    "LastStanice": 0x1340,
    "pocet_vagonu": 0x13C0,
}


def dump_train(obj, label):
    print("====", label, hex(obj), uobj(obj))
    print("  Speed", f64(obj, 0xAE8))
    print("  Speedometer", f64(obj, 0xE40))
    print("  current_speed", f64(obj, 0xDC0))
    print("  AbsoluteSpeed", f64(obj, 0x11B0))
    print("  speedLIMIT", f64(obj, 0x1270))
    print("  Max Speed", f64(obj, 0xBE8))
    print("  brake_pressure", f64(obj, 0x11F0))
    print("  isPossess?", u8(obj, 0xC8C))
    print("  is Door Open?", u8(obj, 0xCAB))
    print("  is Brake?", u8(obj, 0xB91))
    print("  evidencni_cislo", fname(obj, 0xE2C))
    print("  Destinace", decode_text(obj, 0xEB8))
    print("  StaniceID", fname(obj, 0x12F8))
    print("  LastStanice", fname(obj, 0x1340))
    print("  konecna1", fname(obj, 0x1304))
    print("  konecna2", fname(obj, 0x130C))
    print("  smer1", u8(obj, 0x1300))
    print("  pocet_vagonu", i32(obj, 0x13C0))
    tt = ptr(obj, 0x1320)
    print("  timetable", hex(tt), uobj(tt) if tt else None)
    print("  Controller", uobj(ptr(obj, 0x2D8)))


dump_train(pawn, "PLAYER TRAIN t0")
time.sleep(2)
dump_train(pawn, "PLAYER TRAIN t+2s")

# WBP_Speed texts
WBP = 0x21FA486B6B0
print("WBP_Speed", uobj(WBP))
for off, label in ((0x2D0, "TextBlock0"), (0x2D8, "TextBlock1"), (0x2E0, "TextBlock2"), (0x2E8, "Speed Widget"), (0x2F0, "speed_fake")):
    p = ptr(WBP, off)
    print(label, hex(p), uobj(p) if p else None)
    if p and label.startswith("Text"):
        print(" ", textblock_text(p))
    if p and label == "speed_fake":
        print("  speed_fake as double?", end=" ")
        # speed_fake is object ptr size 8, not double
        print(uobj(p))

# clock
clock = 0x21F069A9A00
ticks = struct.unpack("<q", read(clock + 0x2D0, 8))[0]
total = ticks // 10_000_000
print("CLOCK", f"{(total // 3600) % 24:02d}:{(total // 60) % 60:02d}:{total % 60:02d}", "open", u8(clock, 0x2DB))

# Find HUD instances with vtable check
TARGETS = {}
for n in ["HUDtrain_C", "Timetable_HUD_C", "mainHUD_C", "HUDactor_C", "WBP_Speed_C", "timetable_C"]:
    idx = NAME_TO_IDX.get(n)
    if idx is not None:
        TARGETS[idx] = n
needles = {struct.pack("<I", idx): name for idx, name in TARGETS.items()}
hits = {name: [] for name in TARGETS.values()}
addr = 0
t0 = time.time()
chunk = 2 * 1024 * 1024
while addr < 0x00007FFFFFFFFFFF and time.time() - t0 < 40:
    m = MBI()
    if not k32.VirtualQueryEx(h, addr, ctypes.byref(m), ctypes.sizeof(m)):
        break
    size = m.RegionSize
    prot = m.Protect
    writable = prot & 0xCC
    if m.State == MEM_COMMIT and writable and not (prot & PAGE_GUARD) and size:
        off = 0
        while off < size:
            n = min(chunk, size - off)
            data = read(m.BaseAddress + off, n)
            if data:
                for needle, name in needles.items():
                    if len(hits[name]) >= 12:
                        continue
                    start = 0
                    while len(hits[name]) < 12:
                        i = data.find(needle, start)
                        if i < 0:
                            break
                        abs_i = m.BaseAddress + off + i
                        if abs_i % 4 == 0 and i >= 0x18:
                            obj = abs_i - 0x18
                            info = uobj(obj)
                            if info and info["vtable_ok"] and info["class"] and name.replace("_C", "") in (info["class"] or "") or (
                                info and info["vtable_ok"] and info["name"] and info["name"].startswith(name)
                            ):
                                hits[name].append(info)
                        start = i + 4
            off += n
    nxt = m.BaseAddress + size
    if nxt <= addr:
        break
    addr = nxt

print("hud scan", round(time.time() - t0, 1))
for name, items in hits.items():
    print("===", name, len(items))
    for info in items:
        print(" ", info)

k32.CloseHandle(h)
