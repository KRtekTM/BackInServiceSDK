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
    return {"addr": hex(obj), "name": name, "class": cname, "flags": hex(flags), "cls": cls}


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
            pb = read(cur, 0x48)
            off = struct.unpack_from("<i", pb, 0x44)[0]
            esize = struct.unpack_from("<i", pb, 0x34)[0]
            props.append((cname, pname, off, esize))
            cur = struct.unpack_from("<Q", b, 0x18)[0]
        cls = super_cls if super_cls > 0x10000 else 0
    return props


def decode_ftext(addr):
    raw = read(addr, 16)
    p = struct.unpack_from("<Q", raw, 0)[0]
    found = []
    if p:
        for hoff in range(0, 0x40, 8):
            chunk = read(p + hoff, 16)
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
                    found.append(text)
    return found


def ptr(obj, off):
    return struct.unpack("<Q", read(obj + off, 8))[0]


PAWN = 0x21FB5610060
print("Speed", struct.unpack("<d", read(PAWN + 0xAE8, 8))[0])
print("Speedometer", struct.unpack("<d", read(PAWN + 0xE40, 8))[0])
print("HUD Speed text", decode_ftext(0x21FDA36E350 + 0x188))
print("HUD Limit text", decode_ftext(0x2203DB00100 + 0x188))
print("HUD station text", decode_ftext(0x22045620DC0 + 0x188))
print("mainHUD Time", decode_ftext(0x21F9BB483B0 + 0x188))

clock = 0x21F069A9A00
ticks = struct.unpack("<q", read(clock + 0x2D0, 8))[0]
total = ticks // 10_000_000
print("CLOCK", f"{(total // 3600) % 24:02d}:{(total // 60) % 60:02d}:{total % 60:02d}")

# Vagons TArray
raw = read(PAWN + 0xEF8, 16)
vp, num, mx = struct.unpack("<Qii", raw)
print("Vagons", hex(vp), "num", num, "max", mx)
if vp and 0 < num <= 16:
    for i in range(num):
        p = struct.unpack("<Q", read(vp + i * 8, 8))[0]
        print(" ", i, hex(p), uobj(p))

# parent_Vagons
raw = read(PAWN + 0x358, 16)
vp, num, mx = struct.unpack("<Qii", raw)
print("parent_Vagons", hex(vp), "num", num, "max", mx)
if vp and 0 < num <= 16:
    for i in range(num):
        p = struct.unpack("<Q", read(vp + i * 8, 8))[0]
        print(" ", i, hex(p), uobj(p))

# timetable cabin widget component
WC = 0x21FE9537630
print("timetable_cabin_widget", uobj(WC))
wcls = uobj(WC)["cls"]
print("=== WidgetComponent properties with Widget/User ===")
widget_ptr = None
for owner, pname, off, esize in walk_props(wcls):
    if "Widget" in pname or pname in {"WidgetClass", "bManuallyRedraw"}:
        extra = ""
        if esize == 8:
            p = ptr(WC, off)
            extra = f"{hex(p)} {uobj(p)}"
            if pname == "Widget" or (uobj(p) and uobj(p)["class"] and "timetable" in (uobj(p)["class"] or "").lower()):
                widget_ptr = p
        print(f"  {owner}.{pname} 0x{off:x} sz={esize} {extra}")

if widget_ptr:
    print("CABIN WIDGET", uobj(widget_ptr))
    wcls = uobj(widget_ptr)["cls"]
    for owner, pname, off, esize in walk_props(wcls):
        if owner in {"Widget", "UserWidget", "Visual", "Object"}:
            continue
        extra = ""
        if esize == 8:
            p = ptr(widget_ptr, off)
            info = uobj(p) if p else None
            extra = f"{hex(p)} {info}"
            if info and info["class"] == "TextBlock":
                extra += f" text={decode_ftext(p + 0x188)}"
        elif esize == 16:
            extra = str(decode_ftext(widget_ptr + off))
        elif esize == 1:
            extra = str(read(widget_ptr + off, 1)[0])
        elif esize == 4:
            extra = str(struct.unpack("<i", read(widget_ptr + off, 4))[0])
        print(f"  {pname} 0x{off:x} sz={esize} {extra}")

# Poradove_cislo TextRender
TR = 0x21FDB04DF60
print("Poradove", uobj(TR))
tcls = uobj(TR)["cls"]
for owner, pname, off, esize in walk_props(tcls):
    if pname in {"Text", "TextRender"} or "Text" in pname:
        print(f"  {pname} 0x{off:x} sz={esize} {decode_ftext(TR + off)}")

# timetable class properties from earlier
print("=== timetable class property names ===")
for owner, pname, off, esize in walk_props(0x21F2BDCEE30):
    if owner == "timetable_C":
        print(f"  {pname} 0x{off:x} sz={esize}")

k32.CloseHandle(h)
