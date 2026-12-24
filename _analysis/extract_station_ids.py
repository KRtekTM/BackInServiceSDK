from pathlib import Path
import re

ucas = Path(r"F:\SteamLibrary\steamapps\common\Back in Service\BackInService\Content\Paks\BackInService-Windows.ucas")
utoc = Path(r"F:\SteamLibrary\steamapps\common\Back in Service\BackInService\Content\Paks\BackInService-Windows.utoc")

# Collect /Game/GEN3 paths and station-like tokens from utoc (directory index is plaintext).
utoc_text = utoc.read_bytes()
paths = sorted(set(re.findall(rb"/Game/[A-Za-z0-9_./-]+", utoc_text)))
print("utoc /Game paths", len(paths))
for p in paths:
    s = p.decode("ascii", "ignore")
    if any(k in s.lower() for k in ("stanic", "station", "timetable", "jizda", "metro", "train", "hlaseni", "data")):
        print(s)

print("\n=== StaniceTable neighborhood strings ===")
off = 399536918
with ucas.open("rb") as f:
    f.seek(max(0, off - 20000))
    blob = f.read(80000)

# UTF-16LE strings
utf16 = []
i = 0
while i + 1 < len(blob):
    if blob[i + 1] == 0 and 32 <= blob[i] < 127:
        chars = []
        j = i
        while j + 1 < len(blob) and blob[j + 1] == 0 and 32 <= blob[j] < 127:
            chars.append(chr(blob[j]))
            j += 2
        if len(chars) >= 3:
            utf16.append("".join(chars))
        i = j
    else:
        i += 1

ascii_s = re.findall(rb"[ -~]{4,}", blob)
print("-- utf16 --")
for s in utf16:
    print(s)
print("-- ascii interesting --")
for s in ascii_s:
    t = s.decode("ascii")
    if any(c.isalpha() for c in t):
        print(t)
