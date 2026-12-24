# BackInServiceSDK

Telemetrický most pro hru **Back in Service**. Čte údaje o soupravě, jízdním řádu a kabině a dává je k dispozici vlastnímu hardwaru (ovládací pult, displeje, další software).

Hra nemá oficiální telemetry SDK. Živé čtení proto používá UE4SS a jména Blueprint vlastností. Offsety z dumpů se pro běh nepoužívají.

## Co umí

- mock zdroj pro vývoj hardwaru bez spuštěné hry
- čtení `telemetry.json`, které zapisuje UE4SS Lua mod
- HTTP JSON na `http://127.0.0.1:27100/telemetry`
- jednoduchý dashboard na `http://127.0.0.1:27100/`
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

1. Nainstalujte UE4SS do složky hry  
   `F:\SteamLibrary\steamapps\common\Back in Service\BackInService\Binaries\Win64\`
2. Zkopírujte `ue4ss/BisTelemetry` do `...\Win64\ue4ss\Mods\`
3. Do `ue4ss\Mods\mods.txt` přidejte `BisTelemetry : 1`
4. Spusťte hru a nastupte do kabiny
5. Spusťte most:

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

Přepínač `--source mock|file|udp` volí zdroj. Výchozí je `file`.

## Ověření

```powershell
$env:PYTHONPATH = "src"
python -m pytest tests
```

Jednotky rychlosti a přesný význam některých kabinových hodnot je potřeba ověřit až při živém čtení. Podrobnosti z analýzy jsou v `docs/findings.md`.
