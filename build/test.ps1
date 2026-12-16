# Compiles the embedded C# and, when Windows has Hebrew + English spell checkers, checks word detection.
$ErrorActionPreference = 'Stop'
$env:HEBFIX_TEST = '1'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'src\HebFix.ps1')

if (-not ('HebFixNS.App' -as [type])) { throw 'HebFix did not compile' }
Write-Host 'Compiled OK'

$cases = [ordered]@{ 'akuo' = 'שלום'; 'kt' = 'לא'; 't,' = 'את'; 'hello' = '-'; 'the' = '-'; 'file' = '-' }
$first = [HebFixNS.App]::Simulate('akuo', $true, 2)
if ($first -eq 'NO SPELL') { Write-Host 'Spell checkers not available here; skipping detection tests'; return }

$failed = 0
foreach ($k in $cases.Keys) {
    $got = [HebFixNS.App]::Simulate($k, $true, 2)
    if ($got -ne $cases[$k]) { Write-Host "FAIL $k -> $got (expected $($cases[$k]))"; $failed++ }
}
if ($failed) { throw "$failed detection test(s) failed" }
Write-Host 'Detection tests passed'
