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
    cname = FNAMES.get(struct.unpack_from("<I", read(cls, 0x20), 0x18)[0]) if cls else None
    return f"{name} [{cname}] flags={hex(flags)}"


def walk_props(cls):
    props = []
    seen_cls = set()
    while cls and cls not in seen_cls:
        seen_cls.add(cls)
        blob = read(cls, 0x80)
        cname = FNAMES.get(struct.unpack_from("<I", blob, 0x18)[0])
        super_cls = struct.unpack_from("<Q", blob, 0x40)[0]
        child = struct.unpack_from("<Q", blob, 0x50)[0]
        cur = child
        seen = set()
        while cur and cur not in seen:
            seen.add(cur)
            b = read(cur, 0x50)
            pname = FNAMES.get(struct.unpack_from("<I", b, 0x20)[0], "?")
            pb = read(cur, 0x50)
            off = struct.unpack_from("<i", pb, 0x44)[0]
            esize = struct.unpack_from("<i", pb, 0x34)[0]
            fclass = struct.unpack_from("<Q", pb, 0x00)[0]
            fcname = None
            if fclass:
                # FFieldClass has Name at some offset; try +0x00 vtable-like then name
                raw = read(fclass, 0x20)
                # UE FFieldClass: CastFlags at 0x10? Name typically FName at +0x00 after? 
                # Observed earlier FField starts with FFieldClass*. Dump first fname-like.
                for noff in (0x00, 0x08, 0x10, 0x18):
                    if noff + 4 <= len(raw):
                        nm = FNAMES.get(struct.unpack_from("<I", raw, noff)[0])
                        if nm and nm.endswith("Property"):
                            fcname = nm
                            break
            props.append((cname, pname, off, esize, fcname, cur))
            cur = struct.unpack_from("<Q", b, 0x18)[0]
        cls = super_cls if super_cls > 0x10000 else 0
    return props


def decode_ftext(addr):
    raw = read(addr, 24)
    results = []
    # try several pointer slots
    for poff in (0, 8):
        p = struct.unpack_from("<Q", raw, poff)[0]
        if not p:
            continue
        for hoff in range(0, 0x40, 8):
            chunk = read(p + hoff, 16)
            if len(chunk) != 16:
                continue
            sp, num, mx = struct.unpack("<Qii", chunk)
            if sp and 0 < num <= 64 and mx >= num:
                data = read(sp, min(num, 64) * 2)
                try:
                    text = data.decode("utf-16le").rstrip("\x00")
                except Exception:
                    continue
                if text and any(ch.isalnum() or ch in " .:-/" for ch in text):
                    results.append((hex(poff), hex(hoff), text, num))
    return raw.hex(), results


PAWN = 0x21FB5610060
print("PLAYER", uobj(PAWN))
print("evidencni bytes", read(PAWN + 0xE2C, 16).hex())
print("evidencni as double", struct.unpack("<d", read(PAWN + 0xE2C, 8))[0])
print("evidencni as fname", struct.unpack("<II", read(PAWN + 0xE2C, 8)))
print("StaniceID bytes", read(PAWN + 0x12F8, 8).hex(), struct.unpack("<II", read(PAWN + 0x12F8, 8)))
print("LastStanice bytes", read(PAWN + 0x1340, 8).hex())
print("Destinace", decode_ftext(PAWN + 0xEB8))

print("=== 8171 cab-like properties ===")
cls = struct.unpack_from("<Q", read(PAWN, 0x18), 0x10)[0]
for owner, pname, off, esize, fcname, cur in walk_props(cls):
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
            "timetable",
            "napet",
            "tlak",
            "pressure",
            "cabin",
            "park",
            "hud",
            "cislo",
        )
    ):
        val = None
        if esize == 8:
            raw = read(PAWN + off, 8)
            d = struct.unpack("<d", raw)[0]
            p = struct.unpack("<Q", raw)[0]
            idx, num = struct.unpack("<II", raw)
            val = {
                "d": d,
                "p": hex(p),
                "obj": uobj(p) if p > 0x10000 else None,
                "fname": FNAMES.get(idx),
            }
        elif esize == 4:
            val = struct.unpack("<i", read(PAWN + off, 4))[0]
        elif esize == 1:
            val = read(PAWN + off, 1)[0]
        elif esize == 16:
            val = decode_ftext(PAWN + off)[1]
        print(f"{owner}.{pname} 0x{off:x} sz={esize} {fcname} -> {val}")

print("=== HUDtrain instance props ===")
HUD = 0x21FA35D3B20
print(uobj(HUD))
hcls = struct.unpack_from("<Q", read(HUD, 0x18), 0x10)[0]
for owner, pname, off, esize, fcname, cur in walk_props(hcls):
    if owner in {"Widget", "UserWidget", "Visual", "Object"}:
        continue
    val = None
    if esize == 8:
        p = struct.unpack_from("<Q", read(HUD + off, 8))[0]
        val = (hex(p), uobj(p) if p else None)
        if p and "Text" in (uobj(p) or ""):
            val = (val, decode_ftext(p + 0x188)[1])
    elif esize == 16:
        val = decode_ftext(HUD + off)[1]
    elif esize == 1:
        val = read(HUD + off, 1)[0]
    elif esize == 4:
        val = struct.unpack("<i", read(HUD + off, 4))[0]
    print(f"  {pname} 0x{off:x} sz={esize} -> {val}")

print("=== WBP_Speed TextBlock raw ===")
for tb in (0x2203CF063D0, 0x21F88E67A20, 0x2203DB0DCF0):
    print(uobj(tb), "Text+0x188", decode_ftext(tb + 0x188))
    print("  bytes", read(tb + 0x188, 24).hex())

print("=== mainHUD instance ===")
MH = 0x21F9BB486E0
print(uobj(MH))
mcls = struct.unpack_from("<Q", read(MH, 0x18), 0x10)[0]
for owner, pname, off, esize, fcname, cur in walk_props(mcls):
    if owner in {"Widget", "UserWidget", "Visual", "Object"}:
        continue
    extra = ""
    if esize == 8:
        p = struct.unpack_from("<Q", read(MH + off, 8))[0]
        extra = f"{hex(p)} {uobj(p) if p else None}"
    print(f"  {pname} 0x{off:x} sz={esize} {extra}")

k32.CloseHandle(h)
