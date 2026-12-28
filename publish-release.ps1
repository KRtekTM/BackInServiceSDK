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
    "launcher.bat",
    "misc/bis-sdk.ico",
    "data/prague_metro.json",
    "src/bis_telemetry/__init__.py",
    "src/bis_telemetry/__main__.py",
    "src/bis_telemetry/dashboard.html",
    "src/bis_telemetry/static/trains/81-71.svg",
    "src/bis_telemetry/static/spray/can.png",
    "src/bis_telemetry/static/spray/hiss.wav",
    "src/bis_telemetry/static/handset/handset.png",
    "src/bis_telemetry/static/handset/screen.png",
    "src/bis_telemetry/static/spray/shake.wav",
    "src/bis_telemetry/static/vlak/tiles.png",
    "src/bis_telemetry/static/vlak/glass.png",
    "src/bis_telemetry/static/vlak/snow.png",
    "src/bis_telemetry/fonts/Knewave-Regular.ttf",
    "src/bis_telemetry/static/mushroom/mushroom.png",
    "src/bis_telemetry/static/fireworks/show1.wav",
    "src/bis_telemetry/static/voice/offer1.wav",
    "src/bis_telemetry/static/radio/thanks.wav",
    "ue4ss/BisTelemetry/enabled.txt",
    "ue4ss/BisTelemetry/Scripts/main.lua",
    "ue4ss/BisGhost/enabled.txt",
    "ue4ss/BisGhost/Scripts/main.lua"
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

    Copy-Item -LiteralPath (Join-Path $repoRoot "launcher.bat") -Destination $stagePath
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
                    $relative.StartsWith("static/trains/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/spray/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/handset/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/mushroom/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/vlak/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/fireworks/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/voice/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("static/radio/", [System.StringComparison]::OrdinalIgnoreCase) -or
                    $relative.StartsWith("fonts/", [System.StringComparison]::OrdinalIgnoreCase)
            }
    )
    $packageRelativePaths = @(
        $packageFiles | ForEach-Object {
            $_.FullName.Substring($packagePrefix.Length).Replace("\", "/")
        }
    )
    foreach ($requiredPackagePath in @("__init__.py", "__main__.py", "dashboard.html", "static/trains/81-71.svg", "static/spray/can.png", "static/handset/handset.png", "static/handset/screen.png", "static/spray/hiss.wav", "static/spray/shake.wav", "static/mushroom/mushroom.png", "static/vlak/tiles.png", "static/vlak/glass.png", "static/vlak/snow.png", "static/fireworks/show1.wav", "static/voice/offer1.wav", "static/radio/thanks.wav", "fonts/Knewave-Regular.ttf")) {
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
# Back in Service neoficiální komunitní SDK 25714832.0.2.90

Neoficiální komunitní projekt – není spojený s vývojářem ani vydavatelem hry a není jím schválený.

## Požadavky

- Windows 10/11.
- Python 3.11 nebo novější dostupný jako příkaz `python`; instalace Pythonu musí obsahovat Tkinter.
- Microsoft Visual C++ (x64) pro UE4SS. Většinou už ho v počítači máš; když chybí, launcher to napíše a nabídne stažení od Microsoftu.
- Internetové připojení při první instalaci UE4SS.

SDK nepoužívá žádné externí Python balíčky. Python ani samotné binární soubory UE4SS nejsou součástí této složky.

## Instalace a spuštění

1. Rozbal celou složku `release` na zvolené místo.
2. Zavři hru Back in Service a spusť `launcher.bat`.
3. Vyber telemetrii a/nebo multiplayer ghost a stiskni **Nainstalovat UE4SS**. Pokud jsou některé instalované skripty starší, launcher zobrazí které (telemetrie, multiplayer nebo oboje) a stejné tlačítko je aktualizuje.
4. Při první instalaci aplikace stáhne oficiální UE4SS v4.0.0 a ověří jeho SHA-256. Potom spusť hru přes launcher.

Launcher ukazuje složku hry, do které instaluje. Když najde ve hře jinou verzi UE4SS, nabídne její přeinstalaci. Když hra běží, ale SDK se v ní nenačetlo, napíše důvod a co s tím.

Hru je nutné před instalací, aktualizací i odinstalací ukončit. Po instalaci můžeš v launcheru spustit telemetrický webserver, dashboard a multiplayer relay/klienta.

Pokud budeš hostitel multiplayeru, stiskni v launcheru **Povolit ve firewallu**. Vytvoří pravidla Windows Firewall pro zvolené porty relay a klienta a Windows si při tom řekne o práva správce. Stejným tlačítkem je zase odebereš.

Launcher si pamatuje vyplněné adresy, porty, přezdívku a volby v `%LOCALAPPDATA%\BackInServiceSDK\launcher-settings.json` (nebo v `BIS_TELEMETRY_HOME`, pokud je nastaveno). Nastavení je mimo release složku a její přepsání je nesmaže. Multiplayer klient se po spuštění launcheru automaticky nepřipojuje.

## Obsah balíčku

Balíček obsahuje launcher, ikonu aplikace, runtime Python aplikaci, dashboardové soubory, mapová data a módy `BisTelemetry` a `BisGhost`. Neobsahuje testy, vývojové analýzy, příklady, zdrojové mapování vlastností ani Python cache.

Mapová data: stanice a linky © OpenStreetMap contributors, ODbL 1.0 (Metroteca). Herní koleje a ID stanic pocházejí z živého čtení Back in Service.
'@
    Set-Content -LiteralPath (Join-Path $stagePath "README.md") -Value $releaseReadme -Encoding UTF8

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
