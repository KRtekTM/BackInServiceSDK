from pathlib import Path

ucas = Path(r"F:\SteamLibrary\steamapps\common\Back in Service\BackInService\Content\Paks\BackInService-Windows.ucas")
utoc = Path(r"F:\SteamLibrary\steamapps\common\Back in Service\BackInService\Content\Paks\BackInService-Windows.utoc")

# Pull printable ASCII/UTF16 strings around known hits.
hits = {
    "StaniceTable": 399536918,
    "getMyVagons": 246827784,
    "timetable_a": 23104070,
    "Jizda": 242026599,
}

def ascii_strings(data: bytes, min_len=4):
    out = []
    cur = bytearray()
    for b in data:
        if 32 <= b < 127:
            cur.append(b)
        else:
            if len(cur) >= min_len:
                out.append(cur.decode("ascii"))
            cur.clear()
    if len(cur) >= min_len:
        out.append(cur.decode("ascii"))
    return out

def utf16_strings(data: bytes, min_len=4):
    out = []
    # even alignment
    for align in (0, 1):
        cur = []
        i = align
        while i + 1 < len(data):
            lo, hi = data[i], data[i + 1]
            if hi == 0 and 32 <= lo < 127:
                cur.append(chr(lo))
            else:
                if len(cur) >= min_len:
                    out.append("".join(cur))
                cur = []
            i += 2
        if len(cur) >= min_len:
            out.append("".join(cur))
    return out

with ucas.open("rb") as f:
    for name, off in hits.items():
        start = max(0, off - 4096)
        f.seek(start)
        blob = f.read(16384)
        print(f"===== {name} @ {off} =====")
        strs = ascii_strings(blob) + utf16_strings(blob)
        # unique preserve order
        seen = set()
        for s in strs:
            if s not in seen:
                seen.add(s)
                print(s)

print("===== utoc asset-like names =====")
data = utoc.read_bytes()
needles = [
    b"StaniceTable",
    b"timetable",
    b"BP_Train",
    b"MetroFunkce",
    b"/Game/",
]
# dump nearby path fragments
for n in [b"StaniceTable", b"Timetable_HUD", b"BP_Train_8172", b"Jizda"]:
    i = data.find(n)
    print(n, i)
    if i >= 0:
        frag = data[max(0, i - 80) : i + 80]
        print(ascii_strings(frag, 3))
