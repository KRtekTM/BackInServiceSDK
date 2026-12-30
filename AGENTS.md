Ve složce "F:\SteamLibrary\steamapps\common\Back in Service" je hra Back in Service.
ghidra by měla být tady někde, kdyby byla potřeba: "I:\AI\rea\third_party".
Lua runtime najdeš tady: "I:\_projects\salamander\build\salamander\Release clean_x64\plugins\extension-runtimes\luaruntime\runtime\lua.exe".
Verze SDK je ve formátu {verze hry}.{verze SDK}, teď 25714832.0.3.259 (SDK 0.3.259, definovaná jako `SDK_VERSION` v `src/bis_telemetry/__init__.py`, odkud se odvozuje `__version__`).
Před každým commitem se navýší minor verze SDK (teď 259, tj. poslední číslo v `SDK_VERSION`) o jedno nahoru — a nová verze se promítne i do `pyproject.toml`, `README.md`, `publish-release.ps1`, `src/bis_telemetry/dashboard.html` a testů.
