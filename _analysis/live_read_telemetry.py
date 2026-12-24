import ctypes
import ctypes.wintypes as w
import struct
import time

pid = 45140
k32 = ctypes.WinDLL("kernel32", use_last_error=True)
MEM_COMMIT = 0x1000
PAGE_GUARD = 0x100
PAGE_NOACCESS = 0x01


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

TRAIN_CLASS = 0x21F25FA4DE0
CLOCK_CLASS = 0x21F2C055500
TIMETABLE_CLASS = 0x21F2BDCEE30
EXE_BASE = 0x7FF726D60000
EXE_END = EXE_BASE + 0x93AF000

# Dump-time offsets from 2025-06-20. Used only as a live probe.
TRAIN_OFF = {
    "Speed": (0xA40, "d"),
    "is Brake?": (0xAE9, "b"),
    "isReverse?": (0xAF9, "b"),
    "Max Speed": (0xB40, "d"),
    "isPossess?": (0xBE4, "b"),
    "is Door Open?": (0xC03, "b"),
    "current_speed": (0xD18, "d"),
    "evidencni_cislo": (0xD84, "n"),
    "Speedometer": (0xD98, "d"),
    "Destinace": (0xE10, "t"),
    "speedLIMIT": (0x11C8, "d"),
    "StaniceID": (0x1250, "n"),
    "smer1": (0x1258, "b"),
    "Konecna1": (0x125C, "n"),
    "Konecna2": (0x1264, "n"),
    "LastStanice": (0x1298, "n"),
    "pocet_vagonu": (0x1318, "i"),
}
CLOCK_OFF = {
    "Current Time": (0x2D0, "ts"),
    "isMetroOpen?": (0x2DB, "b"),
}
TABLE_OFF = {
    "stanice_name": (0x440, "n"),
    "starting_station": (0x2C8, "n"),
    "konecna_current": (0x2E4, "n"),
    "smer1": (0x2D0, "b"),
    "Body": (0x4A0, "d"),
}


def read(addr, n):
    buf = (ctypes.c_char * n)()
    got = ctypes.c_size_t(0)
    ok = k32.ReadProcessMemory(h, addr, buf, n, ctypes.byref(got))
    return bytes(buf[: got.value]) if ok else b""


def fname_to_str(index, number=0):
    # filled later
    return FNAMES.get(index, f"#{index}") + (f"_{number-1}" if number else "")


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


def decode_field(obj, offset, kind):
    if kind == "d":
        b = read(obj + offset, 8)
        return struct.unpack("<d", b)[0] if len(b) == 8 else None
    if kind == "i":
        b = read(obj + offset, 4)
        return struct.unpack("<i", b)[0] if len(b) == 4 else None
    if kind == "b":
        b = read(obj + offset, 1)
        return bool(b[0]) if b else None
    if kind == "n":
        b = read(obj + offset, 8)
        if len(b) != 8:
            return None
        idx, num = struct.unpack("<II", b)
        return fname_to_str(idx, num)
    if kind == "ts":
        b = read(obj + offset, 8)
        if len(b) != 8:
            return None
        ticks = struct.unpack("<q", b)[0]
        total = ticks // 10_000_000
        hh = (total // 3600) % 24
        mm = (total // 60) % 60
        ss = total % 60
        return f"{hh:02d}:{mm:02d}:{ss:02d} ticks={ticks}"
    if kind == "t":
        # FText is opaque; dump first pointer
        b = read(obj + offset, 16)
        return b.hex() if b else None
    return None


def find_instances(class_ptr, limit=32):
    needle = struct.pack("<Q", class_ptr)
    found = []
    addr = 0
    t0 = time.time()
    chunk = 2 * 1024 * 1024
    while addr < 0x00007FFFFFFFFFFF and time.time() - t0 < 40 and len(found) < limit:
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
            and prot != PAGE_NOACCESS
        ):
            off = 0
            while off < size and len(found) < limit:
                n = min(chunk, size - off)
                data = read(m.BaseAddress + off, n)
                start = 0
                while len(found) < limit:
                    i = data.find(needle, start)
                    if i < 0:
                        break
                    abs_i = m.BaseAddress + off + i
                    if abs_i % 8 == 0:
                        obj = abs_i - 0x10  # ClassPrivate at +0x10
                        blob = read(obj, 0x28)
                        if len(blob) >= 0x28:
                            vtable = struct.unpack_from("<Q", blob, 0)[0]
                            class_at = struct.unpack_from("<Q", blob, 0x10)[0]
                            name_idx, name_num = struct.unpack_from("<II", blob, 0x18)
                            flags = struct.unpack_from("<I", blob, 8)[0]
                            if (
                                class_at == class_ptr
                                and EXE_BASE <= vtable < EXE_END
                                and not (flags & 0x10)  # skip some
                            ):
                                found.append(
                                    {
                                        "obj": obj,
                                        "name": fname_to_str(name_idx, name_num),
                                        "flags": flags,
                                    }
                                )
                    start = i + 8
                off += n
        nxt = m.BaseAddress + size
        if nxt <= addr:
            break
        addr = nxt
    return found


FNAMES = load_fnames()
print("fnames", len(FNAMES))

trains = find_instances(TRAIN_CLASS)
clocks = find_instances(CLOCK_CLASS)
tables = find_instances(TIMETABLE_CLASS)
print("trains", len(trains))
for t in trains:
    print(" ", hex(t["obj"]), t["name"], hex(t["flags"]))
print("clocks", len(clocks))
for t in clocks:
    print(" ", hex(t["obj"]), t["name"], hex(t["flags"]))
print("tables", len(tables))
for t in tables:
    print(" ", hex(t["obj"]), t["name"], hex(t["flags"]))

print("\n=== TRAIN VALUES (dump offsets) ===")
for t in trains:
    if t["name"].startswith("Default__"):
        continue
    print("TRAIN", t["name"], hex(t["obj"]))
    for key, (off, kind) in TRAIN_OFF.items():
        print(f"  {key}={decode_field(t['obj'], off, kind)}")

print("\n=== CLOCK ===")
for t in clocks:
    if t["name"].startswith("Default__"):
        continue
    print("CLOCK", t["name"], hex(t["obj"]))
    for key, (off, kind) in CLOCK_OFF.items():
        print(f"  {key}={decode_field(t['obj'], off, kind)}")

print("\n=== TIMETABLE ===")
for t in tables:
    if t["name"].startswith("Default__"):
        continue
    print("TABLE", t["name"], hex(t["obj"]))
    for key, (off, kind) in TABLE_OFF.items():
        print(f"  {key}={decode_field(t['obj'], off, kind)}")

k32.CloseHandle(h)
