# Zjištění z analýzy Back in Service

Tento dokument odděluje pozorování od odhadů. Offsety níže platí jen pro dump z 20. 6. 2025 a nesmí se používat pro živé čtení.

## Pozorování

### Identita hry

- Instalace: `F:\SteamLibrary\steamapps\common\Back in Service\`
- Shipping EXE: `BackInService\Binaries\Win64\BackInService-Win64-Shipping.exe`
- Velikost: 150992896 bajtů
- SHA-256: `2f16ecc3b9426e88c6fa4b51e10048dcb5788d8ada6fd45cbb1156b403252966`
- Poslední zápis souboru: 31. 10. 2026
- PE: x86_64, formát PE32+
- VERSIONINFO: ProductName `Back in Service`, CompanyName `D. Vojta`, FileVersion i ProductVersion `++UE5+Release-5.5-CL-40574608`
- Kontejnery IoStore v `Content\Paks\`: `BackInService-Windows.pak` (24441109), `.ucas` (4935277680), `.utoc` (3632988), `global.ucas`, `global.utoc`

### Nástroje

- REA MCP `rea-agents` 6.10.1 je dostupné.
- Ghidra 12.2 je v `I:\AI\rea\third_party\ghidra_12.2_PUBLIC`. `application.version=12.2`, `analyzeHeadless.bat` je přítomný.
- Při `GHIDRA_INSTALL_DIR=I:\AI\rea\third_party\ghidra_12.2_PUBLIC` a `JAVA_HOME=C:\Program Files\Java\jdk-25.0.4` hlásí `rea doctor` Ghidru jako healthy: verze 12.2, headless, nativní decompiler `win_x86_64`, Java 25.0.4.
- Běžící REA MCP v této relaci stále hlásí Ghidru `not_configured`, protože registrace v `C:\Users\ok\.cursor\mcp.json` nemá `GHIDRA_INSTALL_DIR`. Živé čtení proto proběhlo přes `ReadProcessMemory`, bez dekompilace shipping EXE.
- Shipping EXE importuje mimo jiné `WS2_32.dll` a `WINHTTP.dll`. To samo o sobě nedokládá lokální telemetry API.

### Dump objektů

Ve složce Win64 leží `UUU_ObjectsDump.txt` (33381557 bajtů, 20. 6. 2025). Dump je starší než aktuální binárka, ale jména tříd z něj se v aktuálním `BackInService-Windows.utoc` stále vyskytují:

- `BP_Train_Master_TM_NewOVRDRW_V2`
- `BP_Train_8172`
- `BP_Train_8171_vagon`
- `BP_train_master_BASE`
- `trainOutsideCOMMInterface`
- `Timetable_HUD`
- `StaniceTable`
- `MetroFunkce`
- `GLOBAL_TIME`
- `timetable`
- `WBP_Speed`

Stejná jména v `.pak` jako prostý text nalezena nebyla. Shipping EXE tato Blueprint jména jako ASCII/UTF-16 také neobsahuje.

### Telemetrie v Blueprint vlastnostech

Z dumpů tříd, instance properties:

`BP_Train_Master_TM_NewOVRDRW_V2_C` (dědí z `BP_train_master_BASE_C` / Pawn):

| Vlastnost | Typ v dumpu | Offset v dumpu 2025-06-20 |
| --- | --- | --- |
| `Speed` | Double | `0xa40` |
| `is Brake?` | Bool | `0xae9` |
| `isReverse?` | Bool | `0xaf9` |
| `Max Speed` | Double | `0xb40` |
| `isPossess?` | Bool | `0xbe4` |
| `is Door Open?` | Bool | `0xc03` |
| `IsRightDoorOpen?` | Bool | `0xcf9` |
| `IsLeftDoorOpen?` | Bool | `0xcfa` |
| `current_speed` | Double | `0xd18` |
| `evidencni_cislo` | Name | `0xd84` |
| `Speedometer` | Double | `0xd98` |
| `thrust_state` | Int | `0xdd8` |
| `Destinace` | Text | `0xe10` |
| `CabinON?` | Bool | `0x1131` |
| `brake_pressure` | Double | `0x1148` |
| `speedLIMIT` | Double | `0x11c8` |
| `ARSspeedOK` | Bool | `0x11da` |
| `ARSwarning` | Bool | `0x11db` |
| `StaniceID` | Name | `0x1250` |
| `smer1` | Bool | `0x1258` |
| `Konecna1` | Name | `0x125c` |
| `Konecna2` | Name | `0x1264` |
| `LastStanice` | Name | `0x1298` |
| `pocet_vagonu` | Int | `0x1318` |
| `CamshaftStepping_step` | Int | `0x14b8` |
| `pneumaticka_brzda` | Double | `0x14c8` |
| `Service Ride` | Bool | `0x1675` |
| `parking brake on?` | Bool | `0x16ec` |
| `trakcni_napeti` | Double | `0x16f0` |
| `hlavni_potrubi` | Double | `0x1798` |

`BP_Train_8172_C` má stejná jména, jiné dump offsety, například `Speed` na `0xa90`. `BP_Train_8171_vagon_C` má `Speed` na `0x768`. Proto se čte podle jména vlastnosti, ne podle offsetu.

`timetable_C`:

- `starting_station`, `smer1`, `konecna_current`
- mapy `prijezdyKEYS`, `odjezdyKEYS`, `zpozdeni`
- `prijezd_time`, `odjezd_time` jako Timespan
- `stanice_name`, `Body`

`GLOBAL_TIME_C`:

- `Current Time` Timespan na dump offsetu `0x2d0`
- `isMetroOpen?` Bool na dump offsetu `0x2db`

Rozhraní `trainOutsideCOMMInterface` má funkce `getEVC`, `getMyVagons`, `isServiceRide?`, `isZpatecka?`, `spawnOptions`.

Stanice jsou v datech `/Game/GEN3/MAP/data/StaniceTable`. Obsah tabulky je v komprimovaném IoStore a z aktuálního TOC se nenačetl jako čitelný seznam.

### Živé čtení 24. 12. 2026

Hra běžela: `BackInService-Win64-Shipping.exe` PID 45140. UE4SS v procesu načtené nebylo. Čtení šlo přes `OpenProcess` + `ReadProcessMemory`.

FNamePool shipping modulu: metadata `0x7ff72f5b6948`, `CurrentBlock=27`, `Cursor=124294`. Hlavička FNameEntry: `bIsWide` bit 0, délka `header>>6`. ComparisonIndex `(block<<16)|(byte_offset>>1)` ověřeno jménem `None` na indexu 0.

UObject layout použitý při čtení: vtable `+0x00`, flags `+0x08`, `ClassPrivate` `+0x10`, `NamePrivate` `+0x18`, `Outer` `+0x20`.

Živé offsety z `UClass` / `FField` (`Next` na `+0x18`, jméno na `+0x20`, `Offset_Internal` na `+0x44`) se liší od dumpu 2025. Pro `BP_Train_8171_C` v této relaci:

| Vlastnost | Živý offset |
| --- | --- |
| `Speed` | `0xae8` |
| `is Brake?` | `0xb91` |
| `Max Speed` | `0xbe8` |
| `isPossess?` | `0xc8c` |
| `is Door Open?` | `0xcab` |
| `IsRightDoorOpen?` | `0xda1` |
| `IsLeftDoorOpen?` | `0xda2` |
| `current_speed` | `0xdc0` |
| `evidencni_cislo` | `0xe2c` |
| `Speedometer` | `0xe40` |
| `Destinace` | `0xeb8` |
| `Vagons` | `0xef8` |
| `AbsoluteSpeed` | `0x11b0` |
| `CabinON?` | `0x11d9` |
| `brake_pressure` | `0x11f0` |
| `speedLIMIT` | `0x1270` |
| `StaniceID` | `0x12f8` |
| `smer1` | `0x1300` |
| `konecna1` | `0x1304` |
| `konecna2` | `0x130c` |
| `timetable` | `0x1320` |
| `HUDtrain` | `0x1328` |
| `LastStanice` | `0x1340` |
| `pocet_vagonu` | `0x13c0` |
| `parking brake on?` | `0x179c` |
| `trakcni_napeti` | `0x17a0` |

Hráčská přezdívka je ve hře `NameProperty` `playerController_C.player_name`. Stejná hodnota se ukládá jako `MetroStatsSave.playerNameS`. V uložené pozici `first.sav` z 24. 12. 2026 je `Ondra`. Profilové UI ji převádí přes `get_player_name`. Steam `GetPersonaName` je jiná identita a jako herní přezdívka se nepoužívá.

`playerController_C` instance `playerController_C_2147481870`. `AcknowledgedPawn` na živém offsetu `0x350` ukazoval na `BP_Train_8171_C_2147476190`. Na této kabině:

- `isPossess?` = 1, `CabinON?` = 1
- `Speed` = 0.0, `Speedometer` = 0.0, `current_speed` = 0.0, `AbsoluteSpeed` = 0.0
- `speedLIMIT` = 20.0
- `brake_pressure` = 100.0
- `parking brake on?` = 1
- `is Door Open?` = 0, levé i pravé dveře 0
- `Destinace` = `Dejvická`
- `evidencni_cislo` FName = `4518.692434`
- `konecna1` = `13`, `konecna2` = `2`, `smer1` = 1
- `pocet_vagonu` = 4
- `StaniceID` = `None`, `LastStanice` = `None`
- `timetable` ukazatel = 0
- `trakcni_napeti` = 1.0
- `Vagons` má 4 prvky: dva `BP_Train_8171_vagon_C` a dvě kabiny `BP_Train_8171_C`

Druhá kabina stejné soupravy `BP_Train_8171_C_2147476110` měla `isPossess?` = 0, `CabinON?` = 0, `speedLIMIT` = 80.0, `Destinace` = `Dejvická`, stejné `evidencni_cislo` a stejné konečné.

`HUDtrain_C` TextBlock `Speed` ukazoval `0`, `Limit` ukazoval `(20)`, `stanice_name` ukazoval `name`, `passengers` ukazoval `0`. TextRender `Poradove_cislo` ukazoval `42`.

`GLOBAL_TIME_C` `Current Time` odpovídalo `23:18:38`, `isMetroOpen?` = 1. Dump offsety hodin `0x2d0` / `0x2db` v této relaci seděly. `mainHUD_C` TextBlock `Time` ukazoval `00:00:00`.

Ve FNamePool této relace bylo `BP_Train_8171_C` a `BP_Train_Master_TM_NewOVRDRW_V2_C`. `BP_Train_8172_C` v poolu nebylo. Šest nalezených `BP_Train_Master_TM_NewOVRDRW_V2_C` instancí řídil `AIController`; jejich `Destinace` bylo `SKALKA` nebo `Dejvická`, `pocet_vagonu` = 3, `Speed` = 0.

Instance `timetable_C` se nenašla. `playerController_C.timetable_UI` bylo 0. `WidgetComponent.Widget` na `timetable_cabin_widget` bylo 0.

Při jízdě HUD `Speed` ukazoval `8`/`9`/`10`, zatímco vlastnost `Speed` byla přibližně `238`/`274`/`301`. `floor(Speed * 0.036)` sedělo s HUD. `speedLIMIT` zůstalo v km/h: HUD `(20)` při limitu 20 a `(40)` při limitu 40. `Speedometer` je zlomek jehly, ne km/h. `Pawn Max Speed` = 2400 odpovídá 86.4 km/h. AI kabina se `Speed` = 1600 měla `current_speed` = 1600 a `Positive Speed` = 1600. Řízená kabina měla `Pawn Max Speed` = 2400. Nesezené kabiny měly `Max Speed` = 0 a `AI Max Speed` = 2500; jejich `Pawn Max Speed` bylo 4800, 9600 nebo 19200.

Blikající rychlost na panelu ARS spouští `Predvest Start Speed Blinking(speed to blink)`, volané i z `BP_speed_changer_C` u trati. Uloží rychlost v km/h do `last_blink_speed` a rozběhne časovou osu `ARS_blinking`. Stejná rychlost jako `speedLIMIT` blikat nezačne. `speedLimitChange` a `stop ARS blink` osu zastaví, ale `last_blink_speed` si hodnotu nechá, takže platí jen při `ARS_blinking:IsPlaying()`. Panel má lampy 0, 20, 40, 60 a 80, nula tedy také bliká. V paměti drží stav nejnižší bit `FTimeline.PlayingStateTracker` (bajt 2 struktury `TheTimeline`); příznak `bPlaying` v bajtu 1 zůstává nenastavený. Ověřeno na 81-71 i Ečs v buildu `25714832`.

`train_location` se při jízdě měnilo. `RootComponent.RelativeLocation` zůstalo `(-304791.42, 874290.48, 9690.53)` i po přesunu vlaku, proto se jako živá poloha nepoužívá. `New Rotation` bylo `(0, 0, 0)`. `Move_Train_rotator` mělo yaw `71.57`.

Na soupravě hráče vozy a řízená kabina měly `train_location` ve stejném okolí, například kabina `(76806, 46625)` a vůz `(78198, 44683)`. Druhá kabina stejné soupravy měla `(-81000, -40791)`. Stejný vzor byl u AI soupravy `3643.452317`: jedna kabina seděla k vozům, druhá měla opačná znaménka XY. Telemetrie proto u kabiny XY otočí, pokud je po otočení blíž k vozům.

HUD `stanice_name` ukazovalo `SKALKA`, `passengers` `9`, `Limit` `(40)`. `Poradove_cislo` TextRender ukazovalo `42`. Kabinový LCD `CustomTimeCacheHour/Minute/Second` ukazoval herní čas kabiny. Instance `timetable_C` se v této relaci stále nenašla; `train.timetable` bylo 0.

Na `Rint_NAI_station_C` je `Station ID` FName a světová poloha `RootComponent.RelativeLocation`. Nalezené ID: `2`, `3`, `4`, `5`, `6`, `7`, `8`, `9`, `10`, `11`, `12`, `13`, `80`. Hráč stál na Skalce, HUD `SKALKA`, `StaniceID` `2`, svět stanice `(-365789.63, 806679.70)`. ID `13` leželo u `(123845.40, -143703.55)` a na kabině bylo `konecna1=13`, `Destinace=Dejvická`. Ve složkách cooked mapy jsou stanice `DEJV`, `HRAD`, `MALO`, `STARO`, `MUSTEK`, `MUZEUM`, `NAM_MIRU`, `JZP`, `FLORA`, `ZELIVSKEHO`, `STRASNICKA`, `SKALKA`.

`koleje1_C` spline body jsou lokální vůči actor root. `RouteSpline_*` má stejnou třídu `koleje1_C`, root kolem nuly a body už ve světových souřadnicích. `Front Whell Distance` na řízené kabině bylo `14818.53` při délce spline `160407.56`. Interpolace spline `koleje1_C_39` v této vzdálenosti a převod yaw `-92.42` daly svět `(-365784.24, 807628.14)`, tedy vedle stanice Skalka. Stejný postup u vlaku se `StaniceID=9` dal svět poblíž centroidu stanice `9`.

Veřejné souřadnice stanic a linek pražského metra a Vltavy jsou v `data/prague_metro.json` (OpenStreetMap, ODbL; stanice a linky přes Metroteca, Vltava z Nominatim/OSM). Similarity transform ze herního XY (s převráceným Y) na pražské metry seděl na 12 stanicích ID `2`–`13` s průměrnou odchylkou asi 50 m.

`GeneralProjectSettings.ProjectVersion` na běžící hře bylo `0.0.0.0`, `ProjectName` `Back in Service`, `CompanyName` `D. Vojta`. Instalace odpovídá Steam AppID `3331320`, veřejný build `25714832` z 4. 10. 2026. Projekt proto původně nesl stejné číslo `25714832`; později se verze SDK převedla na formát `{verze hry}.{verze SDK}` (`25714832.0.2.17`).

Na řízené kabině `BP_Train_8171_C` bylo `is Door Open?` = 0 a `isOpen?` na všech aktorech dveří = 0, zatímco `IsLeftDoorOpen?` = 1 a `IsRightDoorOpen?` = 0. Křídla levých dveří (`doors_leve`, třída `8171_dBP_Door_Double_LEVE1_C`) byla posunutá asi o 67 cm od `doorLeft_default_loc` / `doorRight_default_loc`. Pravá křídla seděla na výchozí poloze. Stav dveří se proto bere z posunu křídel, ne z `is Door Open?`.

Souprava hráče `BP_Train_8171_C` je typ 81-71: dvě kabiny a vozy `BP_Train_8171_vagon_C`. Soupravy `BP_Train_Master_TM_NewOVRDRW_V2_C` mají na aktoru `SM_FlagECS_Blueprint` a `ECS_vyzbroj_part` a v `Vagons` jen instance stejné třídy, takže jde o Ečs. Hra v této buildě nabízí tyto dvě soupravy.

Pořadí v poli `Vagons` neodpovídá pořadí vozů v soupravě. U třívozové 81-71 hráče bylo `[prostřední vůz, řízená kabina, zadní kabina]`. Skutečné pořadí dává `CalibrationDistanceToLoco` na každém voze: vzdálenost od vedoucího vozu po koleji v cm (`0`, `-2050`, `-4100`, na opačně vedené koleji kladné hodnoty). `vagon_index` bylo u všech vozů `0`.

## Odhad

- Hra nemá veřejné telemetry SDK; lokální hardware se musí napojit přes čtení herního stavu.
- Síťové importy shipping EXE odpovídají běžnému Unreal/Steam/EOS runtime, ne zdokumentovanému telemetry endpointu.
- Pro živé čtení je vhodné UE4SS: najde Blueprint instance a přečte vlastnosti podle jména i po změně layoutu.
- `isPossess?` pomůže vybrat kabinu, kterou hráč právě řídí.
- Identifikátory stanic (`StaniceID`, klíče jízdního řádu) je potřeba číst živě z objektů vlaku a `timetable_C`. HUD umí ukázat jméno stanice i když je `StaniceID` prázdné.
- Mapování ID `2=Skalka` … `13=Dejvická` vychází z pořadí stanic linky A, HUD Skalka u ID 2, konečné 13/Dejvická a shody světových poloh s pražskými souřadnicemi. ID `80` leží světově u Dejvické; HUD jméno pro toto ID v této relaci nebylo.
- `StaniceID` na jedoucím vlaku nemusí být nejbližší stanice: vlak s ID `13` a rychlostí kolem 62 km/h měl světovou polohu blíž Hradčanské.
- Živá jména konečných na `BP_Train_8171_C` jsou `konecna1` a `konecna2`, ne dump zápis `Konecna1` / `Konecna2`.

## Zvolená architektura

1. UE4SS Lua mod `BisTelemetry` zapisuje JSON.
2. Python most čte soubor, nebo mock, a poskytuje HTTP/UDP.
3. Hardware čte `GET /telemetry`.
