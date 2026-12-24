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


def fname(idx, num=0):
    base = FNAMES.get(idx, f"#{idx}")
    return f"{base}_{num-1}" if num else base


def uobj_name(addr):
    blob = read(addr, 0x28)
    if len(blob) < 0x28:
        return None
    idx, num = struct.unpack_from("<II", blob, 0x18)
    return fname(idx, num)


# Dump candidate ChildProperties pointers from UClass/UStruct
classes = {
    "train": 0x21F25FA4DE0,
    "clock": 0x21F2C055500,
    "timetable": 0x21F2BDCEE30,
}

for label, cls in classes.items():
    print("CLASS", label, hex(cls), uobj_name(cls))
    blob = read(cls, 0x200)
    for off in range(0x30, 0x180, 8):
        ptr = struct.unpack_from("<Q", blob, off)[0]
        if ptr < 0x10000:
            continue
        # Try interpret as FField: NamePrivate often at +0x20 or +0x28
        field = read(ptr, 0x40)
        if len(field) < 0x30:
            continue
        for name_off in (0x20, 0x28, 0x18):
            idx = struct.unpack_from("<I", field, name_off)[0]
            name = FNAMES.get(idx)
            if name:
                print(f"  class+{off:#x} -> {ptr:#x} name@{name_off:#x} {name}")
                break
    print()

k32.CloseHandle(h)
