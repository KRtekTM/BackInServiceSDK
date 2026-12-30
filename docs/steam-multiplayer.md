# Multiplayer přes Steam: co je ověřené

Zkoušeno 28. 12. 2026 na jednom počítači s hrou build 25714832. Modul je `src/bis_telemetry/steam_transport.py`, zkouška naživo `_analysis/live_steam_probe.py`. Dnešní relay (adresa a port) se nemění.

## Knihovna

SDK načítá `steam_api64.dll` z nainstalované hry (verze 8.97.99.70). Používá rozhraní SteamMatchMaking009, SteamNetworkingSockets012, SteamNetworkingUtils004, SteamUser023 a STEAMAPPS_INTERFACE_VERSION008.

Knihovna sama vypisuje na chybový výstup Steam ID hráče. Tenhle výstup se nesmí ukládat do logů.

## Místnosti

- Naše místnosti mají klíč `bis_community_sdk` = `room.v1` a podle něj se hledají. Místnosti autorů hry ho mít nebudou.
- Nová místnost byla v seznamu asi za 1 sekundu. Po uzavření nebo odchodu zmizela.
- Soukromou nebo uzavřenou místnost seznam nevrací.
- Do údajů místnosti patří jen to, že má heslo. Heslo samotné nikdy.

## Spojení

- Přístup k síti Valve byl připravený za 3,4 s.
- Spojení sám se sebou jde jen pamětí počítače. Rychlost a zpoždění přes síť Valve tedy změřené nejsou.
- Výchozí limity na jedno spojení: 262 144 B/s odesílání, 524 288 B fronta i největší zpráva, paket 1 300 B.

## Hra a launcher pod stejným číslem

| Situace | Výsledek |
| --- | --- |
| Náš proces je přihlášený, hra se spustí přes Steam | Steam ji odmítne, AppError_16 |
| Náš proces je přihlášený, hra se spustí z exe | Běží, ale bez přihlášení ke Steamu |
| Totéž a exe dostane `SteamAppId` a `SteamGameId` | Běží, přihlásí se ke Steamu, má i překryv |
| Hra běží ze Steamu, náš proces se přidá a skončí | Hra běží dál a Steam ji vede jako spuštěnou |
| Hra skončí, náš proces běží dál | Steam hru vede jako spuštěnou, dokud neskončí i náš proces |

Odhlášení (`SteamAPI_Shutdown`) nestačí. Steam uvolní hru až 2 až 3 sekundy po konci celého procesu. Přihlášení proto patří do samostatného pomocného procesu, ne přímo do launcheru.
