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

EXE_BASE = 0x7FF726D60000
EXE_END = EXE_BASE + 0x93AF000

# ComparisonIndex values from live FNamePool
TARGETS = {
    1547779: "Default__GLOBAL_TIME_C",
    1546404: "Default__BP_Train_Master_TM_NewOVRDRW_V2_C",
    1443018: "Default__timetable_C",
    325701: "BP_Train_Master_TM_NewOVRDRW_V2_C",
    445560: "GLOBAL_TIME_C",
    370216: "timetable_C",
}


def read(addr, n):
    buf = (ctypes.c_char * n)()
    got = ctypes.c_size_t(0)
    ok = k32.ReadProcessMemory(h, addr, buf, n, ctypes.byref(got))
    return bytes(buf[: got.value]) if ok else b""


needles = {struct.pack("<I", idx): (idx, name) for idx, name in TARGETS.items()}
hits = {name: [] for name in TARGETS.values()}
addr = 0
scanned = 0
t0 = time.time()
chunk = 2 * 1024 * 1024
while addr < 0x00007FFFFFFFFFFF and time.time() - t0 < 50:
    m = MBI()
    if not k32.VirtualQueryEx(h, addr, ctypes.byref(m), ctypes.sizeof(m)):
        break
    size = m.RegionSize
    prot = m.Protect
    writable = prot & 0xCC  # RW / WC / RWX / WCX
    if (
        m.State == MEM_COMMIT
        and writable
        and not (prot & PAGE_GUARD)
        and prot != PAGE_NOACCESS
    ):
        off = 0
        while off < size:
            n = min(chunk, size - off)
            data = read(m.BaseAddress + off, n)
            scanned += len(data)
            for needle, (idx, name) in needles.items():
                if len(hits[name]) >= 8:
                    continue
                start = 0
                while len(hits[name]) < 8:
                    i = data.find(needle, start)
                    if i < 0:
                        break
                    abs_i = m.BaseAddress + off + i
                    # UObject.NamePrivate is typically 4-aligned
                    if abs_i % 4 == 0:
                        obj = abs_i - 0x18
                        blob = read(obj, 0x30)
                        if len(blob) == 0x30:
                            vtable, flags, internal, class_ptr, name_idx, name_num, outer = struct.unpack(
                                "<QIIQIIQ", blob[:40]
                            )
                            if (
                                EXE_BASE <= vtable < EXE_END
                                and name_idx == idx
                                and class_ptr > 0x10000
                            ):
                                hits[name].append(
                                    {
                                        "obj": hex(obj),
                                        "vtable": hex(vtable),
                                        "class": hex(class_ptr),
                                        "name_num": name_num,
                                        "outer": hex(outer),
                                        "flags": hex(flags),
                                    }
                                )
                    start = i + 4
            off += n
    nxt = m.BaseAddress + size
    if nxt <= addr:
        break
    addr = nxt

print("scanned_mb", round(scanned / 1024 / 1024, 1), "secs", round(time.time() - t0, 1))
for name, items in hits.items():
    print(name, len(items))
    for item in items:
        print(" ", item)
k32.CloseHandle(h)
