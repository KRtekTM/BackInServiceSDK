# BackInServiceSDK 25714832

Telemetrický most pro hru **Back in Service: a Metro Driver**. Tato verze SDK je určená pro instalaci Steam build **25714832** (veřejná větev, 4. 10. 2026, AppID 3331320). Unreal `ProjectVersion` v téhle buildě je `0.0.0.0`, proto se kompatibilita pozná podle Steam build ID.

Hra nemá oficiální telemetry SDK. Živé čtení jde buď přímo z paměti běžící hry (`--source live`), nebo přes UE4SS a jména Blueprint vlastností. Offsety z dumpů se pro běh nepoužívají; live zdroj si aktuální offsety bere z UClass za běhu.

## Co umí

- mock zdroj pro vývoj hardwaru bez spuštěné hry
- čtení `telemetry.json`, které zapisuje UE4SS Lua mod
- HTTP JSON na `http://127.0.0.1:27100/telemetry`
- dashboard s mapou pražského metra na `http://127.0.0.1:27100/`
- volitelný UDP broadcast na port `27101`

Schéma snímku je `bis.telemetry.v1`. Pole jsou v `src/bis_telemetry/model.py`. Mapování herních vlastností je v `data/property_map.json`.

## Rychlý start bez hry

```powershell
cd H:\_projects\BackInServiceSDK
$env:PYTHONPATH = "src"
python -m bis_telemetry --source mock serve
```

Pak otevřete `http://127.0.0.1:27100/` nebo:

```powershell
python -m bis_telemetry --source mock dump
python -m bis_telemetry --source mock watch
```

Hardware může volat HTTP, například `examples/poll_http.py`.

## Živé čtení ze hry

Nejjednodušší cesta bez instalace do složky hry:

1. Spusťte Back in Service a nastupte do kabiny
2. V tomto repozitáři spusťte most:

```powershell
cd H:\_projects\BackInServiceSDK
$env:PYTHONPATH = "src"
python -m bis_telemetry --source live serve
```

3. Otevřete dashboard `http://127.0.0.1:27100/`
4. JSON je na `http://127.0.0.1:27100/telemetry`

První snímek může trvat několik sekund, protože se v procesu hledá ovladač hráče, kabina a herní hodiny. Potom se hodnoty obnovují průběžně. Čtení potřebuje oprávnění otevřít proces hry; když Windows přístup odmítne, spusťte terminál stejně jako hru, ne jako správce proti běžné hře.

Další příkazy se stejným zdrojem:

```powershell
python -m bis_telemetry --source live dump
python -m bis_telemetry --source live watch
```

### Volitelně přes UE4SS

1. Nainstalujte UE4SS do složky hry  
   `F:\SteamLibrary\steamapps\common\Back in Service\BackInService\Binaries\Win64\`
2. Zkopírujte `ue4ss/BisTelemetry` do `...\Win64\ue4ss\Mods\`
3. Do `ue4ss\Mods\mods.txt` přidejte `BisTelemetry : 1`
4. Spusťte hru a nastupte do kabiny
5. Spusťte most bez `--source live`:

```powershell
$env:PYTHONPATH = "src"
python -m bis_telemetry serve
```

Lua mod zapisuje `%LOCALAPPDATA%\BackInServiceSDK\telemetry.json`. Cestu lze změnit proměnnými `BIS_TELEMETRY_HOME` nebo `BIS_TELEMETRY_FILE`.

Instalaci UE4SS do složky hry tento repozitář sám neprovádí.

## Příkazy

| Příkaz | Účel |
| --- | --- |
| `python -m bis_telemetry serve` | HTTP JSON a dashboard |
| `python -m bis_telemetry dump` | jeden JSON snímek |
| `python -m bis_telemetry watch` | průběžný řádek hodnot |
| `python -m bis_telemetry broadcast` | UDP JSON |
| `python -m bis_telemetry paths` | cesty k souboru telemetrie |

Přepínač `--source mock|file|udp|live` volí zdroj. Výchozí je `file`. Pro běžící hru bez UE4SS použijte `live`.

## Ověření

```powershell
$env:PYTHONPATH = "src"
python -m pytest tests
```

Live zdroj převádí `Speed` z cm/s na km/h koeficientem `0.036`. HUD ukazuje celá čísla, takže při `Speed ≈ 300` je na HUD `10` a v telemetrii `10.8` km/h. `speedLIMIT` už je v km/h. Poloha soupravy je v `train.position` z vlastnosti `train_location`. Pro mapu se počítá `world_position` ze spline a `Front Whell Distance` a převádí se na `map_lon` / `map_lat`. Natočení je yaw z `Move_Train_rotator`. JSON dále obsahuje soupravu, ostatní vlaky, HUD, kabinové hodiny, cestující, pořadové číslo a údaje o koleji. Dashboard ukazuje verzi hry a SDK v záhlaví, hodnoty zaokrouhluje na 4 desetinná místa, panely jdou sbalit a v režimu úprav přeskládat. Výchozí vzhled je tmavý, jde přepnout na světlý. Souprava 81-71 je bokorys z Openclipartu, Ečs je fotografie z Wikimedia Commons. Mapa umí plynulý zoom, posun a tooltip nad vlakem. Levé a pravé dveře se čtou zvlášť podle posunu křídel. Podklady mapy jsou v `data/prague_metro.json`. Podrobnosti z analýzy jsou v `docs/findings.md`.
