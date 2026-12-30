[CmdletBinding()]
param(
    # What publish-release.ps1 made.
    [string]$ReleaseDirectory = "release",
    # Only lists what can be started and who signed it. Changes nothing.
    [switch]$CheckOnly
)

# The last step before a release. publish-release.ps1 puts our programs into the
# folder "release-podepsat". When they are signed there, this script takes them
# back, checks all signatures and only then makes the ZIP. It signs nothing.

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# Made by us. Everything else is somebody else's and is never signed here.
$ours = @("BackInServiceSDK.exe")
$startable = @(".exe", ".dll", ".pyd", ".sys", ".ocx", ".scr", ".com", ".msi", ".bat", ".cmd", ".ps1", ".psm1", ".vbs", ".vbe", ".js", ".jse", ".wsf", ".hta", ".lnk", ".reg")

function Test-Startable([string]$Name, [System.IO.Stream]$Stream) {
    if ($startable -contains [System.IO.Path]::GetExtension($Name).ToLowerInvariant()) {
        return $true
    }
    # A program under another name begins with MZ as well.
    return $Stream.ReadByte() -eq 0x4D -and $Stream.ReadByte() -eq 0x5A
}

function Get-Signatures([string]$Root) {
    foreach ($file in Get-ChildItem -LiteralPath $Root -Recurse -File -Force) {
        $stream = [System.IO.File]::OpenRead($file.FullName)
        try {
            $found = Test-Startable $file.Name $stream
        } finally {
            $stream.Dispose()
        }
        if (-not $found) {
            continue
        }
        $signature = Get-AuthenticodeSignature -LiteralPath $file.FullName
        $name = $file.FullName.Substring($Root.Length).TrimStart("\", "/")
        [pscustomobject]@{
            Name = $name
            Path = $file.FullName
            Ours = $ours -contains $name
            Signed = $null -ne $signature.SignerCertificate
            Valid = $signature.Status -eq "Valid"
            Status = $signature.Status
            Signer = if ($signature.SignerCertificate) { $signature.SignerCertificate.GetNameInfo("SimpleName", $false) } else { "" }
            Stamped = $null -ne $signature.TimeStamperCertificate
        }
    }
}

function Show-Signatures($Files) {
    Write-Host "Naše programy:"
    foreach ($file in $Files | Where-Object Ours) {
        $state = if ($file.Valid) { "podepsal $($file.Signer)" } elseif ($file.Signed) { "podpis neplatí ($($file.Status))" } else { "bez podpisu" }
        Write-Host "  $($file.Name): $state"
    }
    Write-Host "Cizí s platným podpisem:"
    foreach ($group in $Files | Where-Object { -not $_.Ours -and $_.Valid } | Group-Object Signer) {
        Write-Host "  $($group.Name): $($group.Count)"
    }
    $unsigned = @($Files | Where-Object { -not $_.Ours -and -not $_.Signed })
    Write-Host "Cizí bez podpisu (nepodepisují se): $($unsigned.Count)"
    foreach ($file in $unsigned) {
        Write-Host "  $($file.Name)"
    }
}

function Assert-OnlySigned([string]$Before, [string]$After) {
    # A signature only fills in the checksum and the place of the signature in the
    # header and adds itself to the end. Anything else is a program from another build.
    $old, $new = [System.IO.File]::ReadAllBytes($Before), [System.IO.File]::ReadAllBytes($After)
    $header = [System.BitConverter]::ToInt32($old, 0x3C)
    $optional = $header + 24
    $directories = if ([System.BitConverter]::ToUInt16($old, $optional) -eq 0x20B) { 112 } else { 96 }
    foreach ($at in @(($optional + 64)) + @(($optional + $directories + 32), ($optional + $directories + 36))) {
        foreach ($content in $old, $new) {
            if ($content.Length -ge $at + 4) {
                [System.Array]::Clear($content, $at, 4)
            }
        }
    }
    $same = $new.Length -ge $old.Length -and
        [System.Convert]::ToBase64String($old) -ceq [System.Convert]::ToBase64String($new, 0, $old.Length)
    if (-not $same) {
        throw "$After není z tohoto sestavení. Podepiš soubor, který tam dal poslední běh publish-release.ps1."
    }
}

function Assert-DataHaveNoPrograms([string]$Package) {
    $archive = [System.IO.Compression.ZipFile]::OpenRead($Package)
    try {
        foreach ($entry in $archive.Entries) {
            $stream = $entry.Open()
            try {
                if (Test-Startable $entry.Name $stream) {
                    throw "V extra.pack je spustitelný soubor $($entry.FullName). Patří mezi ostatní soubory balíčku, kde se dá podepsat."
                }
            } finally {
                $stream.Dispose()
            }
        }
    } finally {
        $archive.Dispose()
    }
}

Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem

$release = if ([System.IO.Path]::IsPathRooted($ReleaseDirectory)) { $ReleaseDirectory } else { Join-Path $PSScriptRoot $ReleaseDirectory }
$release = [System.IO.Path]::GetFullPath($release).TrimEnd("\", "/")
$data = "$release-data"
$toSign = "$release-podepsat"
foreach ($name in $ours) {
    if (-not (Test-Path -LiteralPath (Join-Path $release $name) -PathType Leaf)) {
        throw "V $release chybí $name. Nejdřív spusť publish-release.ps1."
    }
}

$dataPackage = Join-Path $release "extra.pack"
if (-not (Test-Path -LiteralPath $dataPackage -PathType Leaf)) {
    throw "V $release chybí extra.pack s obrázky a zvuky. Spusť znovu publish-release.ps1."
}
Assert-DataHaveNoPrograms $dataPackage
Write-Host "extra.pack: nic spustitelného v něm není."

$files = @(Get-Signatures $release)
if ($CheckOnly) {
    Show-Signatures $files
    return
}

$broken = @($files | Where-Object { -not $_.Ours -and $_.Signed -and -not $_.Valid })
if ($broken.Count -gt 0) {
    throw "Cizí soubory mají neplatný podpis, balíček nevydávej: $($broken.Name -join ', ')"
}

foreach ($name in $ours) {
    $signed = Join-Path $toSign $name
    if (-not (Test-Path -LiteralPath $signed -PathType Leaf)) {
        throw "Chybí podepsaný soubor $signed."
    }
    $signature = Get-AuthenticodeSignature -LiteralPath $signed
    if ($signature.Status -ne "Valid") {
        throw "$signed není platně podepsaný ($($signature.Status)). ZIP jsem nevytvořil."
    }
    # Without the stamp the signature would end together with the certificate.
    if ($null -eq $signature.TimeStamperCertificate) {
        throw "$signed nemá časové razítko. Podepiš ho znovu s razítkem. ZIP jsem nevytvořil."
    }
    $target = Join-Path $release $name
    if ((Get-AuthenticodeSignature -LiteralPath $target).Status -eq "NotSigned") {
        Assert-OnlySigned $target $signed
        Copy-Item -LiteralPath $signed -Destination $target -Force
    } elseif ((Get-FileHash -LiteralPath $target).Hash -ne (Get-FileHash -LiteralPath $signed).Hash) {
        throw "V release už je jinak podepsaný $name. Spusť znovu publish-release.ps1 a podepiš nový soubor."
    }
}

$files = @(Get-Signatures $release)
Show-Signatures $files
if (@($files | Where-Object { $_.Ours -and $_.Valid -and $_.Stamped }).Count -ne $ours.Count) {
    throw "Naše programy v release nejsou platně podepsané. ZIP jsem nevytvořil."
}

$package = Get-Content -LiteralPath (Join-Path $release "src/bis_telemetry/__init__.py") -Raw
$build = [regex]::Match($package, 'GAME_STEAM_BUILD\s*(?::\s*\w+\s*)?=\s*"?(\d+)').Groups[1].Value
$sdk = [regex]::Match($package, 'SDK_VERSION\s*=\s*"([0-9.]+)"').Groups[1].Value
if (-not $build -or -not $sdk) {
    throw "V balíčku se nepodařilo najít verzi SDK."
}
New-Item -ItemType Directory -Path $data -Force | Out-Null
$zip = Join-Path $data "BackInServiceSDK-$build.$sdk.zip"
$part = "$zip.part"
Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
[System.IO.Compression.ZipFile]::CreateFromDirectory($release, $part)
Move-Item -LiteralPath $part -Destination $zip -Force
Write-Host "Hotovo: $zip"
Write-Host "SHA-256: $((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant())"
