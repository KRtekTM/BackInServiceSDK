from pathlib import Path

needles = [
    b"BP_Train_Master_TM_NewOVRDRW_V2",
    b"BP_Train_8172",
    b"BP_Train_8171_vagon",
    b"BP_train_master_BASE",
    b"trainOutsideCOMMInterface",
    b"Timetable_HUD",
    b"StaniceTable",
    b"MetroFunkce",
    b"BP_HLASIC_MANAGER",
    b"WBP_Speed",
    b"WBP_camshaft",
    b"timetable",
    b"Jizda",
    b"stanice",
    b"getMyVagons",
    b"request_vevc_TM",
]

files = [
    Path(r"F:\SteamLibrary\steamapps\common\Back in Service\BackInService\Content\Paks\BackInService-Windows.pak"),
    Path(r"F:\SteamLibrary\steamapps\common\Back in Service\BackInService\Content\Paks\BackInService-Windows.utoc"),
    Path(r"F:\SteamLibrary\steamapps\common\Back in Service\BackInService\Content\Paks\global.utoc"),
    Path(r"F:\SteamLibrary\steamapps\common\Back in Service\BackInService\Content\Paks\global.ucas"),
]

# Stream-search smaller containers fully. For the 4.9GB ucas, scan in chunks.
ucas = Path(r"F:\SteamLibrary\steamapps\common\Back in Service\BackInService\Content\Paks\BackInService-Windows.ucas")

def search_file(path: Path, needles, chunk_size=8 * 1024 * 1024):
    hits = {n.decode(): [] for n in needles}
    overlap = max(len(n) for n in needles) - 1
    with path.open("rb") as f:
        offset = 0
        prev = b""
        while True:
            data = f.read(chunk_size)
            if not data:
                break
            buf = prev + data
            base = offset - len(prev)
            for n in needles:
                start = 0
                key = n.decode()
                while True:
                    i = buf.find(n, start)
                    if i < 0:
                        break
                    abs_off = base + i
                    if abs_off >= offset or not prev:
                        if len(hits[key]) < 5:
                            hits[key].append(abs_off)
                    start = i + 1
            prev = buf[-overlap:] if overlap else b""
            offset += len(data)
    return hits

for path in files:
    print(f"=== {path.name} ({path.stat().st_size} bytes) ===")
    hits = search_file(path, needles)
    for k, v in hits.items():
        print(f"  {k}: {v if v else 'NONE'}")

print(f"=== {ucas.name} ({ucas.stat().st_size} bytes, streaming) ===")
hits = search_file(ucas, needles, chunk_size=16 * 1024 * 1024)
for k, v in hits.items():
    print(f"  {k}: {v if v else 'NONE'}")
