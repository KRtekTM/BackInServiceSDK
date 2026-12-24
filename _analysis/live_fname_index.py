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
print("CurrentBlock", current_block, "Cursor", cursor)
blocks_addr = 0x7FF72F5B6950
raw = read(blocks_addr, 8 * (current_block + 1))
blocks = [struct.unpack_from("<Q", raw, i * 8)[0] for i in range(current_block + 1)]
print("nblocks", len(blocks))
for i, b in enumerate(blocks):
    print(i, hex(b))

wanted = {
    "None",
    "Speed",
    "Speedometer",
    "current_speed",
    "speedLIMIT",
    "Max Speed",
    "StaniceID",
    "LastStanice",
    "Konecna1",
    "Konecna2",
    "smer1",
    "pocet_vagonu",
    "Destinace",
    "evidencni_cislo",
    "isPossess?",
    "is Door Open?",
    "is Brake?",
    "GLOBAL_TIME_C",
    "timetable_C",
    "Current Time",
    "isMetroOpen?",
    "BP_Train_Master_TM_NewOVRDRW_V2_C",
    "BP_Train_8172_C",
    "BP_train_master_BASE_C",
    "Default__BP_Train_Master_TM_NewOVRDRW_V2_C",
    "Default__GLOBAL_TIME_C",
    "Default__timetable_C",
}
found = {}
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
        idx16 = (bi << 16) | (i >> 1)
        if name in wanted and name not in found:
            found[name] = {"block": bi, "offset": i, "idx16": idx16, "wide": wide}
        i += 2 + nbytes
        if i % 2:
            i += 1

print("FOUND", len(found))
for k in sorted(found):
    v = found[k]
    print(
        f"{k}: block={v['block']} off={v['offset']} idx16={v['idx16']} wide={v['wide']}"
    )
print("MISSING", sorted(wanted - set(found)))
k32.CloseHandle(h)
