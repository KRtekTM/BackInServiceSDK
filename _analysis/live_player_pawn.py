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


def uobj(obj):
    if not obj:
        return None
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
    super_name = None
    if cls:
        cb = read(cls, 0x48)
        if len(cb) >= 0x20:
            cname = FNAMES.get(struct.unpack_from("<I", cb, 0x18)[0])
        if len(cb) >= 0x48:
            super_cls = struct.unpack_from("<Q", cb, 0x40)[0]
            if super_cls:
                sb = read(super_cls, 0x20)
                if len(sb) >= 0x20:
                    super_name = FNAMES.get(struct.unpack_from("<I", sb, 0x18)[0])
    return {
        "addr": hex(obj),
        "name": name,
        "class": cname,
        "super": super_name,
        "flags": hex(flags),
        "cls": hex(cls) if cls else None,
    }


def walk_props(cls, wanted=None, print_all=False):
    out = {}
    seen_cls = set()
    while cls and cls not in seen_cls:
        seen_cls.add(cls)
        blob = read(cls, 0x80)
        if len(blob) < 0x58:
            break
        cname = FNAMES.get(struct.unpack_from("<I", blob, 0x18)[0])
        super_cls = struct.unpack_from("<Q", blob, 0x40)[0]
        child = struct.unpack_from("<Q", blob, 0x50)[0]
        print("CLASS", cname, hex(cls), "super", hex(super_cls))
        cur = child
        seen = set()
        while cur and cur not in seen:
            seen.add(cur)
            b = read(cur, 0x50)
            if len(b) < 0x48:
                break
            pname = FNAMES.get(struct.unpack_from("<I", b, 0x20)[0], "?")
            pb = read(cur, 0x48)
            off = struct.unpack_from("<i", pb, 0x44)[0]
            esize = struct.unpack_from("<i", pb, 0x34)[0]
            out[pname] = (off, esize, cname)
            if print_all or (wanted and pname in wanted):
                print(f"  {pname} off=0x{off:x} size={esize}")
            cur = struct.unpack_from("<Q", b, 0x18)[0]
        cls = super_cls if super_cls > 0x10000 else 0
    return out


PC = 0x21F05697B90
print("PC", uobj(PC))
pc_cls = struct.unpack_from("<Q", read(PC, 0x18), 0x10)[0]
print("=== playerController properties ===")
wanted_pc = {
    "Pawn",
    "AcknowledgedPawn",
    "Character",
    "PlayerCameraManager",
    "timetable_UI",
    "MyHUD",
}
pc_props = walk_props(pc_cls, wanted=wanted_pc)

for pname in ["Pawn", "AcknowledgedPawn", "Character", "timetable_UI"]:
    if pname in pc_props:
        off = pc_props[pname][0]
        p = struct.unpack("<Q", read(PC + off, 8))[0]
        print("PC", pname, hex(off), hex(p), uobj(p) if p else None)

# 8171 train instance and class
T8171 = 0x21F008B19F0
print("8171 inst", uobj(T8171))
print("=== 8171 class telemetry props ===")
cls8171 = 0x21F25FA4A50
wanted_train = {
    "Speed",
    "Speedometer",
    "current_speed",
    "speedLIMIT",
    "Max Speed",
    "StaniceID",
    "LastStanice",
    "konecna1",
    "konecna2",
    "smer1",
    "pocet_vagonu",
    "Destinace",
    "evidencni_cislo",
    "isPossess?",
    "is Door Open?",
    "is Brake?",
    "brake_pressure",
    "AbsoluteSpeed",
    "timetable",
    "Controller",
}
props8171 = walk_props(cls8171, wanted=wanted_train)

print("=== 8171 live values ===")
for pname, (off, esize, owner) in props8171.items():
    if pname not in wanted_train:
        continue
    if esize == 8 and pname in {
        "Speed",
        "Speedometer",
        "current_speed",
        "speedLIMIT",
        "Max Speed",
        "brake_pressure",
        "AbsoluteSpeed",
    }:
        val = struct.unpack("<d", read(T8171 + off, 8))[0]
    elif esize == 8 and pname in {"StaniceID", "LastStanice", "konecna1", "konecna2", "evidencni_cislo"}:
        idx, num = struct.unpack("<II", read(T8171 + off, 8))
        val = FNAMES.get(idx)
    elif esize == 8:
        p = struct.unpack("<Q", read(T8171 + off, 8))[0]
        val = (hex(p), uobj(p) if p else None)
    elif esize == 4:
        val = struct.unpack("<i", read(T8171 + off, 4))[0]
    elif esize == 1:
        val = read(T8171 + off, 1)[0]
    elif esize == 16:
        val = read(T8171 + off, 16).hex()
    else:
        val = read(T8171 + off, min(esize, 16)).hex()
    print(f"  {pname} 0x{off:x} = {val}")

# WBP_Speed instance
WBP = 0x21FA486B6B0
print("WBP_Speed", uobj(WBP))
wcls = struct.unpack_from("<Q", read(WBP, 0x18), 0x10)[0]
print("=== WBP_Speed properties ===")
wprops = walk_props(wcls, print_all=True)

# Timetable HUD class
print("=== Timetable_HUD class ===")
hud_cls = 0x21F0435F040
print(uobj(hud_cls))
walk_props(hud_cls, print_all=True)

k32.CloseHandle(h)
