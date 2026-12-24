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

print("loaded names", len(FNAMES))
for n in [
    "playerController_C",
    "BP_SamplePlayerController_C",
    "timetable_C",
    "GLOBAL_TIME_C",
    "BP_Train_Master_TM_NewOVRDRW_V2_C",
    "BP_Train_8172_C",
    "BP_Train_8171_C",
    "WBP_Speed_C",
    "Timetable_HUD_C",
]:
    print(" fname", n, NAME_TO_IDX.get(n))

# train controllers
TRAINS = [
    0x21F000D8030,
    0x21F008B66A0,
    0x21F00B34D10,
    0x21F016A0060,
    0x21F016A19F0,
    0x21F016ACCE0,
]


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
            cname = FNAMES.get(struct.unpack_from("<I", cb, 0x18)[0])
    return name, cname, hex(flags), hex(cls)


print("=== train controllers ===")
for obj in TRAINS:
    ctrl = struct.unpack("<Q", read(obj + 0x2D8, 8))[0]
    print(hex(obj), uobj(obj), "Controller", hex(ctrl), uobj(ctrl) if ctrl else None)

TARGETS = {}
for n in [
    "playerController_C",
    "BP_SamplePlayerController_C",
    "timetable_C",
    "WBP_Speed_C",
    "Timetable_HUD_C",
    "BP_Train_8172_C",
    "BP_Train_8171_C",
]:
    idx = NAME_TO_IDX.get(n)
    if idx is not None:
        TARGETS[idx] = n

needles = {struct.pack("<I", idx): (idx, name) for idx, name in TARGETS.items()}
hits = {name: [] for name in TARGETS.values()}
addr = 0
t0 = time.time()
chunk = 2 * 1024 * 1024
while addr < 0x00007FFFFFFFFFFF and time.time() - t0 < 55:
    m = MBI()
    if not k32.VirtualQueryEx(h, addr, ctypes.byref(m), ctypes.sizeof(m)):
        break
    size = m.RegionSize
    prot = m.Protect
    writable = prot & 0xCC
    if (
        m.State == MEM_COMMIT
        and writable
        and not (prot & PAGE_GUARD)
        and size
        and not (EXE_BASE <= m.BaseAddress < EXE_END)
    ):
        off = 0
        while off < size:
            n = min(chunk, size - off)
            data = read(m.BaseAddress + off, n)
            if data:
                for needle, (idx, name) in needles.items():
                    start = 0
                    while True:
                        pos = data.find(needle, start)
                        if pos < 0:
                            break
                        # NamePrivate at +0x18, so object starts 0x18 before
                        if pos >= 0x18:
                            obj = m.BaseAddress + off + pos - 0x18
                            info = uobj(obj)
                            if info and info[0].startswith(name.split("_C")[0]) or (
                                info and name in (info[0] or "")
                            ):
                                hits[name].append((obj, info))
                        start = pos + 4
            off += n
    nxt = m.BaseAddress + size
    if nxt <= addr:
        break
    addr = nxt

print("scan seconds", round(time.time() - t0, 1))
for name, items in hits.items():
    print("===", name, "hits", len(items))
    shown = 0
    for obj, info in items:
        flags = int(info[2], 16)
        # skip CDOs and junk
        if flags & 0x10:
            kind = "CDO"
        else:
            kind = "inst"
        if shown < 20:
            print(" ", kind, hex(obj), info)
            shown += 1

# If player controller found, read Pawn/AcknowledgedPawn. Need offsets from class.
print("=== PlayerController properties of interest ===")
# Find class object by scanning later if needed

k32.CloseHandle(h)
