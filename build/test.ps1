# Compiles the embedded C# and, when Windows has Hebrew + English spell checkers, checks word detection.
$ErrorActionPreference = 'Stop'
$env:HEBFIX_TEST = '1'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'src\HebFix.ps1')

if (-not ('HebFixNS.App' -as [type])) { throw 'HebFix did not compile' }
Write-Host 'Compiled OK'

# Update check: parse a GitHub "latest release" answer
$rel = '{"tag_name":"v1.6.0","assets":[{"name":"HebFix-1.6.0.zip","uploader":{"login":"x"},"size":1,"digest":"sha256:' + ('a' * 64) + '","download_count":0,"browser_download_url":"https://github.com/AH-smart-tools/HebFix/releases/download/v1.6.0/HebFix-1.6.0.zip"}]}'
$u = [HebFixNS.App]::ParseRelease($rel, '1.5.0')
if (-not $u -or $u.Version -ne '1.6.0' -or $u.Sha256 -ne ('a' * 64) -or $u.Url -notlike '*/v1.6.0/HebFix-1.6.0.zip') { throw 'ParseRelease: newer release not found' }
if ([HebFixNS.App]::ParseRelease($rel, '1.6.0')) { throw 'ParseRelease: same version reported as newer' }
if ([HebFixNS.App]::ParseRelease($rel.Replace('github.com/AH-smart-tools', 'evil.example'), '1.5.0').Url) { throw 'ParseRelease: accepted a foreign download URL' }
Write-Host 'Update check parsing OK'
[HebFixNS.App]::LoadFreq((Join-Path (Split-Path $PSScriptRoot -Parent) 'src\he-freq.txt'))
[HebFixNS.App]::LoadPairs((Join-Path (Split-Path $PSScriptRoot -Parent) 'src\he-pairs.txt.gz'))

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
# Spelling: a word the spell checker rejects is fixed to the most likely word one typo away
# (sound-alike letter, neighbouring key, missing/extra/swapped letter), ranked by word frequency
$spellCases = [ordered]@{
    'התעקבתי' = 'spell:התעכבתי'; 'קתבתי' = 'spell:כתבתי'; 'אכשיו' = 'spell:עכשיו'; 'טמיד' = 'spell:תמיד'
    'סאלה' = 'spell:שאלה'; 'טלמיד' = 'spell:תלמיד'; 'התכשרתי' = 'spell:התקשרתי'
    'עחשיו' = 'spell:עכשיו'; 'אדיין' = 'spell:עדיין'; 'ביתחון' = 'spell:ביטחון'
    # several valid words: the most frequent one wins
    'תעות' = 'spell:טעות'; 'קלב' = 'spell:כלב'; 'השפקתי' = 'spell:הספקתי'; 'פשפוס' = 'spell:פספוס'; 'מטאים' = 'spell:מתאים'
    # neighbouring key, swapped letters, missing letter, final letter
    'להביר' = 'spell:להביא'; 'עכשוי' = 'spell:עכשיו'; 'שלומ' = 'spell:שלום'
    # common typo that the Windows spell checker accepts: fixed from a short built-in list
    'שחכתי' = 'spell:שכחתי'; 'שחכנו' = 'spell:שכחנו'
    # double-yod spelling that Windows rejects but both frequency lists know: kept in the user's style
    'פרוייקטם' = 'spell:פרוייקטים'; 'פרויקטם' = 'spell:פרויקטים'
    # loanwords and brands with a prefix: a typo goes to the brand, the right spelling is left alone
    'בווטסטפ' = 'spell:בווטסאפ'; 'בווטסאפ' = '-'; 'לאינסטגרם' = '-'
    # slang, names, loanwords, laughter: left alone
    'חחח' = '-'; 'וואטסאפ' = '-'; 'פייסבוק' = '-'; 'דשבורד' = '-'; 'טיקטוק' = '-'
    # valid words: left alone
    'התעכבתי' = '-'; 'עכשיו' = '-'; 'תמיד' = '-'; 'שאלה' = '-'; 'סבבה' = '-'; 'תכלס' = '-'; 'עם' = '-'; 'אם' = '-'
    # English typed on the Hebrew layout still goes to English, not to a spelling fix
    'יקךךם' = 'hello'
}
foreach ($k in $spellCases.Keys) {
    $got = [HebFixNS.App]::SimulateHeb($k, 2)
    if ($got -ne $spellCases[$k]) { Write-Host "FAIL spell $k -> $got (expected $($spellCases[$k]))"; $failed++ }
}
# Suggestions window: the fix comes first, the other candidates follow
$optionCases = @( @('להביר', 'להביא'), @('תעות', 'טעות'), @('קלב', 'כלב') )
foreach ($c in $optionCases) {
    $got = ([HebFixNS.App]::SimulateOptions($c[0])) -split ','
    if ($got[0] -ne $c[1] -or $got.Count -lt 2) { Write-Host "FAIL options $($c[0]) -> $($got -join ',') (expected $($c[1]) first, then more)"; $failed++ }
}
# עם / אם in clear phrases only
$pairCases = @(
    @('ביחד', 'אם', ' ', 'ביחד עם'), @('יחד', 'אם', ' ', 'יחד עם'), @('עם', 'כן', ' ', 'אם כן'), @('ועם', 'כן', ' ', 'ואם כן'),
    @('עם', 'כי', ' ', 'אם כי'), @('אם', 'זאת', ',', 'עם זאת'), @('אם', 'זאת', ' ', '-'),
    @('מה', 'אם', ' ', '-'), @('מה', 'עם', ' ', '-'), @('יחד', 'עם', ' ', '-'), @('אם', 'כן', ' ', '-')
)
foreach ($c in $pairCases) {
    $got = [HebFixNS.App]::SimulatePair($c[0], $c[1], $c[2])
    if ($got -ne $c[3]) { Write-Host "FAIL pair $($c[0]) $($c[1])$($c[2]) -> $got (expected $($c[3]))"; $failed++ }
}
# עם / אם by word pairs: decided when the next word is typed, using the word before and the word after.
# Columns: word before, עם/אם as typed, next word, expected ('?x' = only suggested in the bar)
$tripleCases = @(
    @('דיברתי', 'אם', 'אבא', 'עם אבא'), @('נפגשתי', 'אם', 'חברים', 'עם חברים'), @('שאלתי', 'עם', 'הוא', 'אם הוא'),
    @('ביחד', 'אם', 'החברים', 'עם החברים'),
    @('דיברתי', 'עם', 'אבא', '-'), @('לא', 'יודע', 'אם', '-'), @('יודע', 'עם', 'מי', '-'), @('אני', 'אם', 'אתה', '-'),
    @('', 'אם', 'זאת', '-'),
    @('לא', 'יודע', 'עם', '?אם'),
    # לא / לו the same way; hypothetical לו היה and the idiom לא מעט are kept
    @('חיים', 'לו', 'יגיע', 'לא יגיע'), @('אני', 'לו', 'יודע', 'לא יודע'), @('נתתי', 'לא', 'את', 'לו את'),
    @('הוא', 'לא', 'אמר', '-'), @('כי', 'לו', 'היה', '-'), @('יש', 'לא', 'מעט', '-'), @('אם', 'חיים', 'לו', '?לא'),
    # other sound-alike pairs (כל/קל, אין/עין, עליו/אליו...)
    @('יותר', 'כל', 'לי', 'קל לי'), @('זה', 'קל', 'מאוד', '-'), @('אני', 'אין', 'לי', '-'), @('אני', 'לא', 'רואה', '-'),
    # swapped neighbouring letters; את can be עת or תא
    @('לסגור', 'תא', 'הדלת', 'את הדלת'), @('הוא', 'את', 'הספר', '-'), @('הלכתי', 'לתוך', 'תא', '-'),
    # talking about the words themselves: never turn "אם ועם" into "עם ועם"
    @('', 'אם', 'ועם', '-'), @('', 'עם', 'ואם', '-'), @('', 'לא', 'ולו', '-'), @('', 'עם', 'או', '-'), @('או', 'אם', 'ועם', '-')
)
foreach ($c in $tripleCases) {
    $pp = if ($c[0]) { $c[0] } else { $null }
    $got = [HebFixNS.App]::SimulateTriple($pp, $c[1], $c[2], ' ')
    if ($got -ne $c[3]) { Write-Host "FAIL pairs $($c[0]) $($c[1]) $($c[2]) -> $got (expected $($c[3]))"; $failed++ }
}
# Punctuation after a word ends it (תסכורת: -> תזכורת:): Shift+; Shift+9/0 [ ] ; and the old ones
foreach ($k in @(@(0xBA, $true), @(0x39, $true), @(0x30, $true), @(0xDB, $false), @(0xDD, $false), @(0xC0, $false), @(0xBF, $false), @(0xDE, $true), @(0x31, $true))) {
    if (-not [HebFixNS.App]::IsTerminatorForTest($k[0], $k[1])) { Write-Host "FAIL word end key $($k[0])"; $failed++ }
}
# Hebrew letters on punctuation keys are not word ends: ף ת ץ
foreach ($k in @(0xBA, 0xBC, 0xBE)) { if ([HebFixNS.App]::IsTerminatorForTest($k, $false)) { Write-Host "FAIL letter key $k ends word"; $failed++ } }
if (([HebFixNS.App]::SimulateHeb('תסכורת', 2)) -ne 'spell:תזכורת') { Write-Host 'FAIL תסכורת'; $failed++ }
# English word kept as English, followed by a word that turns Hebrew: both words become Hebrew (to tbh -> אם אני)
$prevEngCases = @( @('to', 'tbh', 'אם אני'), @('hello', 'tbh', '-'), @('the', 'tbh', '-'), @('to', 'hello', '-') )
foreach ($c in $prevEngCases) {
    $got = [HebFixNS.App]::SimulatePrevEng($c[0], $c[1], 2)
    if ($got -ne $c[2]) { Write-Host "FAIL prev english $($c[0]) $($c[1]) -> $got (expected $($c[2]))"; $failed++ }
}
# Auto-correct off: nothing is changed, but the suggestions are still offered
[HebFixNS.App]::SetAutoFixForTest($false)
if (([HebFixNS.App]::SimulateHeb('תעות', 2)) -ne '-') { Write-Host 'FAIL autofix off: word was changed'; $failed++ }
if (([HebFixNS.App]::SimulateOptions('תעות')) -notlike 'טעות*') { Write-Host 'FAIL autofix off: no suggestions'; $failed++ }
[HebFixNS.App]::SetAutoFixForTest($true)
if ($failed) { throw "$failed detection test(s) failed" }
Write-Host 'Detection tests passed'
