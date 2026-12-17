param([string]$Version = '0.0.0-dev', [string]$SourceDir = '')
# Builds the installer out/HebFix-Setup-<version>.exe with Inno Setup from the files in out/exe
# (or from -SourceDir, e.g. a folder with the signed HebFix.exe). Run build/build-exe.ps1 first.
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot -Parent
if (-not $SourceDir) { $SourceDir = Join-Path $root 'out\exe' }
$SourceDir = (Resolve-Path $SourceDir).Path
if (-not (Test-Path (Join-Path $SourceDir 'HebFix.exe'))) { throw "HebFix.exe not found in $SourceDir" }

$v = [regex]::Match($Version, '^(\d+)\.(\d+)\.(\d+)(?:-[A-Za-z]+\.(\d+))?')
if (-not $v.Success) { throw "Bad version: $Version" }
$build = if ($v.Groups[4].Success) { $v.Groups[4].Value } else { '0' }
$numeric = '{0}.{1}.{2}.{3}' -f $v.Groups[1].Value, $v.Groups[2].Value, $v.Groups[3].Value, $build

$iscc = (Get-Command ISCC.exe -ErrorAction SilentlyContinue).Source
if (-not $iscc) { $iscc = Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe' }
if (-not (Test-Path $iscc)) { throw 'Inno Setup 6 is not installed (https://jrsoftware.org/isdl.php)' }

$outDir = Join-Path $root 'out\setup'
Remove-Item $outDir -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

& $iscc /Q "/DAppVersion=$Version" "/DNumericVersion=$numeric" "/DSourceDir=$SourceDir" `
    "/DIconFile=$(Join-Path $root 'out\HebFix.ico')" "/DOutputDir=$outDir" (Join-Path $root 'installer\HebFix.iss')
if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed ($LASTEXITCODE)" }
Write-Host "Built $(Join-Path $outDir "HebFix-Setup-$Version.exe")"
