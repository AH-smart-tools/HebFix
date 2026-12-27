param([string]$Version = '0.0.0-dev')
# Builds the release ZIP from src/. Output: out/HebFix-<version>.zip
$ErrorActionPreference = 'Stop'

$root  = Split-Path $PSScriptRoot -Parent
$out   = Join-Path $root 'out'
$stage = Join-Path $out 'HebFix'

Remove-Item $out -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $stage | Out-Null

Copy-Item (Join-Path $root 'src\*') $stage
Copy-Item (Join-Path $root 'README.he.md') (Join-Path $stage 'README.md')
Copy-Item (Join-Path $root 'LICENSE') $stage

# Stamp the version into the script header
$script = Join-Path $stage 'HebFix.ps1'
$text = [IO.File]::ReadAllText($script).Replace('__VERSION__', $Version)
[IO.File]::WriteAllText($script, $text, (New-Object Text.UTF8Encoding $true))

# Checksums
$sums = Get-ChildItem $stage -File | Sort-Object Name | ForEach-Object {
    (Get-FileHash $_.FullName -Algorithm SHA256).Hash + '  ' + $_.Name
}
Set-Content -Path (Join-Path $stage 'SHA256SUMS.txt') -Value $sums -Encoding ascii

$zip = Join-Path $out "HebFix-$Version.zip"
Compress-Archive -Path $stage -DestinationPath $zip
Write-Host "Built $zip"
