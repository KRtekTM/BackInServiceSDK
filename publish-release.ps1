[CmdletBinding()]
param(
    [string]$OutputDirectory = "release",
    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Wait-BeforeWindowCloses {
    # A window opened for this script from Explorer closes at its end, with the message in it.
    try {
        $self = Get-CimInstance Win32_Process -Filter "ProcessId = $PID"
        $parent = Get-Process -Id $self.ParentProcessId -ErrorAction Stop
        if ($parent.ProcessName -eq "explorer" -and $self.CommandLine -like "*publish-release.ps1*") {
            Read-Host "Stiskni Enter a okno se zavře" | Out-Null
        }
    } catch {
        Write-Verbose "Okno nečeká: $_"
    }
}

function Move-Whole([System.IO.FileSystemInfo]$Item, [string]$Directory) {
    # Not Move-Item: in PowerShell 7 it copies a folder it cannot rename and
    # leaves it half moved when a file inside is in use.
    $target = Join-Path $Directory $Item.Name
    if ($Item.PSIsContainer) {
        [System.IO.Directory]::Move($Item.FullName, $target)
    } else {
        [System.IO.File]::Move($Item.FullName, $target)
    }
}

# Python from python.org that comes with the SDK. It needs Tkinter, which the
# smaller "embeddable" package does not have. Kept outside the repository.
$pythonVersion = "3.15.3"
$pythonUrl = "https://www.python.org/ftp/python/$pythonVersion/python-$pythonVersion-amd64.zip"
$pythonSha256 = "dbc2e800084e725942726e67cc8d9e65574b3c8287f3f09bb89429a8ac284307"

function Get-PythonArchive {
    $cache = Join-Path ([System.IO.Path]::GetTempPath()) "BackInServiceSDK-build"
    $archive = Join-Path $cache "python-$pythonVersion-amd64.zip"
    if (-not (Test-Path -LiteralPath $archive) -or (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ine $pythonSha256) {
        New-Item -ItemType Directory -Path $cache -Force | Out-Null
        Write-Host "Stahuji Python $pythonVersion z python.org"
        $progress = $ProgressPreference
        $ProgressPreference = "SilentlyContinue"
        Invoke-WebRequest -Uri $pythonUrl -OutFile $archive -UseBasicParsing
        $ProgressPreference = $progress
    }
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ine $pythonSha256) {
        Remove-Item -LiteralPath $archive -Force
        throw "Stažený Python nemá očekávaný kontrolní součet."
    }
    return $archive
}

function Add-Python([string]$Destination) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead((Get-PythonArchive))
    try {
        foreach ($entry in $archive.Entries) {
            $name = $entry.FullName.Replace("\", "/")
            # Only what the SDK runs: no tests, no pip, no editor and nothing for building.
            if ($name -notmatch '^(DLLs|Lib|tcl)/|^(python|pythonw)\.exe$|^python3\d*\.dll$|^vcruntime140(_1)?\.dll$|^LICENSE\.txt$' -or
                $name -match '^Lib/(test|idlelib|ensurepip|turtledemo|site-packages|venv|pydoc_data|profiling)/|/__pycache__/|/tests?/|_test[a-z_]*\.pyd$|\.(pdb|lib|bat)$|/$' -or
                $name -match '(^|/)\.\.(/|$)') {
                continue
            }
            $target = Join-Path $Destination $name
            New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target)
        }
    } finally {
        $archive.Dispose()
    }
    foreach ($needed in @("python.exe", "pythonw.exe", "DLLs/_tkinter.pyd", "DLLs/_ssl.pyd", "Lib/tkinter/__init__.py", "LICENSE.txt")) {
        if (-not (Test-Path -LiteralPath (Join-Path $Destination $needed) -PathType Leaf)) {
            throw "V Pythonu pro SDK chybí $needed."
        }
    }
    # With this file Python ignores PYTHONHOME and PYTHONPATH, which other programs may have set.
    $short = ($pythonVersion -split "\.")[0..1] -join ""
    [System.IO.File]::WriteAllText((Join-Path $Destination "python$short._pth"), "Lib`nDLLs`n")
    [System.IO.File]::WriteAllText((Join-Path $Destination "version.txt"), $pythonVersion)
}

function Add-Starter([string]$Destination) {
    # The compiler that is a part of Windows, so nothing has to be installed.
    $compiler = Join-Path $env:SystemRoot "Microsoft.NET\Framework64\v4.0.30319\csc.exe"
    $version = [regex]::Match([System.IO.File]::ReadAllText((Join-Path $PSScriptRoot "src/bis_telemetry/__init__.py")), 'SDK_VERSION = "([0-9.]+)"').Groups[1].Value
    if (-not $version) {
        throw "V __init__.py chybí SDK_VERSION."
    }
    $about = Join-Path $Destination "about.cs"
    [System.IO.File]::WriteAllText($about, @"
using System.Reflection;
[assembly: AssemblyTitle("Back in Service SDK")]
[assembly: AssemblyProduct("Back in Service SDK")]
[assembly: AssemblyVersion("$version")]
[assembly: AssemblyFileVersion("$version")]
"@)
    & $compiler /nologo /target:winexe /platform:x64 /optimize+ /codepage:65001 "/win32icon:$(Join-Path $PSScriptRoot 'misc/bis-sdk.ico')" "/out:$(Join-Path $Destination 'BackInServiceSDK.exe')" (Join-Path $PSScriptRoot "src/starter/BackInServiceSDK.cs") $about | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw "Spouštěcí program se nepodařilo sestavit."
    }
    Remove-Item -LiteralPath $about
}

trap {
    Write-Host "Release se nepodařilo vytvořit: $_" -ForegroundColor Red
    Wait-BeforeWindowCloses
    break
}

$repoRoot = [System.IO.Path]::GetFullPath($PSScriptRoot)
$repoComparison = $repoRoot.TrimEnd([char[]]@("\", "/"))
$separator = [System.IO.Path]::DirectorySeparatorChar
$defaultOutput = [System.IO.Path]::GetFullPath((Join-Path $repoRoot "release"))
$requestedOutput = if ([System.IO.Path]::IsPathRooted($OutputDirectory)) {
    $OutputDirectory
} else {
    Join-Path $repoRoot $OutputDirectory
}
$releasePath = [System.IO.Path]::GetFullPath($requestedOutput)
$releaseComparison = $releasePath.TrimEnd([char[]]@("\", "/"))

if ($releaseComparison.Equals($repoComparison, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Výstup nesmí být kořen repozitáře. Použij složku release."
}

$repoPrefix = $repoComparison + $separator
$defaultComparison = $defaultOutput.TrimEnd([char[]]@("\", "/"))
$isDefaultOutput = $releaseComparison.Equals($defaultComparison, [System.StringComparison]::OrdinalIgnoreCase)
$outputInsideRepo = $releaseComparison.StartsWith($repoPrefix, [System.StringComparison]::OrdinalIgnoreCase)
if ($outputInsideRepo -and -not $releaseComparison.Equals($defaultComparison, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Výstup uvnitř repozitáře smí být pouze jeho složka release."
}

$releasePrefix = $releaseComparison + $separator
if ($repoComparison.StartsWith($releasePrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Výstup nesmí obsahovat ani nahradit kořen repozitáře."
}

$existingOutput = Test-Path -LiteralPath $releasePath
if ($existingOutput) {
    $existingItem = Get-Item -LiteralPath $releasePath -Force
    if (-not $existingItem.PSIsContainer) {
        throw "Cílová cesta už existuje a není složka: $releasePath"
    }
    if (($existingItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Cílová složka je odkaz (reparse point); odmítám ji nahradit: $releasePath"
    }
    if (-not $Force -and -not $isDefaultOutput) {
        throw "Cílová složka už existuje: $releasePath. Výchozí složka release se aktualizuje automaticky; pro přepsání vlastní cesty použij -Force."
    }
}

$requiredFiles = @(
    "src/starter/BackInServiceSDK.cs",
    "misc/bis-sdk.ico",
    "misc/release-readme.md",
    "data/prague_metro.json",
    "src/start.pyw",
    "src/bis_telemetry/__init__.py",
    "src/bis_telemetry/__main__.py",
    "src/bis_telemetry/dashboard.html",
    "src/bis_telemetry/permanent_rooms.json",
    "src/bis_telemetry/locales/cs.json",
    "src/bis_telemetry/locales/en.json",
    "src/bis_telemetry/locales/de.json",
    "src/bis_telemetry/locales/ru.json",
    "src/bis_telemetry/locales/uk.json",
    "src/bis_telemetry/static/trains/81-71.svg",
    "src/bis_telemetry/static/spray/can.png",
    "src/bis_telemetry/static/spray/hiss.wav",
    "src/bis_telemetry/static/handset/handset.png",
    "src/bis_telemetry/static/handset/screen.png",
    "src/bis_telemetry/static/handset/screen_brno.png",
    "src/bis_telemetry/static/spray/shake.wav",
    "src/bis_telemetry/static/menu/dispecink.png",
    "src/bis_telemetry/static/menu/dispecink-zamceny.png",
    "src/bis_telemetry/static/vlak/tiles.png",
    "src/bis_telemetry/static/vlak/glass.png",
    "src/bis_telemetry/static/vlak/snow.png",
    "src/bis_telemetry/fonts/Knewave-Regular.ttf",
    "src/bis_telemetry/static/mushroom/mushroom.png",
    "src/bis_telemetry/static/fireworks/show1.wav",
    "src/bis_telemetry/static/voice/offer1.wav",
    "src/bis_telemetry/static/radio/thanks.wav",
    "src/bis_telemetry/static/brno/dily.lua",
    "src/bis_telemetry/static/brno/lehce.lua",
    "src/bis_telemetry/static/brno/lehce/dily.lua",
    "src/bis_telemetry/static/brno/lehce/stiny.lua",
    "src/bis_telemetry/static/brno/LICENCE.md",
    "src/bis_telemetry/extra.py",
    "ue4ss/BisTelemetry/enabled.txt",
    "ue4ss/BisTelemetry/Scripts/main.lua",
    "ue4ss/BisGhost/enabled.txt",
    "ue4ss/BisGhost/Scripts/main.lua",
    "ue4ss/BisGhost/Scripts/ghost_text_cs.lua"
)
foreach ($relativePath in $requiredFiles) {
    $sourcePath = Join-Path $repoRoot $relativePath
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
        throw "Chybí povinný runtime soubor: $sourcePath"
    }
}

$outputParent = Split-Path -Parent $releasePath
if (-not (Test-Path -LiteralPath $outputParent -PathType Container)) {
    New-Item -ItemType Directory -Path $outputParent -Force | Out-Null
}

$runId = [guid]::NewGuid().ToString("N")
$releaseName = Split-Path -Leaf $releasePath
$stagePath = Join-Path $outputParent (".{0}.staging-{1}" -f $releaseName, $runId)
$backupPath = Join-Path $outputParent (".{0}.previous-{1}" -f $releaseName, $runId)

try {
    New-Item -ItemType Directory -Path $stagePath | Out-Null

    Add-Starter $stagePath
    $iconDestination = Join-Path $stagePath "misc"
    New-Item -ItemType Directory -Path $iconDestination | Out-Null
    Copy-Item -LiteralPath (Join-Path $repoRoot "misc/bis-sdk.ico") -Destination $iconDestination
    $mapDestination = Join-Path $stagePath "data"
    New-Item -ItemType Directory -Path $mapDestination | Out-Null
    Copy-Item -LiteralPath (Join-Path $repoRoot "data/prague_metro.json") -Destination $mapDestination

    # Ship runtime Python modules and declared package assets, never __pycache__ or .pyc files.
    $packageSource = Join-Path $repoRoot "src/bis_telemetry"
    $packageFullPath = [System.IO.Path]::GetFullPath($packageSource)
    $packagePrefix = $packageFullPath.TrimEnd([char[]]@("\", "/")) + $separator
    $packageFiles = @(
        Get-ChildItem -LiteralPath $packageSource -File -Recurse -Force |
            Where-Object {
                $relative = $_.FullName.Substring($packagePrefix.Length).Replace("\", "/")
                if (($relative -split "/") -contains "__pycache__") {
                    return $false
                }
                if ($_.Extension -ieq ".py") {
                    return $true
                }
                return $relative -ieq "dashboard.html" -or
                    $relative -ieq "permanent_rooms.json" -or
                    $relative.StartsWith("locales/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/trains/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/spray/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/handset/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/mushroom/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/vlak/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/fireworks/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/voice/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/radio/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/depot/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/menu/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/dispatch/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("fonts/", [System.StringComparison]::OrdinalIgnoreCase)
            }
    )
    $packageRelativePaths = @(
        $packageFiles | ForEach-Object {
            $_.FullName.Substring($packagePrefix.Length).Replace("\", "/")
        }
    )
    foreach ($requiredPackagePath in @("__init__.py", "__main__.py", "dashboard.html", "permanent_rooms.json", "locales/cs.json", "locales/en.json", "locales/de.json", "locales/ru.json", "locales/uk.json", "static/menu/dispecink.png", "static/dispatch/hall.bin", "static/trains/81-71.svg", "static/spray/can.png", "static/handset/handset.png", "static/handset/screen.png", "static/spray/hiss.wav", "static/spray/shake.wav", "static/mushroom/mushroom.png", "static/vlak/tiles.png", "static/vlak/glass.png", "static/vlak/snow.png", "static/fireworks/show1.wav", "static/voice/offer1.wav", "static/radio/thanks.wav", "fonts/Knewave-Regular.ttf")) {
        if ($packageRelativePaths -notcontains $requiredPackagePath) {
            throw "Chybí povinný runtime soubor balíčku: $requiredPackagePath"
        }
    }

    foreach ($file in $packageFiles) {
        $relative = $file.FullName.Substring($packagePrefix.Length)
        $destination = Join-Path (Join-Path $stagePath "src/bis_telemetry") $relative
        $destinationParent = Split-Path -Parent $destination
        if (-not (Test-Path -LiteralPath $destinationParent -PathType Container)) {
            New-Item -ItemType Directory -Path $destinationParent -Force | Out-Null
        }
        Copy-Item -LiteralPath $file.FullName -Destination $destination
    }

    Copy-Item -LiteralPath (Join-Path $repoRoot "src/start.pyw") -Destination (Join-Path $stagePath "src")
    Add-Python (Join-Path $stagePath "runtime")

    # The many large pictures and sounds are one file in the release, see extra.py. The Python of the release packs them.
    & (Join-Path $stagePath "runtime/python.exe") -B -c "import sys; from pathlib import Path; sys.path.insert(0, sys.argv[1] + '/src'); from bis_telemetry import extra; extra.pack(Path(sys.argv[2]), Path(sys.argv[1]))" $stagePath (Join-Path $packageSource "static/brno")
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $stagePath "extra.pack") -PathType Leaf)) {
        throw "Obrázky a zvuky se nepodařilo zabalit."
    }

    # UE4SS itself is downloaded by the app; only our two installable mods belong here.
    foreach ($modName in @("BisTelemetry", "BisGhost")) {
        $modSource = Join-Path $repoRoot ("ue4ss\{0}" -f $modName)
        $modFullPath = [System.IO.Path]::GetFullPath($modSource)
        $modPrefix = $modFullPath.TrimEnd([char[]]@("\", "/")) + $separator
        $modFiles = @(
            Get-ChildItem -LiteralPath $modSource -File -Recurse -Force |
                Where-Object {
                    $relative = $_.FullName.Substring($modPrefix.Length).Replace("\", "/")
                    return $_.Name -ieq "enabled.txt" -or $_.Extension -ieq ".lua"
                }
        )
        $modRelativePaths = @(
            $modFiles | ForEach-Object {
                $_.FullName.Substring($modPrefix.Length).Replace("\", "/")
            }
        )
        foreach ($requiredModPath in @("enabled.txt", "Scripts/main.lua")) {
            if ($modRelativePaths -notcontains $requiredModPath) {
                throw "Mod $modName nemá povinný soubor $requiredModPath."
            }
        }

        foreach ($file in $modFiles) {
            $relative = $file.FullName.Substring($modPrefix.Length)
            $destination = Join-Path (Join-Path $stagePath ("ue4ss\{0}" -f $modName)) $relative
            $destinationParent = Split-Path -Parent $destination
            if (-not (Test-Path -LiteralPath $destinationParent -PathType Container)) {
                New-Item -ItemType Directory -Path $destinationParent -Force | Out-Null
            }
            Copy-Item -LiteralPath $file.FullName -Destination $destination
        }
    }

    $releaseReadme = @'
# Back in Service komunitní rozšíření a SDK 25714832.0.4.366

English, Deutsch, Русский, Українська: níže / below / unten / ниже / нижче

Neoficiální komunitní projekt – není spojený s vývojářem ani vydavatelem hry a není jím schválený.

## Požadavky

- Windows 10/11.
- Microsoft Visual C++ (x64) pro UE4SS. Většinou už ho v počítači máš; když chybí, launcher to napíše a nabídne stažení od Microsoftu.
- Internetové připojení při první instalaci. Stahuje se při ní UE4SS, všechno ostatní je v balíčku. Některé zvuky se přehrávají přímo z internetu a jejich server při tom vidí tvoji IP adresu.

Python je součástí balíčku a jiný Python v počítači neovlivní. Binární soubory UE4SS součástí nejsou.

## Instalace a spuštění

1. Rozbal celý ZIP kamkoli.
2. Zavři hru Back in Service a spusť `BackInServiceSDK.exe`.
3. Stiskni **Nainstalovat a hrát**. Launcher všechno připraví a spustí hru. SDK se přitom uloží do `%LOCALAPPDATA%\Programs\BackInServiceSDK`, takže rozbalenou složku pak můžeš smazat.
4. Příště spusť hru jako obvykle ze Steamu, nebo v launcheru tlačítkem **Hrát**. SDK se zapne samo na pozadí a s hrou skončí. Okno launcheru najdeš v nabídce Start.

Při první instalaci aplikace stáhne oficiální UE4SS v4.0.0 a ověří jeho SHA-256.

V hlavním menu hry je položka **Komunitní rozšíření a SDK**. Otevřeš z ní dashboard a stáhneš novou verzi SDK i skriptů. Nová verze se vymění po zavření hry, nebo hned tlačítkem **Restartovat hru a dokončit**. Když se nespustí, vrátí se předchozí.

Všechno ostatní je v expertním režimu, přepneš ho vpravo dole. Ukazuje složku hry, do které instaluje, a když najde ve hře jinou verzi UE4SS, nabídne její přeinstalaci. Když hra běží, ale SDK se v ní nenačetlo, launcher napíše důvod a co s tím.

Hru je nutné před instalací, aktualizací i odinstalací ukončit. Po instalaci můžeš v expertním režimu spustit telemetrický webserver, dashboard a multiplayer relay/klienta.

Pokud budeš hostitel multiplayeru, stiskni v expertním režimu **Povolit ve firewallu**. Vytvoří pravidla Windows Firewall pro zvolené porty relay a klienta a Windows si při tom řekne o práva správce. Stejným tlačítkem je zase odebereš.

Launcher si pamatuje vyplněné adresy, porty, přezdívku a volby v `%LOCALAPPDATA%\BackInServiceSDK\launcher-settings.json` (nebo v `BIS_TELEMETRY_HOME`, pokud je nastaveno). Nastavení je mimo release složku a její přepsání je nesmaže. Multiplayer klient se po spuštění launcheru automaticky nepřipojuje.

## Obsah balíčku

Balíček obsahuje launcher, ikonu aplikace, Python (licence je v `runtime\LICENSE.txt`), aplikaci SDK, dashboardové soubory, mapová data a módy `BisTelemetry` a `BisGhost`. Neobsahuje testy, vývojové analýzy, příklady, zdrojové mapování vlastností ani Python cache.

Mapová data: stanice a linky © OpenStreetMap contributors, ODbL 1.0 (Metroteca). Herní koleje a ID stanic pocházejí z živého čtení Back in Service.
'@
    # The other languages, read as UTF-8: Windows PowerShell would take the file for the old code page.
    $releaseReadme += "`r`n`r`n" + [System.IO.File]::ReadAllText((Join-Path $repoRoot "misc/release-readme.md"), [System.Text.Encoding]::UTF8)
    # With the mark at the beginning, so that every editor knows the encoding.
    [System.IO.File]::WriteAllText((Join-Path $stagePath "README.md"), ($releaseReadme -replace "`r?`n", "`r`n"), (New-Object System.Text.UTF8Encoding $true))

    $fileCount = @(Get-ChildItem -LiteralPath $stagePath -File -Recurse -Force).Count
    if ($fileCount -lt 10) {
        throw "Vytvořený release obsahuje neočekávaně málo souborů ($fileCount)."
    }

    # The folder itself stays: Windows refuses to rename it while the launcher
    # runs from it or a terminal is open in it. Its contents can be swapped.
    if (-not $existingOutput) {
        New-Item -ItemType Directory -Path $releasePath | Out-Null
    }
    New-Item -ItemType Directory -Path $backupPath | Out-Null
    $newNames = @()
    try {
        foreach ($item in @(Get-ChildItem -LiteralPath $releasePath -Force)) {
            Move-Whole $item $backupPath
        }
        foreach ($item in @(Get-ChildItem -LiteralPath $stagePath -Force)) {
            Move-Whole $item $releasePath
            $newNames += $item.Name
        }
    } catch {
        $publishError = $_
        try {
            foreach ($name in $newNames) {
                Remove-Item -LiteralPath (Join-Path $releasePath $name) -Recurse -Force
            }
            foreach ($item in @(Get-ChildItem -LiteralPath $backupPath -Force)) {
                Move-Whole $item $releasePath
            }
            # Without -Recurse: it must be empty by now.
            [System.IO.Directory]::Delete($backupPath)
        } catch {
            throw "Předchozí release se nepodařilo celý vrátit, jeho zbytek je v: $backupPath. Podrobnosti: $publishError"
        }
        throw "Nový release se nepodařilo publikovat, předchozí zůstal beze změny. Nejspíš některý soubor ve složce používá jiný program: zavři launcher, editor i Průzkumníka nad složkou release a zkus to znovu. Podrobnosti: $publishError"
    }

    try {
        Remove-Item -LiteralPath $backupPath -Recurse -Force
    } catch {
        Write-Warning "Nový release je hotový, ale starou zálohu se nepodařilo odstranit: $backupPath"
    }

    Write-Host "Release publikován do: $releasePath"
    Write-Host "Souborů: $fileCount"
    $signDirectory = "$releasePath-podepsat"
    New-Item -ItemType Directory -Path $signDirectory -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $releasePath "BackInServiceSDK.exe") -Destination $signDirectory -Force
    Write-Host "K podpisu: $(Join-Path $signDirectory 'BackInServiceSDK.exe')"
    Write-Host "Až bude podepsaný s časovým razítkem, spusť finish-release.ps1. Zkontroluje podpisy a vytvoří ZIP."
    if ($existingOutput) {
        Write-Host "Pokud launcher z téhle složky běží, restartuj ho, ať načte novou verzi."
    }
} finally {
    if (Test-Path -LiteralPath $stagePath) {
        try {
            Remove-Item -LiteralPath $stagePath -Recurse -Force
        } catch {
            Write-Warning "Nepodařilo se odstranit dočasnou složku: $stagePath"
        }
    }
}

Wait-BeforeWindowCloses
