# Back in Service neoficiální komunitní SDK 25714832.0.2.18

Neoficiální komunitní projekt – není spojený s vývojářem ani vydavatelem hry a není jím schválený. Technické identifikátory (`backinservice-sdk`, named pipe `\\.\pipe\BackInServiceSDK.*`, složka nastavení `%LOCALAPPDATA%\BackInServiceSDK`) zůstávají kvůli zpětné kompatibilitě.

Telemetrický most pro hru **Back in Service: a Metro Driver**. Tato verze SDK je určená pro instalaci Steam build **25714832** (veřejná větev, 4. 10. 2026, AppID 3331320). Unreal `ProjectVersion` v téhle buildě je `0.0.0.0`, proto se kompatibilita pozná podle Steam build ID. Verze SDK je ve formátu `{verze hry}.{verze SDK}`, tedy teď `25714832.0.2.18`.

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

Telemetrický webserver drží snímky v paměti a posílá je do prohlížeče přes HTTP. Stejné tlačítko webserver, relay i klienta podle stavu spustí nebo vypne. Tlačítko instalace UE4SS také doinstaluje chybějící vybrané skripty; pokud se instalovaná Lua telemetrie nebo multiplayer ghost liší od aktuální verze SDK, zobrazí přesně zastaralou část a přepne se na cílenou aktualizaci. **Odinstalovat** jde jen když je UE4SS nainstalované. Multiplayer relay poslouchá na zadané adrese a portu. Klient se připojuje k zadané adrese relay, portu a přezdívce. Hostitel spustí relay i klienta. Druhý počítač relay nespouští a do adresy klienta dá IP hostitele. Po změně zdroje, portu nebo klienta použijte **Znovu načíst**.

Telemetrie se na disk neukládá. Live zdroj čte paměť hry, UE4SS posílá snímky named pipe a webserver drží poslední stav v RAM.

Instalace, aktualizace i odinstalace vyžadují zavřenou hru. Aktualizace mění jen zastaralé Lua skripty a zachovává nastavení povolení modů. UE4SS v4.0.0 se při první instalaci stáhne z oficiálního GitHub release a rozbalí do `BackInService\Binaries\Win64\`: v Win64 zůstane jen `dwmapi.dll`, ostatní soubory jsou ve složce `ue4ss\`. Odinstalace smaže jen UE4SS a naše módy, herní soubory nechá.

Launcher si pamatuje vyplněné adresy, porty, přezdívku a volby v `%LOCALAPPDATA%\BackInServiceSDK\launcher-settings.json` (nebo v `BIS_TELEMETRY_HOME`, pokud je nastaveno). Soubor je mimo distribuční složku `release`, takže jeho přepsání nastavení nesmaže. Multiplayer klient se po spuštění launcheru automaticky nepřipojuje.

### Distribuční složka

Čistý balíček pro uživatele vytvoříte v kořeni repozitáře:

```powershell
.\publish-release.ps1
```

Výsledkem je složka `release` s launcherem, runtime soubory SDK, mapou a módy UE4SS; neobsahuje testy, analýzy, příklady ani vývojové soubory. Existující výchozí složku `release` skript po sestavení stagingu automaticky nahradí novými soubory. U jiné existující cílové cesty je nutné výslovné `-Force`. Uživatel potřebuje Windows a Python 3.11+ s Tkinterem; binární UE4SS se stáhne při instalaci a ověří kontrolním součtem.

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

1. V ovládacím okně zvolte telemetrii a stiskněte **Nainstalovat UE4SS**; pokud launcher označí zastaralé skripty, stejným tlačítkem aktualizujte uvedenou část.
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
| `python -m bis_telemetry --source mock serve --mp-demo` | dashboard s demo vzdáleným vlakem |

Přepínač `--source mock|ue4ss|udp|live` volí zdroj. Výchozí je `live`. V okně `auto` nejdřív použije UE4SS, když telemetrický mod není nainstalovaný a hra běží použije `live`, jinak `mock`.

## Prototyp multiplayeru

Hra zůstává single-player. Prototyp posílá stav vaší soupravy přes vlastní relay a u ostatních klientů ukáže cizí vlak na dashboardu. UE4SS mod `BisGhost` navíc vykreslí statickou vizuální kopii každého vozu a jmenovku hráče, pokud je UE4SS nainstalované.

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

Stav relace je na `http://127.0.0.1:27100/mp`. Python most posílá vzdálené vlaky modu `BisGhost` přes `\\.\pipe\BackInServiceSDK.remote`. Na jednom počítači musí mít klienti různé `--name`, protože se podle něj ukládá ID hráče. Síťový snímek je `bis.mp.v2` (všichni hráči musí mít stejnou verzi SDK) a nese `consist_id`, EVČ, spline, směr, `world_position`, `map_lon` / `map_lat`, `speed_cm_s` a pořadové číslo `seq`. Pohybující se vlak posílá dynamické aktualizace přibližně 30× za sekundu (jen měnící se hodnoty), stojící vlak jen heartbeat; plný snímek (klíčový) posílá dvakrát za sekundu nebo při změně soupravy. Sockety používají `TCP_NODELAY` a relay encoduje broadcast jednou pro všechny příjemce, takže spojení škáluje i na více hráčů v místnosti.

Instalace `BisGhost`: v ovládacím okně zaškrtněte multiplayer ghost a nainstalujte UE4SS. Pak spusťte hru, relay a webserver s připojeným klientem.

Značku lze otestovat i bez druhého klienta: spusťte hru a nastupte do kabiny, potom v repozitáři spusťte:

```powershell
$env:PYTHONPATH = "src"
python -m bis_telemetry --source live serve --mp-demo
```

Demo peer se umístí na aktuální trať hráče.

`BisGhost` skládá soupravu z nekolizních `StaticMeshComponent` potomků jednoho pohyblivého kořenového `StaticMeshActor` na vůz; aktivní vlakový Blueprint se nespawnuje, takže ghost nemá AI, tick ani kolize. Pokud zdrojový Blueprint představuje celou soupravu, `Vagons` se použije jen k výběru jednoho vozu podle role. Vizuální vzor se přitom vyhledává podle přesné `class_name` a role každého pozicového vozu, takže smíchaná souprava nepoužije vzor čelního vozu pro vložený vůz jiné třídy; chybějící `class_name` se nahrazuje pouze jako fallback podle role. Visible/static parts jsou deduplikovány podle mesh, umístění, otočení, škálování a materiálu, takže se zbytečně nekopírují skryté a geometricky duplicitní komponenty. Výběr se pak už nerekurzí přes další seznamy vozů a sourozenci, kteří se objeví v hierarchii `ChildActorComponent`, se přeskočí; součásti sousedních vozů tak nedostanou offset vůči jinému vozu. Pořadí vozů zůstává pořadím herního pole `Vagons`, nepřepočítává se podle momentálně delší osy X/Y, takže se při zatáčení nepřehazují mesh sloty. Když přijaté pozice sousedních vozů zjevně nesedí k přirozenému rozestupu, rozestupy se kanonizují přibližně na 1950 cm. Relé posílá dynamické aktualizace pohybujícího se vlaku přibližně 30× za sekundu přes neblokující fronty pro klienty a neodeslané staré pozice slučuje na nejnovější. Ghost vykresluje přibližně 30× za sekundu; polohy mezi snímky interpoluje se zpožděním odvozeným z pozorovaného intervalu sítových vzorků (max. 200 ms), časovou osu vzorků vyrovnává podle času odeslání místo času příchodu, a při krátké ztrátě pokračuje omezenou extrapolací (max. 300 ms). Pružinové vyhlazení s časovou konstantou ~60 ms a bezpečnostní limit rychlosti zabraňují skokům; při velkém skoku (teleport) se pozice přichytne okamžitě. Slot vozu se nerebuilduje při přechodné změně třídy (čeká 400 ms).

U vícevozových souprav se při dostupných polohách jednotlivých vozů natočení odvozuje od směru koleje, ne pouze z transformu jediného vozu. Krátký výpadek síťového snímku nebo polohy nezničí vykreslené aktéry; odpojený peer se odstraní až po ochranné prodlevě. Jmenovka používá viditelný `TextRenderActor` ve výšce 4 m nad ovládanou kabinou podle příznaku `possessed`; u starších payloadů bez tohoto příznaku použije polohu řídicího vlaku, pak deklarovanou kabinu a nakonec první nalezený vůz, nikdy střed soupravy. Text používá RobotoDistanceField, aby se správně zobrazily české znaky. Skeletální mesh komponenty se z bezpečnostních důvodů nekopírují a mod na ně vypíše upozornění. Kdyby statický model zatím nešlo načíst, BisGhost soupravu nevykreslí: kostky/koule a jiné primitivní zástupky se nepoužívají. Unreal `DrawDebug*` se nepoužívá, protože v Shipping buildu není vykreslování debug tvarů dostupné. Demo vždy posílá tři vozy Ečs.

## Ověření

```powershell
$env:PYTHONPATH = "src"
python -m pytest tests
```

Live zdroj převádí `Speed` z cm/s na km/h koeficientem `0.036`. HUD ukazuje celá čísla, takže při `Speed ≈ 300` je na HUD `10` a v telemetrii `10.8` km/h. `speedLIMIT` už je v km/h. Poloha soupravy je v `train.position` z vlastnosti `train_location`. Pro mapu se počítá `world_position` ze spline a `Front Whell Distance` a převádí se na `map_lon` / `map_lat`. Natočení je yaw z `Move_Train_rotator`. JSON dále obsahuje soupravu, ostatní vlaky, HUD, kabinové hodiny, cestující, pořadové číslo a údaje o koleji. Dashboard ukazuje verzi hry a SDK v záhlaví, hodnoty zaokrouhluje na 4 desetinná místa, panely jdou sbalit a v režimu úprav přeskládat. Výchozí vzhled je tmavý, jde přepnout na světlý. Soupravy 81-71 i Ečs se na dashboardu skládají ze stejného bokorysu podle počtu vozů. Mapa umí plynulý zoom, posun a tooltip nad vlakem. Levé a pravé dveře se čtou zvlášť podle posunu křídel. Podklady mapy jsou v `data/prague_metro.json`. Podrobnosti z analýzy jsou v `docs/findings.md`.
