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
WANTED = {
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
    "Current Time",
    "isMetroOpen?",
    "stanice_name",
    "starting_station",
    "konecna_current",
    "Body",
}


def walk_class(cls, label):
    print("====", label, hex(cls))
    seen_cls = set()
    while cls and cls not in seen_cls:
        seen_cls.add(cls)
        blob = read(cls, 0x80)
        name_idx = struct.unpack_from("<I", blob, 0x18)[0]
        super_cls = struct.unpack_from("<Q", blob, 0x40)[0]
        child = struct.unpack_from("<Q", blob, 0x50)[0]
        print(" class", FNAMES.get(name_idx), "super", hex(super_cls), "child", hex(child))
        cur = child
        seen = set()
        while cur and cur not in seen:
            seen.add(cur)
            b = read(cur, 0x80)
            if len(b) < 0x50:
                break
            name = FNAMES.get(struct.unpack_from("<I", b, 0x20)[0], "?")
            # dump ints that could be Offset_Internal
            ints = [struct.unpack_from("<i", b, off)[0] for off in range(0x30, 0x70, 4)]
            if name in WANTED:
                print("  PROP", name, hex(cur), "ints", ints)
                print("   hex", b[0x30:0x70].hex())
            cur = struct.unpack_from("<Q", b, 0x18)[0]
        cls = super_cls if super_cls > 0x10000 else 0
        if cls and not (0x21F00000000 <= cls <= 0x22000000000 or 0x7FF000000000 <= cls):
            break


walk_class(0x21F25FA4DE0, "train")
walk_class(0x21F2C055500, "clock")
walk_class(0x21F2BDCEE30, "timetable")
k32.CloseHandle(h)
