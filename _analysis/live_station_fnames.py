import sys

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
reader.snapshot()
needles = (
    "stanic",
    "Stanic",
    "station",
    "Station",
    "zastav",
    "Metromap",
    "koleje",
    "Skalka",
    "SKALKA",
    "Dejvick",
    "Dejvická",
    "Muzeum",
    "Mustek",
    "Můstek",
)
print("fname count", len(reader.fnames))
hits = []
for index, name in reader.fnames.items():
    if any(n.lower() in name.lower() for n in needles):
        hits.append(name)
for name in sorted(set(hits), key=str.lower):
    print(name)
print("hits", len(set(hits)))
reader.close()
