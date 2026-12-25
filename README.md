# BackInServiceSDK 25714832

Telemetrický most pro hru **Back in Service: a Metro Driver**. Tato verze SDK je určená pro instalaci Steam build **25714832** (veřejná větev, 4. 10. 2026, AppID 3331320). Unreal `ProjectVersion` v téhle buildě je `0.0.0.0`, proto se kompatibilita pozná podle Steam build ID.

Hra nemá oficiální telemetry SDK. Živé čtení jde buď přímo z paměti běžící hry (`--source live`), nebo přes UE4SS a jména Blueprint vlastností. Offsety z dumpů se pro běh nepoužívají; live zdroj si aktuální offsety bere z UClass za běhu.

## Co umí

- mock zdroj pro vývoj hardwaru bez spuštěné hry
- živé čtení z paměti hry, případně UE4SS stream přes named pipe v RAM
- HTTP JSON na `http://127.0.0.1:27100/telemetry`
- dashboard s mapou pražského metra na `http://127.0.0.1:27100/`
- volitelný UDP broadcast na port `27101`
- prototyp ghost multiplayeru: relay, sdílení stavu soupravy a vzdálené vlaky na mapě

Schéma snímku je `bis.telemetry.v1`. Pole jsou v `src/bis_telemetry/model.py`. Mapování herních vlastností je v `data/property_map.json`.

## Ovládací okno

Nejjednodušší ovládání je okno `launcher.bat`, nebo:

```powershell
cd H:\_projects\BackInServiceSDK
$env:PYTHONPATH = "src"
python -m bis_telemetry launcher
```

Okno je rozložené do šířky: nahoře je stav, vlevo instalace a multiplayer relay, vpravo telemetrický webserver a multiplayer klient.

V okně jde:

- nainstalovat UE4SS spolu s telemetrií, multiplayer ghostem, nebo obojím
- UE4SS a naše módy zase odinstalovat
- spustit, znovu načíst nebo vypnout telemetrický webserver
- změnit port dashboardu
- otevřít dashboard v prohlížeči
- spustit hru
- spustit nebo vypnout multiplayer relay a nastavit, na jaké adrese a portu poslouchá
- připojit multiplayer klienta k relay, včetně adresy, portu a přezdívky
- načíst hráčskou přezdívku ze hry nebo z uložené pozice

Telemetrický webserver drží snímky v paměti a posílá je do prohlížeče přes HTTP. Stejné tlačítko webserver, relay i klienta podle stavu spustí nebo vypne. **Nainstalovat UE4SS** jde jen když UE4SS ještě není ve hře, **Odinstalovat** jen když nainstalované je. Multiplayer relay poslouchá na zadané adrese a portu. Klient se připojuje k zadané adrese relay, portu a přezdívce. Hostitel spustí relay i klienta. Druhý počítač relay nespouští a do adresy klienta dá IP hostitele. Po změně zdroje, portu nebo klienta použijte **Znovu načíst**.

Telemetrie se na disk neukládá. Live zdroj čte paměť hry, UE4SS posílá snímky named pipe a webserver drží poslední stav v RAM.

Instalace i odinstalace vyžadují zavřenou hru. UE4SS v4.0.0 se stáhne z oficiálního GitHub release a rozbalí do `BackInService\Binaries\Win64\`: v Win64 zůstane jen `dwmapi.dll`, ostatní soubory jsou ve složce `ue4ss\`. Odinstalace smaže jen UE4SS a naše módy, herní soubory nechá.

Přezdívka se bere z `playerController_C.player_name`. Když hra neběží, použije se `playerNameS` z uložené pozice `SaveGames\first.sav`. Multiplayer ji ukáže jako jméno hráče.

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

1. V ovládacím okně zvolte telemetrii a stiskněte **Nainstalovat UE4SS**
2. Spusťte hru a nastupte do kabiny
3. Spusťte telemetrický webserver, zdroj `ue4ss` nebo `auto`

Lua mod posílá snímky do `\\.\pipe\BackInServiceSDK.telemetry`. Cestu pipe lze změnit proměnnou `BIS_TELEMETRY_PIPE`.

## Příkazy

| Příkaz | Účel |
| --- | --- |
| `python -m bis_telemetry serve` | HTTP JSON a dashboard |
| `python -m bis_telemetry dump` | jeden JSON snímek |
| `python -m bis_telemetry watch` | průběžný řádek hodnot |
| `python -m bis_telemetry broadcast` | UDP JSON |
| `python -m bis_telemetry paths` | named pipe pro telemetrii a multiplayer |
| `python -m bis_telemetry launcher` | ovládací okno |
| `python -m bis_telemetry install` | nainstalovat UE4SS, telemetrii i multiplayer |
| `python -m bis_telemetry uninstall` | odebrat UE4SS a naše módy |
| `python -m bis_telemetry status` | stav hry a instalace |
| `python -m bis_telemetry mp-relay` | relay pro ghost multiplayer |
| `python -m bis_telemetry --source mock serve --mp-demo` | dashboard s ukázkovým vzdáleným vlakem |

Přepínač `--source mock|ue4ss|udp|live` volí zdroj. Výchozí je `live`. V okně `auto` nejdřív použije UE4SS, když telemetrický mod není nainstalovaný a hra běží použije `live`, jinak `mock`.

## Prototyp multiplayeru

Hra zůstává single-player. Prototyp posílá stav vaší soupravy přes vlastní relay a u ostatních klientů ukáže cizí vlak na dashboardu. Do světa hry umí UE4SS mod `BisGhost` vytvořit 3D značku, pokud je UE4SS nainstalované.

Bez druhého počítače:

```powershell
$env:PYTHONPATH = "src"
python -m bis_telemetry --source mock serve --mp-demo
```

Dva klienti na jednom stroji:

```powershell
python -m bis_telemetry mp-relay
python -m bis_telemetry --source mock serve --mp --name prvni --port 27100
python -m bis_telemetry --source mock serve --mp --name druhy --port 27102
```

Živá hra:

```powershell
python -m bis_telemetry mp-relay
python -m bis_telemetry --source live serve --mp --name strojvedouci
```

Stav relace je na `http://127.0.0.1:27100/mp`. Python most posílá vzdálené vlaky modu `BisGhost` přes `\\.\pipe\BackInServiceSDK.remote`. Na jednom počítači musí mít klienti různé `--name`, protože se podle něj ukládá ID hráče. Síťový snímek je `bis.mp.v1` a nese `consist_id`, EVČ, spline, směr, `world_position` a `map_lon` / `map_lat`.

Instalace `BisGhost`: v ovládacím okně zaškrtněte multiplayer ghost a nainstalujte UE4SS. Pak spusťte hru, relay a webserver s připojeným klientem.

Značku lze otestovat i bez druhého klienta: spusťte hru a nastupte do kabiny, potom v repozitáři spusťte:

```powershell
$env:PYTHONPATH = "src"
python -m bis_telemetry --source live serve --mp-demo
```

Demo peer se umístí na aktuální trať hráče.

Značka ve světě je skutečný nekolizní `StaticMeshActor` nad přijatým `world_position` (použije engine Sphere/Cube, případně načtený mesh místního vlaku). Nepoužívá `DrawDebug*`, protože ty jsou v Shipping buildu Unreal vypnuté. Mod odstraní značky po odpojení peerů; v `UE4SS.log` se při úspěchu objeví `visible marker spawned`. Cizí souprava se zatím nespawnuje jako plný vlak a nezasahuje do návěstidel ani jízdního řádu.

## Ověření

```powershell
$env:PYTHONPATH = "src"
python -m pytest tests
```

Live zdroj převádí `Speed` z cm/s na km/h koeficientem `0.036`. HUD ukazuje celá čísla, takže při `Speed ≈ 300` je na HUD `10` a v telemetrii `10.8` km/h. `speedLIMIT` už je v km/h. Poloha soupravy je v `train.position` z vlastnosti `train_location`. Pro mapu se počítá `world_position` ze spline a `Front Whell Distance` a převádí se na `map_lon` / `map_lat`. Natočení je yaw z `Move_Train_rotator`. JSON dále obsahuje soupravu, ostatní vlaky, HUD, kabinové hodiny, cestující, pořadové číslo a údaje o koleji. Dashboard ukazuje verzi hry a SDK v záhlaví, hodnoty zaokrouhluje na 4 desetinná místa, panely jdou sbalit a v režimu úprav přeskládat. Výchozí vzhled je tmavý, jde přepnout na světlý. Soupravy 81-71 i Ečs se na dashboardu skládají ze stejného bokorysu podle počtu vozů. Mapa umí plynulý zoom, posun a tooltip nad vlakem. Levé a pravé dveře se čtou zvlášť podle posunu křídel. Podklady mapy jsou v `data/prague_metro.json`. Podrobnosti z analýzy jsou v `docs/findings.md`.
