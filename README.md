# Back in Service komunitní rozšíření a SDK 25714832.0.4.366

Neoficiální komunitní projekt – není spojený s vývojářem ani vydavatelem hry a není jím schválený. Technické identifikátory (`backinservice-sdk`, named pipe `\\.\pipe\BackInServiceSDK.*`, složka nastavení `%LOCALAPPDATA%\BackInServiceSDK`) zůstávají kvůli zpětné kompatibilitě.

Telemetrický most pro hru **Back in Service**. Tato verze SDK je určená pro instalaci Steam build **25714832** (veřejná větev, 4. 10. 2026, AppID 3331320). Unreal `ProjectVersion` v téhle buildě je `0.0.0.0`, proto se kompatibilita pozná podle Steam build ID. Verze SDK je ve formátu `{verze hry}.{verze SDK}`, tedy teď `25714832.0.4.366`.

Hra nemá oficiální telemetry SDK. Živé čtení jde buď přímo z paměti běžící hry (`--source live`), nebo přes UE4SS a jména Blueprint vlastností. Offsety z dumpů se pro běh nepoužívají; live zdroj si aktuální offsety bere z UClass za běhu.

<img width="980" height="579" alt="image" src="https://github.com/user-attachments/assets/91dfe1b1-7ff2-4784-91f9-222fc5489cde" />

## Co umí

- mock zdroj pro vývoj hardwaru bez spuštěné hry
- živé čtení z paměti hry, případně UE4SS stream přes named pipe v RAM
- HTTP JSON na `http://127.0.0.1:27100/telemetry`
- dashboard s mapou pražského metra na `http://127.0.0.1:27100/`; po přiblížení ukáže i návěstidla a jejich stavy (s modem `BisGhost`)
- stejná živá mapa přímo ve hře klávesou **M** (s modem `BisGhost`)
- volitelný UDP broadcast na port `27101`
- prototyp ghost multiplayeru: relay, sdílení stavu soupravy a vzdálené vlaky na mapě

Schéma snímku je `bis.telemetry.v1`. Pole jsou v `src/bis_telemetry/model.py`. Mapování herních vlastností je v `data/property_map.json`.

## Ovládací okno

Nejjednodušší ovládání je okno launcheru. V balíčku ho otevře `BackInServiceSDK.exe`, ve zdrojových souborech `launcher.bat`, nebo:

```powershell
cd H:\_projects\BackInServiceSDK
$env:PYTHONPATH = "src"
python -m bis_telemetry launcher
```

Okno má dva režimy a přepíná se vpravo dole; zvýrazněný je ten, který je právě otevřený. **Jednoduchý** má jedno velké tlačítko, které samo pozná, co je potřeba: **Nainstalovat a hrát**, **Aktualizovat a hrát**, nebo **Hrát**. Na jedno kliknutí všechno připraví a spustí hru; řádek pod ním říká, co se děje nebo co máš udělat, a po chybě jde zkusit totéž znovu. **Expertní** má všechno ostatní: stav, výběr skriptů, odinstalaci, firewall, webserver, relay, klienta a seznam hráčů. Poprvé se otevře jednoduchý režim, a pokud už jsi relay nebo klienta používal, tak expertní; svoji volbu si launcher pamatuje.

Expertní režim je rozložený do šířky: nahoře je stav, vlevo instalace a telemetrický webserver, vpravo multiplayer relay a dole přes celou šířku multiplayer klient.

V expertním režimu jde:

- nainstalovat UE4SS spolu s telemetrií, multiplayer ghostem, nebo obojím
- UE4SS a naše módy zase odinstalovat
- povolit multiplayer relay a klienta ve Windows Firewall na zvolených portech a pravidla zase odebrat
- spustit, znovu načíst nebo vypnout telemetrický webserver
- změnit port dashboardu
- otevřít dashboard v prohlížeči
- spustit hru
- spustit nebo vypnout multiplayer relay a nastavit, na jaké adrese a portu poslouchá
- připojit multiplayer klienta k relay, včetně adresy, portu a přezdívky
- načíst hráčskou přezdívku ze hry nebo z uložené pozice

Přezdívka se píše s háčky a čárkami i na české klávesnici, kterou má Windows vedenou pod jiným jazykem.

Telemetrický webserver drží snímky v paměti a posílá je do prohlížeče přes HTTP. Stejné tlačítko webserver, relay i klienta podle stavu spustí nebo vypne. Tlačítko instalace UE4SS také doinstaluje chybějící vybrané skripty; pokud se instalovaná Lua telemetrie nebo multiplayer ghost liší od aktuální verze SDK, zobrazí přesně zastaralou část a přepne se na cílenou aktualizaci. **Odinstalovat** jde jen když je UE4SS nainstalované. Multiplayer relay poslouchá na zadané adrese a portu. Klient se připojuje k zadané adrese relay, portu a přezdívce. Hostitel spustí relay i klienta. Druhý počítač relay nespouští a do adresy klienta dá IP hostitele. Hodnoty, které se čtou jen při spuštění, jsou za běhu zamčené: u webserveru zdroj, port a demo vlak, u relay adresa, port, AI vlaky a kolize, u připojeného klienta adresa, port a přezdívka. Pro změnu danou část nejdřív vypni nebo odpoj. Výběr zpráv pro hráče jde měnit i za běhu relay.

Telemetrie se na disk neukládá. Live zdroj čte paměť hry, UE4SS posílá snímky named pipe a webserver drží poslední stav v RAM.

Instalace, aktualizace i odinstalace vyžadují zavřenou hru. Aktualizace mění jen zastaralé Lua skripty a zachovává nastavení povolení modů. UE4SS v4.0.0 se při první instalaci stáhne z oficiálního GitHub release a rozbalí do `BackInService\Binaries\Win64\`: v Win64 zůstane jen `dwmapi.dll`, ostatní soubory jsou ve složce `ue4ss\`. Odinstalace smaže jen UE4SS a naše módy, herní soubory nechá.

Launcher ukazuje složku hry, do které instaluje. Když máš na disku víc kopií, vybere tu, kterou spouští Steam. Najde-li ve hře jinou verzi UE4SS, nabídne **Přeinstalovat UE4SS**: původní UE4SS nechá vedle ve složce `ue4ss-puvodni-…`, tvoje ostatní Lua mody převezme a mody s DLL nechá jen v té záloze, protože jsou sestavené pro jednu verzi UE4SS.

UE4SS potřebuje knihovny z Microsoft Visual C++ (x64), bez kterých se samotná hra obejde. Když některá chybí, launcher to napíše a tlačítko **Stáhnout Visual C++** otevře instalátor od Microsoftu v prohlížeči.

Když hra běží, launcher podle `UE4SS.log` ověří, že se v ní SDK opravdu načetlo. Pokud ne, napíše důvod a co s tím.

Launcher si pamatuje vyplněné adresy, porty, přezdívku a volby v `%LOCALAPPDATA%\BackInServiceSDK\launcher-settings.json` (nebo v `BIS_TELEMETRY_HOME`, pokud je nastaveno). Soubor je mimo distribuční složku `release`, takže jeho přepsání nastavení nesmaže. Multiplayer klient se po spuštění launcheru automaticky nepřipojuje.

### SDK z menu hry a aktualizace

Balíček z GitHubu má vlastní Python. **Nainstalovat a hrát** (v expertním režimu **Nainstalovat UE4SS**) v něm uloží SDK do `%LOCALAPPDATA%\Programs\BackInServiceSDK` a hra si ho od té doby spouští sama na pozadí, takže stačí spustit hru. S jejím koncem skončí i SDK. Okno launcheru je v nabídce Start; když už SDK běží, ukáže se to běžící. **Odinstalovat** spouštění hrou i položku v nabídce Start zruší.

V hlavním menu hry je položka **Komunitní rozšíření a SDK**: otevře dashboard a stáhne novou verzi SDK i skriptů. Na poslední vydání se SDK po spuštění jednou zeptá GitHubu. Stažený balíček se ověří kontrolním součtem a vymění se až po zavření hry, protože hra má staré skripty načtené. **Restartovat hru a dokončit** ji zavře, vymění a znovu spustí. Když se nová verze do minuty neohlásí, vrátí se předchozí i s jejími skripty. Bez internetu funguje SDK dál jako obvykle.

Všechno je v jednom balíčku. Velké obrázky a zvuky v něm má soubor `extra.pack` a instalace je rozbalí do `%LOCALAPPDATA%\Programs\BackInServiceSDK\extra`. Některé zvuky se přehrávají přímo z internetu a jejich server při tom vidí tvoji IP adresu.

SDK spuštěné ze zdrojových souborů se samo neaktualizuje a tlačítko **Stáhnout novou verzi** otevře [web SDK](https://krtektm.github.io/BackInServiceSDK/).

### Windows Firewall

Tlačítko **Povolit ve firewallu** vytvoří po potvrzení a schválení práv správce dvě pravidla pro Python, ve kterém SDK běží: příchozí TCP na portu relay a odchozí TCP na portu klienta. Platí ve všech typech sítí. Když změníš port nebo Python, tlačítko se přepne na **Upravit firewall** a pravidla nahradí, starý port otevřený nezůstane. **Odebrat z firewallu** obě pravidla smaže. Odinstalace UE4SS se firewallu netýká.

Pokud Windows Python ve firewallu blokuje jiným pravidlem (vznikne třeba při odmítnutí dotazu Windows), má přednost před povolením. Launcher na to upozorní a nabídne ho vypnout. Telemetrický webserver pravidlo nepotřebuje, protože poslouchá jen na `127.0.0.1`. Pro hru přes internet je pořád potřeba přesměrovat port relay na routeru nebo použít VPN.

### Distribuční složka

Čistý balíček pro uživatele vytvoříš v kořeni repozitáře:

```powershell
.\publish-release.ps1
```

Výsledkem je složka `release` s launcherem, runtime soubory SDK, mapou a módy UE4SS; neobsahuje testy, analýzy, příklady ani vývojové soubory. Existující výchozí složku `release` skript po sestavení stagingu automaticky nahradí novými soubory. U jiné existující cílové cesty je nutné výslovné `-Force`. Skript stáhne Python z python.org, ověří jeho kontrolní součet a do balíčku dá jen to, co SDK potřebuje. Velké obrázky a zvuky zabalí do souboru `extra.pack` přímo v balíčku. Místo souboru `.bat` je v balíčku malý program `BackInServiceSDK.exe` (`src/starter`), který skript sestaví překladačem z Windows. Uživatel potřebuje jen Windows; binární UE4SS se stáhne při instalaci a ověří kontrolním součtem.

Před vydáním se náš program podepisuje:

1. `publish-release.ps1` dá `BackInServiceSDK.exe` do složky `release-podepsat`.
2. Podepiš ho tam svým certifikátem s časovým razítkem.
3. `finish-release.ps1` ověří, že je to program z tohoto sestavení, vrátí ho do `release`, zkontroluje všechny podpisy a teprve potom vytvoří v `release-data` ZIP a vypíše jeho kontrolní součet. S `-CheckOnly` jen vypíše, co je v balíčku spustitelné a kdo to podepsal.

Přezdívka se bere z `playerController_C.player_name`. Když hra neběží, použije se `playerNameS` z uložené pozice `SaveGames\first.sav`. Multiplayer ji ukáže jako jméno hráče. Přezdívka vyplněná v launcheru (nebo `--name`) má u multiplayer klienta přednost: vidí ji ostatní hráči i dashboard a stav launcheru ji označí jako vlastní. S prázdným políčkem se použije přezdívka ze hry. Každá přezdívka může být v místnosti jen jednou, velikost písmen nerozhoduje: relay pozdějšího hráče odmítne a launcher mu řekne, ať si zvolí jinou. Návrat téhož hráče po výpadku spojení odmítnutý není.

## Rychlý start bez hry

```powershell
cd H:\_projects\BackInServiceSDK
$env:PYTHONPATH = "src"
python -m bis_telemetry --source mock serve
```

Pak otevři `http://127.0.0.1:27100/` nebo:

```powershell
python -m bis_telemetry --source mock dump
python -m bis_telemetry --source mock watch
```

Hardware může volat HTTP, například `examples/poll_http.py`.

## Živé čtení ze hry

Nejjednodušší cesta bez instalace do složky hry:

1. Spusť Back in Service a nastup do kabiny
2. V tomto repozitáři spusť most:

```powershell
cd H:\_projects\BackInServiceSDK
$env:PYTHONPATH = "src"
python -m bis_telemetry --source live serve
```

3. Otevři dashboard `http://127.0.0.1:27100/`
4. JSON je na `http://127.0.0.1:27100/telemetry`

První snímek může trvat několik sekund, protože se v procesu hledá ovladač hráče, kabina a herní hodiny. Potom se hodnoty obnovují průběžně. Čtení potřebuje oprávnění otevřít proces hry; když Windows přístup odmítne, spusť terminál stejně jako hru, ne jako správce proti běžné hře.

Další příkazy se stejným zdrojem:

```powershell
python -m bis_telemetry --source live dump
python -m bis_telemetry --source live watch
```

### Volitelně přes UE4SS

1. V ovládacím okně zvol telemetrii a stiskni **Nainstalovat UE4SS**; pokud launcher označí zastaralé skripty, stejným tlačítkem aktualizuj uvedenou část.
2. Spusť hru a nastup do kabiny
3. Spusť telemetrický webserver, zdroj `ue4ss` nebo `auto`

Po vstupu z menu do hry nechá BisGhost načítací obrazovku, dokud se nedočtou části mapy kolem hráče, nejvýš 15 sekund. Proměnná `BIS_NACITANI=0` pro launcher to vypne.

Lua mod posílá snímky do `\\.\pipe\BackInServiceSDK.telemetry`. Cestu pipe lze změnit proměnnou `BIS_TELEMETRY_PIPE`.

## Příkazy

| Příkaz | Účel |
| --- | --- |
| `python -m bis_telemetry serve` | HTTP JSON a dashboard |
| `python -m bis_telemetry dump` | jeden JSON snímek |
| `python -m bis_telemetry watch` | průběžný řádek hodnot |
| `python -m bis_telemetry broadcast` | UDP JSON |
| `python -m bis_telemetry paths` | cesty telemetrie a dat pro vykreslení multiplayeru |
| `python -m bis_telemetry launcher` | ovládací okno |
| `python -m bis_telemetry install` | nainstalovat UE4SS, telemetrii i multiplayer |
| `python -m bis_telemetry uninstall` | odebrat UE4SS a naše módy |
| `python -m bis_telemetry status` | stav hry a instalace |
| `python -m bis_telemetry mp-relay` | relay pro ghost multiplayer |
| `python -m bis_telemetry --source mock serve --mp-demo` | dashboard s demo vzdáleným vlakem |

Přepínač `--source mock|ue4ss|udp|live` volí zdroj. Výchozí je `live`. V okně `auto` nejdřív použije UE4SS, když telemetrický mod není nainstalovaný a hra běží použije `live`, jinak `mock`.

## Prototyp multiplayeru

Hra zůstává single-player. SDK posílá stav tvojí soupravy a hráče přes vlastní relay. Vzdálené hráče ukazuje dashboard a s nainstalovaným UE4SS modem `BisGhost` i přímo hra.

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
python -m bis_telemetry --source ue4ss serve --mp --name strojvedouci
```

Stav relace je na `http://127.0.0.1:27100/mp`. Most předává `BisGhost` poslední snímek přes `%USERPROFILE%\.backinservice-sdk\mp_remote.json` (mimo `AppData`, protože tam Windows nové soubory Pythonu z Microsoft Storu před hrou schová); soubor přepisuje na místě a číslo snímku na začátku i na konci hlídá, že hra nečte rozepsaná data (`BIS_MP_REMOTE_FILE` nastaví jinou cestu). Starý režim named pipe lze výslovně zapnout přes `BIS_MP_REMOTE_PIPE`; výchozí soubor nečeká v herním vlákně na odpověď Pythonu. Na jednom počítači musí mít klienti různá `--name`, protože podle něj ukládají ID hráče. Pro synchronizaci světa a nové vizuální hodnoty použij u všech hráčů stejnou verzi SDK i obou modů.

Relay lze spustit s volbami `--disable-ai-trains`, `--train-collisions`, `--tunnel-lights`, `--no-ars-limits`, `--no-radio-chat`, `--no-shared-passengers`, `--no-radio-actions` a `--free-equipment`; v launcheru jsou k dispozici přepínače **Vypnout AI vlaky**, **Zapnout kolize souprav**, **Rozsvítit tunely**, **Limity ARS**, **Chat přes vysílačku**, **Přímé interakce vysílačkou**, **Osobní vybavení z obchodu** a **Společní cestující** (ten jde zapnout jen s vypnutými AI vlaky). První možnost u všech hráčů pozastaví výjezdy AI vlaků a už jedoucí AI vlaky odstraní (kromě toho, ve kterém hráč právě jede); po vypnutí volby se provoz obnoví. Druhá zapne kolize vzdálených souprav do 80 m od kamery: hráč jimi neprojde, otevřenými dveřmi může nastoupit a jet jako cestující a ostatní ho vidí na jeho místě ve voze. Když řidiči vypadne spojení, souprava pod cestujícím zůstane až 30 sekund stát a po návratu řidiče jede cestující dál na svém místě; když se souprava objeví kolem hráče stojícího v kolejišti, hra ho postaví na podlahu vozu. Srážka dvou souprav vyvolá herní náraz jen u hráčů, jejichž soupravy se srazily; ostatních se netýká, stejně jako překročení rychlosti a další události cizí jízdy. Třetí rozsvítí všem hráčům zářivky v tunelech a jejich světlo dopadá na stěny i trať; plné světlo se stíny má 32 zářivek nejblíž ke kameře, dál před hráčem svítí zářivky jednodušeji a beze stínů, nejdál 600 m. V launcheru ji lze přepínat i za běhu relay a po vypnutí se tunely vrátí do původního stavu. Čtvrtá možnost je v launcheru zapnutá; když ji vypneš, zabezpečovací zařízení ARS nikoho v místnosti nehlídá: nad povolenou rychlostí nevypne tah, nezabrzdí soupravu a nestrhne body. Omezení ruší i u návěstidla „stůj“, protože to brzdí také přes ARS. Přepínat ji lze i za běhu relay. V levém horním rohu hry zobrazuje `BisGhost` malý průsvitný text `SDK běží: telemetrie + multiplayer`; vypisuje jen právě běžící části, takže funguje i se samotnou telemetrií. Když je launcher otevřený a nic v něm neběží, stojí tam `SDK připojeno, v launcheru zapni webserver nebo multiplayer`. Jména hráčů se kreslí nad postavou nebo soupravou do vzdálenosti 400 m a podporují českou diakritiku.

Pod tímto textem se hráčům na 8 sekund objevují zprávy o dění v místnosti. O čem relay informuje, se vybírá v launcheru ve skupině **O čem informovat hráče ve hře** (změna platí hned i pro běžící relay) nebo volbou `--notices` se seznamem oddělených čárkou, případně `all` či `none`:

| Druh | Zpráva | Výchozí |
| --- | --- | --- |
| `joins` | připojení a odpojení hráče | ano |
| `admin` | přezdívka nového správce místnosti | ano |
| `crashes` | kteří hráči se srazili nebo kdo narazil | ano |
| `violations` | zásah ARS, překročení rychlosti a jiné postihy | ano |
| `arrivals` | příjezd hráče do konkrétní stanice | ano |
| `messages` | ostatní hlášky, které hra hráči vypsala | ne |

Když správce relay za běhu rozsvítí nebo zhasne tunely, přepne limity ARS, chat přes vysílačku, přímé interakce, nákup vybavení nebo společné cestující, dozví se to hráči vždy, bez ohledu na tenhle výběr.

Zprávy jsou jen informativní, v cizí hře nic nespouštějí. Osobní nápovědy hry (například „nelze“ nebo „chybí vám“) se neposílají.

Ostatním můžeš psát přes vysílačku, v kabině i pěšky. V kabině se podívej na vysílačku a stiskni Enter; nabídka je k dispozici, když od tebe dispečer nic nečeká. Když stojíš tam, kde mu máš zavolat, nebo je zvednuté sluchátko, má přednost on. Pěšky na to je ruční vysílačka: klávesa **F** přepíná svítilnu, vysílačku a prázdnou ruku a s vysílačkou v ruce stačí Enter. Kdo svítilnu nemá, vytáhne vysílačku hned. Vysílačku v ruce vidí i ostatní hráči: má svítící displej, a když píšeš, zvedneš ji k ústům a kontrolka se rozsvítí červeně. Číslem vybereš předvolenou zprávu (třeba prosbu o rozsvícení tunelů, pozvánku na ohňostroj nebo ve které stanici čekáš) nebo „Napsat vlastní zprávu“ do 120 znaků; Enter ji odešle, Esc zavře. Během psaní klávesy soupravu neovládají, ale souprava jede dál. Zpráva se s tvou přezdívkou ukáže na 10 sekund všem v místnosti, i těm, kdo jdou pěšky, a z vysílačky se na začátku a na konci ozve krátké pípnutí. Předvolené zprávy jsou i namluvené. V kabině se zvuk ozývá vždy z vysílačky ve vlaku, pěšky jen z ruční vysílačky, kterou máš zrovna v ruce, nebo z té, kterou drží v ruce hráč poblíž. Kdo ruční vysílačku nemá nebo ji má schovanou, vidí jen text. Vlastní zprávy se jen píší. Hlas je vytvořený počítačem. Další zprávu můžeš poslat za 3 sekundy. Když někdo prosí o rozsvícení nebo zhasnutí tunelů nebo o umytí graffiti, uvidí správce relay jeho přezdívku v launcheru přímo u příslušného ovládání. Chat musí podporovat SDK na relay i u hráčů, políčkem **Chat přes vysílačku** ho lze vypnout i za běhu; ruční vysílačka pak umí jen přímé interakce, a když jsou vypnuté i ty, není k dispozici.

**Přímé interakce vysílačkou** jsou zapnuté, dokud je správce relay v launcheru nevypne. Když pak kterýkoliv hráč z kabiny nebo ruční vysílačkou poprosí o rozsvícení nebo zhasnutí tunelů (číslo **1**) nebo o umytí graffiti (číslo **2**), ozve se nejdřív jeho prosba, potom ji dispečerka potvrdí a teprve pak se to v celé místnosti stane. Všichni se dozví, kdo o to požádal, a políčko **Rozsvítit tunely** v launcheru se přepne také. Dispečerka odpovídá textem i hlasem, který je také vytvořený počítačem. Do 50 metrů od odpalovače ohňostroje v depu Hostivař ho ruční vysílačka v ruce číslem **0** odpálí na dálku; pípne a dál je to úplně stejné jako tlačítkem přímo na něm, takže i se stejnou přestávkou mezi ohňostroji. S vypnutou volbou se po prosbě nejdřív zeptá hra správce místnosti: klávesou **U** ji umožní, klávesou **X** odmítne. Teprve pak se ozve dispečerka, prosbu potvrdí nebo zamítne a po potvrzení se to stane. Když správce do minuty neodpoví, dispečerka ji zamítne. Správci místnosti samotnému vyhoví hned. Prosby zároveň vidí v launcheru ten, kdo má spuštěné relay, a může je tam vyřídit sám. Ohňostroj s vypnutou volbou na dálku odpálit nejde.

**Osobní vybavení z obchodu** je také zapnuté: fix, sprej a ruční vysílačku si každý koupí u prodavačky ve vestibulu stanice Dejvická, kde se prodává i svítilna. Fix stojí 80 Kč, sprej 200 Kč a vysílačka 500 Kč jako svítilna. Koupené věci zůstanou v inventáři hry uložené i pro příště a pro jiné místnosti. Hra sama ukládá i desítky tisíc prázdných přihrádek inventáře, takže má uložená pozice 26 MB a Steam ji kvůli limitu 10 MB odebere z cloudu. SDK proto prázdné přihrádky za běhu odstraní, věci zůstanou a při dalším uložení má soubor zase jen desítky kB. Když volbu vypneš, má je po připojení každý hráč rovnou.

Se zapnutou volbou **Společní cestující** vidí všichni hráči v jedné stanici stejné lidi na stejných místech. Vytváří je hra toho, kdo je ve stanici nejdéle; když odejde nebo se odpojí, převezme je další hráč a lidé zůstanou, kde jsou. Když odejdou všichni, stanice se vyprázdní. Ve stanici je nejvýš 50 čekajících. Komu vlak otevře dveře, toho převezme hra jeho řidiče, takže nikdo nenastoupí do dvou vlaků a nikdo není vidět dvakrát. Jízdenky lze kontrolovat jen u lidí, které řídí tvoje hra. Volba platí jen s vypnutými AI vlaky, protože ty má každá hra jiné; bez nich, a taky se starším SDK na relay, má každý hráč ve stanicích svoje lidi. Kdo má starší SDK než relay, vidí taky jen svoje.

**Místnosti v menu hry.** Když běží launcher a ve hře jsou oba naše mody, je v hlavním menu hry položka **Hra více hráčů** a Start nad ní se jmenuje **Hra jednoho hráče**. Otevře seznam místností, které jdou přes Steam: nikdo nemusí spouštět relay, otevírat porty ani psát adresu. Nahoře jsou vždy čtyři stálé místnosti Ostrý provoz, Klidná směna, Tvrdý náraz a Volná trať, pod nimi místnosti hráčů od nejplnější. U každé vidíš, jestli má heslo, kolik je v ní hráčů a hlavní pravidla. Místnost s jinou verzí SDK je šedá a vybrat nejde. Po výběru zvolíš místo jako obvykle; návratem do hlavního menu místnost opustíš. Ovládá se myší i klávesnicí, **Escape** a pravé tlačítko vedou zpět. Přezdívka je ta ze hry.

Tlačítko **Vytvořit místnost** založí vlastní: název, nepovinné heslo, limit 1 až 35, zaškrtávací pravidla (stejná jako u relay v launcheru) a druhy zpráv, o kterých se hráči dozvědí. Launcher si vyplněné hodnoty pamatuje (heslo zašifrované pro tvůj účet Windows). Zakladatel může hráče vyhazovat i blokovat, správce stálé místnosti jen vyhazovat. Když zakladatel odejde, místnost převezme nejdéle připojený hráč. Zablokovaný účet Steam se nevrátí ani s jinou přezdívkou. Data jdou přes servery Steamu, takže ostatní hráči nevidí tvoji IP adresu, a SDK jim neukazuje tvůj účet Steam. Místnosti potřebují spuštěný Steam. Dokud launcher sám spustil relay nebo je připojený k cizímu, položka v menu není a multiplayer funguje jako dřív.

Relay může mít **název**, **heslo** a nejvyšší počet hráčů 1 až 35; všechno je nepovinné a nastavuje se ve skupině **Multiplayer relay**, u příkazu `mp-relay` volbami `--room-name` a `--max-players` a proměnnou prostředí `BIS_ROOM_PASSWORD` (tu čte i `serve --mp`). Název se ukazuje v uvítání, v textu vlevo nahoře a v titulku výběru místa a času. Heslo se po síti neposílá, klient jen dokáže, že ho zná; launcher si ho ukládá zašifrované pro tvůj účet Windows. Ostatní provoz relay šifrovaný není. Do místnosti s heslem se dostane jen SDK 0.3.95 a novější, starší klient dostane odmítnutí. Bez hesla se připojí i starší SDK.

Tlačítkem **Hráči** v expertním režimu launcheru nebo na kartě hráče na dashboardu jde hráče vyhodit na minutu nebo zablokovat, dokud ho neodblokuješ. Kdo má spuštěné relay, může vyhazovat i blokovat, správce místnosti na cizím relay jen vyhazovat a hráče, kterému relay patří, vyhodit nejde. Práva hlídá relay, ne jen tlačítka. Zablokovaný hráč se nevrátí ani s jinou přezdívkou: relay ho pozná podle náhodného čísla v `mp_secret_id.txt`, které ostatní hráči nevidí. Kdo si ten soubor smaže, dostane číslo nové; proti tomu relay přes TCP ochranu nemá. Hráče se starším SDK pozná jen podle jeho ID, které se s přezdívkou mění. Tlačítka na dashboardu fungují jen na počítači, kde SDK běží.

Instalace `BisGhost`: v ovládacím okně zaškrtni multiplayer ghost a nainstaluj UE4SS. Pak spusť hru, relay a webserver s připojeným klientem.

Značku lze otestovat i bez druhého klienta: spusť hru a nastup do kabiny, potom v repozitáři spusť:

```powershell
$env:PYTHONPATH = "src"
python -m bis_telemetry --source live serve --mp-demo
```

Demo peer se umístí na aktuální trať hráče.

Přivolanou soupravu ostatní hráči uvidí, až když usedneš do její kabiny. V místnosti na to po načtení světa upozorní uvítání uprostřed obrazovky; zmizí za 15 sekund, nebo hned po usednutí. Klávesa **F1** ho v místnosti kdykoli ukáže znovu, i s tím, co platí teď, a dalším stiskem ho zavře. Uvítání také ukáže, jak je místnost nastavená: jestli jezdí AI vlaky a jestli jsou zapnuté kolize souprav, limity ARS, společní cestující a přímé interakce vysílačkou a jestli se osobní vybavení kupuje. Která souprava je aktivní, ukazuje dashboard. Souprava zůstane tvoje, i když z kabiny odejdeš.

Pohyb se vyhodnocuje každý herní snímek. Spojení posílá nový pohyb nejvýše 30× za sekundu, mezi plnými snímky jen změněné hodnoty, a relay nahrazuje čekající pozice čerstvějšími. Vzdáleným hráčům posílá polohu méně často, takže i plná místnost s 35 hráči zůstává plynulá. `BisGhost` používá krátkou rezervu podle intervalu vzorků a zpoždění sítě (35–170 ms) a při krátkém výpadku pohyb dopočítá a zvolní. Skutečná poloha a natočení jednotlivých vozů se čtou zvlášť od souřadnic mapy; měřeným vozům se nepřepisují rozestupy. Větší skok polohy se zobrazí rovnou a krátká ztráta dat nevytváří soupravu znovu.

Každý vůz používá skutečné herní modely vybrané podle třídy a role. Vzory se sestavují po částech a podle vzdálenosti se přidávají detailní díly, světla a čitelné cedule. Světlomety, koncová světla, osvětlení salonu a kabiny, dveře pro cestující i ručně otevírané dveře (boční a čelní dveře kabiny, dveře do salonu a mezi vozy), cíl, číslo pořadí i evidenční číslo se řídí skutečným stavem vozu u jeho hráče. V kopii sedí a stojí stejní cestující jako u jejího hráče a ve stanici do ní nastupují a vystupují z ní; vidět jsou do 70 metrů. Lidé čekající na nástupištích jsou společní, když to místnost má zapnuté, jinak má každá hra vlastní. Kopie nemá AI a bez zapnuté volby ani kolizi. Pokud vzor ještě není načtený, vůz počká na skutečný model. Postava hráče je strojvedoucí v uniformě s vlastní průběžně aktualizovanou polohou. Používá animace ze hry: stojí v klidu, podle skutečné rychlosti jde nebo běží, a když hráč sedí, sedí také. Když hráč vytáhne baterku, drží ji i postava: svítí stejným směrem a stejně jasně, včetně blikání, a její světlo dopadá na okolí i na ostatní postavy. Vidět je do 250 metrů. V kabině sedí na místě strojvedoucího z herního vzoru. Jméno je nad hlavou postavy, u soupravy nad řízeným vozem.

Soupravy ostatních hráčů jsou i slyšet: motory a kola podle rychlosti, zrychlování a brzdění, houkačka, otevírání a zavírání dveří a syknutí vzduchu při zastavení. Slyšíš i hlášení z cizí soupravy, uvnitř naplno a na nástupišti tlumeně, u otevřených dveří víc. Zvuky si bere mod přímo ze hry a mají podobný dosah jako ve hře, jen houkačka se nese dál. Je na čele soupravy a tlačí zvuk před sebou: v tunelu ji před vlakem slyšíš podél trati až na 600 metrů, přes oblouk nebo stanici zhruba na polovinu, venku asi na 160 metrů. S dálkou slábne, ztrácí výšky a přibývá ozvěny tunelu. Za vlakem je mnohem slabší a dutější a brzy zanikne. Houkačku je slyšet jen tehdy, když má novou verzi SDK i hráč, který houká, a relay ji předává. Najednou zní motory nejvýš deseti nejbližších vozů.

S oběma mody a zdrojem `ue4ss` přebírají hráči na stejné mapě herní čas, mimořádné události (uzavřené stanice) a návěstidla od správce místnosti. Tím je první připojený hráč; když odejde, role přejde na nejdéle připojeného ze zbylých, čas běží dál bez skoku a mimořádné události zůstanou. Čas a mimořádné události v herním menu nastavuje jen správce, ostatním se tyto volby uzamknou a menu jim to vysvětlí. Dokud je klient připojený, jmenuje se první tlačítko hlavního menu „Hra více hráčů“ a vede rovnou na výběr lokace, bez nabídky tutoriálu. Nadpis výběru lokace zní „Hra více hráčů: správce“, nebo „Hra více hráčů: hráč“. Čas místnosti běží v relay: když správce hru pozastaví nebo načítá mapu, ostatním běží dál a správcova hra ho po návratu dožene. Je-li správce v místnosti sám, zůstává jeho hra i s pauzou beze změny. Změna událostí se projeví i v rozjeté hře; znovu otevřená stanice se načte, až když od ní hráč odjede. Dashboard ukazuje, kdo je správcem, a u každého připojeného hráče jeho level, zkušenosti a peníze ze hry; hráč se starší verzí SDK má místo nich pomlčku. Otevření a zavření vrat depa, protipovodňových (hermetických) vrat v tunelech, dveří a branek posílá do společného stavu kterýkoliv hráč. Výhybky se nesynchronizují, protože místní AI vlaky mají v každém světě vlastní jízdní cesty. Stav zůstává v relaci pro pozdější příchody; každý klient ho použije na načtené objekty dané mapy.

Návěstidla řídí hra správce i podle souprav ostatních hráčů. Každá hra hlásí, který úsek její souprava obsadila, a ostatní hry si ji zapíšou do vlastní tabulky obsazených úseků: návěstidlo se za ní uzavře, uvolní se, až odjede, a dispečer s jízdní cestou počká, dokud je kolej obsazená. Když dispečer postaví cestu ve hře kteréhokoliv hráče, převezme ji i správce a s ním celá místnost; v jednom obratovém kolejišti nebo v depu se staví vždy jen jedna cesta. Zapnuté AI vlaky ovlivňují návěstidla jen podle světa správce, takže ostatní mohou vidět „stůj“ kvůli soupravě, kterou ve své hře nemají; úplnou shodu dá volba „Vypnout AI vlaky“.

**Dřep.** Při chůzi se dřepne, dokud držíš **levý Ctrl**: pohled klesne, chodíš pomaleji a projdeš pod místy vysokými aspoň metr. Kde není dost místa, postava zůstane v podřepu i po puštění klávesy. V dřepu svítí baterka a funguje sprej i fix, a dřepět tě vidí i ostatní hráči v místnosti. Klávesa funguje i bez multiplayeru, stačí mod BisGhost.

**Výskok z kolejiště.** Když spadneš do kolejí, postav se čelem k nástupišti a vyskoč, postava teď doskočí až nahoru. Vyšší skok platí jen těsně u hrany nástupiště, jinde skáčeš stejně jako dřív. Funguje to i bez multiplayeru.

**Cestující bez hloučků.** Hra posílá všechny příchozí na jedno místo nástupiště, kde se pak tlačí v hloučku. Mod je nechá rozejít se po nástupišti. Funguje to i bez multiplayeru.

**Živá mapa.** Klávesa **M** otevře ve hře stejnou mapu, jakou ukazuje dashboard: trať, stanice, návěstidla, tvoji soupravu, vlaky hry a ostatní hráče i s přezdívkami. Dalším stiskem ji zavřeš. Má průsvitné pozadí, takže za ní vidíš hru. Okno se přizpůsobí obrazovce a zabere většinu její šířky i výšky, nejvýš ale v poměru stran 21:9. Hra se nezastaví, takže s mapou můžeš dál řídit. Když sedíš v kabině nebo jedeš jako cestující, otevře se přiblížená na tvoji soupravu a jede s ní, jinak na místo, kde stojíš. Ovládá se numerickou klávesnicí (se zapnutým Num Lockem): **8**, **4**, **6** a **2** mapu posouvají, **5** ukáže celou mapu a dalším stiskem se vrátí k tobě nebo k soupravě, ve které jedeš, **+** a **−** přibližují a oddalují, **0** a **desetinná čárka** přepínají na předchozí a další soupravu. Totéž co 5 dělá i **Home**. Přibližuje i kolečko myši a **PageUp** s **PageDown**, soupravy přepíná i čárka a tečka. V kabině má hra na numerické 2 druhý stupeň jízdy a na 8 druhý stupeň brzdy; dokud je mapa otevřená, jen posouvají mapu, ostatní klávesy řídí dál. Televize s hrou Vlak při otevřené mapě na klávesy nereaguje. Jméno řeky je napsané podél jejího toku. Vpravo vidíš cíl, stanici, rychlost, povolenou rychlost, dveře a evidenční číslo sledované soupravy a seznam hráčů. Mapa funguje i bez multiplayeru a bez spuštěného webserveru, stačí mod BisGhost. Zavře se sama, když otevřeš menu nebo deník, a při psaní do vysílačky na klávesy nereaguje. Její data vyrábí z `data/prague_metro.json` skript `_analysis/build_map_lua.py`.

**Graffiti.** Při chůzi bereš klávesami **Shift+F** do pravé ruky postupně černý fix, sprej a nic (co sis v místnosti s nákupem vybavení ještě nekoupil, se přeskočí); baterka nebo vysílačka se mezitím přehodí do levé ruky. Fix i sprej postava nejdřív pár vteřin protřepe, pak podržením **pravého tlačítka myši** píšeš na zeď, strop nebo podlahu svoji přezdívku: sprejem velké barevné graffiti ze vzdálenosti do tří metrů, fixem malý černý tag, ale jen hodně zblízka. Sprejování trvá asi pět vteřin, tag dvě; když tlačítko pustíš dřív, zůstane nedokončený, a dokud nezačneš jinde, můžeš v něm pokračovat. Písmo, barvy i ozdoby vychází z přezdívky, takže každý hráč má svoje a pořád stejné. Na soupravy se maluje jen se zapnutými kolizemi souprav; barva drží na voze i za jízdy, zakryje okna a zevnitř je na skle vidět zrcadlově. Novější nápis překryje starší. Fix nebo sprej v ruce, třepání, malování i hotové nápisy vidí a slyší všichni v místnosti, nápisy i hráči, kteří se připojí později. Relay jich drží nejvýš 200, od jednoho hráče 40, nejstarší pak zmizí. Tlačítko „Umýt místnost od graffiti“ v ovládacím okně hostitele smaže všechny naráz. Nápisy kreslí každému jeho SDK do složky `~/.backinservice-sdk/graffiti`; přenáší se jen místo a jméno.

Písma Sedgwick Ave Display, Rubik Wet Paint a Knewave jsou pod licencí SIL Open Font License 1.1, její texty leží u nich v `src/bis_telemetry/fonts`.

Obrázky Dispečinku ve výběru lokace (`src/bis_telemetry/static/menu/dispecink.png` a `dispecink-zamceny.png`) jsou vlastní render projektu z vlastního 3D modelu sálu. Není v nich nic ze hry ani z fotografií.

## Ověření

```powershell
$env:PYTHONPATH = "src"
python -m pytest tests
```

Stejné testy spouští i GitHub Actions (workflow `Testy`) při každém pull requestu a ručně přes **Actions → Testy → Run workflow**. Výsledky zveřejní Test Reporter.

Live zdroj převádí `Speed` z cm/s na km/h koeficientem `0.036`. HUD ukazuje celá čísla, takže při `Speed ≈ 300` je na HUD `10` a v telemetrii `10.8` km/h. `speedLIMIT` už je v km/h. `train.next_speed_limit` je příští povolená rychlost v km/h, která právě bliká na panelu ARS pro další úsek; když nic nebliká, je `null`, a hodnota `0` znamená blikající nulu. Poloha soupravy je v `train.position` z vlastnosti `train_location`. Pro mapu se počítá `world_position` ze spline a `Front Whell Distance` a převádí se na `map_lon` / `map_lat`. Natočení je yaw z `Move_Train_rotator`. JSON dále obsahuje soupravu, ostatní vlaky, HUD, kabinové hodiny, cestující, pořadové číslo a údaje o koleji. Dashboard ukazuje verzi hry a SDK v záhlaví, hodnoty zaokrouhluje na 4 desetinná místa, panely jdou sbalit a v režimu úprav přeskládat. Výchozí vzhled je tmavý, jde přepnout na světlý. Soupravy 81-71 i Ečs se na dashboardu skládají ze stejného bokorysu podle počtu vozů. Mapa označuje linky A, B a C jejich barvami; sytě kreslí části dostupné ve hře, průsvitně zbytek sítě. Umí plynulý zoom, posun a tooltip nad vlakem. Levé a pravé dveře se čtou zvlášť podle posunu křídel. Podklady mapy jsou v `data/prague_metro.json`. Podrobnosti z analýzy jsou v `docs/findings.md`.
