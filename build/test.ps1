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
# Caps Lock: the word as it appeared on screen (lowercase letter = Shift was held)
$capsCases = @(
    @('AKUO', $true, 'שלום'), @('AKUO', $false, 'שלום'), @('T,', $false, 'את'),
    @('HELLO', $true, '-'), @('NASA', $true, '-'), @('hELLO', $true, 'Hello'),
    @('AKuo', $true, '-'),
    @('AI', $false, '-'), @('HTML', $true, '-'), @('KT', $true, 'לא'), @('AK', $false, 'של'), @('TPAR', $true, 'אפשר'), @('NV', $true, 'מה'), @('DO', $false, '-'), @('TBH', $true, 'אני'), @('VHV', $false, 'היה'), @('FK', $true, 'כל'), @('ZV', $true, 'זה')
)
foreach ($c in $capsCases) {
    $got = [HebFixNS.App]::SimulateCaps($c[0], $c[1], 2)
    if ($got -ne $c[2]) { Write-Host "FAIL caps $($c[0]) eng=$($c[1]) -> $got (expected $($c[2]))"; $failed++ }
}
# Caps Lock pressed mid-word: uppercase = typed with Caps on, Hebrew or lowercase = plain key
$mixedCases = @(
    @('עכAHU', $false, 'עכשיו'), @('שלUO', $false, 'שלום'), @('akUO', $true, 'שלום'), @('helLO', $true, 'hello'),
    @('הAPI', $false, '-'), @('בSQL', $false, '-'), @('לHTML', $false, '-'), @('בWINDOWS', $false, '-')
)
foreach ($c in $mixedCases) {
    $got = [HebFixNS.App]::SimulateMixed($c[0], $c[1], 2)
    if ($got -ne $c[2]) { Write-Host "FAIL mixed $($c[0]) eng=$($c[1]) -> $got (expected $($c[2]))"; $failed++ }
}
if ($failed) { throw "$failed detection test(s) failed" }
Write-Host 'Detection tests passed'
