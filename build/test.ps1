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
$regular = $rel.Substring($rel.IndexOf('[') + 1, $rel.LastIndexOf(']') - $rel.IndexOf('[') - 1)
$update = $regular.Replace('HebFix-1.6.0.zip', 'HebFix-update-1.6.0.zip').Replace(('a' * 64), ('b' * 64))
foreach ($assets in "$regular,$update", "$update,$regular") {
    $u = [HebFixNS.App]::ParseRelease('{"tag_name":"v1.6.0","assets":[' + $assets + ']}', '1.5.0')
    if ($u.Sha256 -ne ('b' * 64) -or $u.Url -notlike '*/v1.6.0/HebFix-update-1.6.0.zip') { throw 'ParseRelease: update ZIP not preferred' }
}
Write-Host 'Update check parsing OK'
[HebFixNS.App]::LoadFreq((Join-Path (Split-Path $PSScriptRoot -Parent) 'src\he-freq.txt'))
[HebFixNS.App]::LoadPairs((Join-Path (Split-Path $PSScriptRoot -Parent) 'src\he-pairs.txt.gz'))
# No offensive word in any loaded list (the data files are cleaned by build/clean_words.py)
$rude = [HebFixNS.App]::CountRudeInListsForTest()
if ($rude) { throw "$rude offensive word(s) in the loaded word lists" }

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
    'דיגיטך' = 'spell:דיגיטל'; 'דיגיטל' = '-'
    'קיה' = '-'; 'לקיה' = '-'
    'סטרימיגנ' = 'spell:סטרימינג'; 'אינפלואנר' = 'spell:אינפלואנסר'; 'דיסקןרד' = 'spell:דיסקורד'
    'סקייטבורג' = 'spell:סקייטבורד'; 'קאפקיק' = 'spell:קאפקייק'; 'פלאגין' = '-'; 'ביטקוין' = '-'; 'דשבורדים' = '-'
    # slang, names, loanwords, laughter: left alone
    'חחח' = '-'; 'וואטסאפ' = '-'; 'פייסבוק' = '-'; 'דשבורד' = '-'; 'טיקטוק' = '-'
    # valid words: left alone
    'התעכבתי' = '-'; 'עכשיו' = '-'; 'תמיד' = '-'; 'שאלה' = '-'; 'סבבה' = '-'; 'תכלס' = '-'; 'עם' = '-'; 'אם' = '-'
    # the runner-up is an unlikely kind of typo (extra letter that is not near its neighbour), so the top word wins
    'סהוא' = 'spell:שהוא'; 'סאנחנו' = 'spell:שאנחנו'; 'שנלו' = 'spell:שלנו'; 'דלבר' = 'spell:לדבר'; 'מצטעתר' = 'spell:מצטערת'
    'אתקם' = 'spell:אתכם'; 'הבהא' = 'spell:הבאה'; 'בהעיה' = 'spell:הבעיה'; 'האחרוהנ' = 'spell:האחרונה'; 'סמישהו' = 'spell:שמישהו'
    # stray letter (not a usual typo): fixed only in a long unlisted word with a single common candidate; a short name is kept
    'והנקורדה' = 'spell:והנקודה'; 'שולחרן' = '-'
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
# Always-fixed typos, also two-letter ones (לע -> לא), and ן typed for ו in the middle of a word (the next key)
$alwaysCases = [ordered]@{ 'לע' = 'spell:לא'; 'כגדי' = 'spell:כדי'; 'כירגע' = 'spell:כרגע'; 'שלע' = 'spell:שלא'; 'שחא' = 'spell:שלא'; 'מתעקב' = 'spell:מתעכב'; 'הפנתי' = 'spell:הפניתי'; 'להינות' = 'spell:ליהנות'; 'אפליקצית' = 'spell:אפליקציית';
    'אןלי' = 'spell:אולי'; 'ןלא' = 'spell:ולא'; 'יכןל' = 'spell:יכול'; 'כןראה' = 'spell:כנראה'; 'איןד' = 'this'
    # a common Hebrew word wins over a rare English word that Windows accepts (vit, gis, aic, cit)
    'הןא' = 'spell:הוא'; 'עןד' = 'spell:עוד'; 'שןב' = 'spell:שוב'; 'בןא' = 'spell:בוא'; 'שלןם' = 'spell:שלום'; 'והןא' = 'spell:והוא'; 'יןם' = 'spell:יום'
    # English typed on the Hebrew layout wins over the ן rule: fix, disk, virus, jail
    'כןס' = 'fix'; 'גןדל' = 'disk'; 'הןרוד' = 'virus'; 'ןאת' = 'spell:ואת'; 'גןרל' = 'spell:גורל'; 'חשןך' = 'jail' }
foreach ($k in $alwaysCases.Keys) {
    $got = [HebFixNS.App]::SimulateHeb($k, 2)
    if ($got -ne $alwaysCases[$k]) { Write-Host "FAIL always $k -> $got (expected $($alwaysCases[$k]))"; $failed++ }
}
# אצ is fixed to את and חא to לא, but not before gershayim (start of an acronym, אצ"ל); אץ is a word. Columns: word, terminator, expected
foreach ($c in @(@('אצ', ' ', 'ראיתי את'), @('אצ', '"', '-'), @('אץ', ' ', '-'), @('לע', ' ', 'ראיתי לא'), @('חא', ' ', 'ראיתי לא'), @('חא', '"', '-'))) {
    $got = [HebFixNS.App]::SimulatePair('ראיתי', $c[0], $c[1])
    if ($got -ne $c[2]) { Write-Host "FAIL short typo $($c[0])$($c[1]) -> $got (expected $($c[2]))"; $failed++ }
}
# English, typed on the English layout without Shift: spelling and basic grammar with the two previous words
$enCases = @(
    @('i', '', '', 'spell:I'), @('ate', 'have', 'i', 'spell:eaten'), @('ate', 'already', 'have', 'spell:eaten'), @('went', 'has', '', 'spell:gone'),
    @('of', 'could', '', '-'), @('course', 'of', 'could', '-'), @('gone', 'of', 'could', 'have gone'), @('went', 'of', 'could', 'have gone'),
    @('and', 'a', 'option', '-'), @('is', 'a', 'vitamin', '-'), @('mri', 'an', '', '-'),
    @('apple', 'a', '', 'an apple'), @('car', 'an', '', 'a car'), @('icecream', 'an', '', 'spell:ice cream'),
    @('dont', '', '', "spell:don't"), @('teh', '', '', 'spell:the'), @('recieve', '', '', 'spell:receive'),
    @('university', 'an', '', '-'), @('one', 'a', '', '-'), @('ate', 'i', '', '-'), @('github', '', '', '-'), @('kubectl', '', '', '-'), @('hello', '', '', '-'), @('june', '', '', '-')
)
foreach ($c in $enCases) {
    $p1 = if ($c[1]) { $c[1] } else { $null }; $p2 = if ($c[2]) { $c[2] } else { $null }
    $got = [HebFixNS.App]::SimulateEn($c[0], $p1, $p2)
    if ($got -ne $c[3]) { Write-Host "FAIL english $($c[1]) $($c[0]) -> $got (expected $($c[3]))"; $failed++ }
}
# An undone English context fix is remembered as the two words, and not repeated
$ignore = [HebFixNS.App].GetField('ignore', [Reflection.BindingFlags]'NonPublic, Static').GetValue($null)
foreach ($c in @(@('apple', 'a', ''), @('car', 'an', ''), @('gone', 'of', 'could'))) {
    $key = "$($c[1]) $($c[0])"
    [void]$ignore.Add($key)
    $got = [HebFixNS.App]::SimulateEn($c[0], $c[1], $c[2])
    if ($got -ne '-') { Write-Host "FAIL ignored pair $key -> $got"; $failed++ }
    [void]$ignore.Remove($key)
}
# ן for ו where English won (כןס = fix): the next word decides. Columns: typed on the Hebrew layout, next word as it
# appeared on screen, next word typed on the English layout, expected
$nunCases = @(
    @('כןס', 'מים', $false, 'כוס מים'), @('כןס', 'nho', $true, 'כוס מים'), @('כןס', 'קפה', $false, 'כוס קפה'), @('כןס', 'epv', $true, 'כוס קפה'),
    @('כןס', 'תה', $false, 'כוס תה'), @('כןס', ',v', $true, 'כוס תה'), @('כןס', 'יין', $false, 'כוס יין'), @('כןס', 'בירה', $false, 'כוס בירה'),
    @('עןרך', 'דין', $false, 'עורך דין'), @('עןרך', 'הדין', $false, 'עורך הדין'), @('גןדל', 'המשפחה', $false, 'גודל המשפחה'),
    @('כןס', 'the', $true, '-'), @('כןס', 'של', $false, '-'), @('כןס', 'הזה', $false, '-'), @('כןס', 'בקובץ', $false, '-'),
    @('כןס', 'חדש', $false, '-'), @('כןס', 'על', $false, '-'), @('כןס', 'ראשון', $false, '-'), @('גןדל', 'של', $false, '-'),
    @('גןדל', 'הזה', $false, '-'), @('גןדל', 'בקובץ', $false, '-'), @('גןדל', 'חדש', $false, '-'), @('גןדל', 'במחשב', $false, '-'),
    @('גןדל', 'על', $false, '-'), @('הןרוד', 'במחשב', $false, '-'), @('שןר', 'שחור', $false, '-'),
    # Hebrew already won, so there is nothing left to decide
    @('הןא', 'מים', $false, '-')
)
foreach ($c in $nunCases) {
    $got = [HebFixNS.App]::SimulateNunNext($c[0], $c[1], $c[2])
    if ($got -ne $c[3]) { Write-Host "FAIL next word $($c[0]) $($c[1]) eng=$($c[2]) -> $got (expected $($c[3]))"; $failed++ }
}
# An undone next-word fix is remembered as the two words; auto-correct off changes nothing
[void]$ignore.Add('כוס מים')
if (([HebFixNS.App]::SimulateNunNext('כןס', 'מים', $false)) -ne '-') { Write-Host 'FAIL ignored next-word pair'; $failed++ }
if (([HebFixNS.App]::SimulateNunNext('כןס', 'קפה', $false)) -ne 'כוס קפה') { Write-Host 'FAIL ignored next-word pair blocks another pair'; $failed++ }
[void]$ignore.Remove('כוס מים')
[HebFixNS.App]::SetAutoFixForTest($false)
if (([HebFixNS.App]::SimulateNunNext('כןס', 'מים', $false)) -ne '-') { Write-Host 'FAIL autofix off: next word changed the previous one'; $failed++ }
[HebFixNS.App]::SetAutoFixForTest($true)
# Two words typed without the space: split when confident (ביןמילים -> בין מילים)
$splitCases = @( @('ביןמילים', 'בין מילים'), @('איןבעיה', 'אין בעיה'), @('אנירוצה', 'אני רוצה'), @('תודהרבה', 'תודה רבה'), @('לאיודע', 'לא יודע'), @('גםאני', 'גם אני'), @('נסעתילירושלים', 'נסעתי לירושלים') )
foreach ($c in $splitCases) {
    $got = [HebFixNS.App]::SimulateHeb($c[0], 2)
    if ($got -ne "spell:$($c[1])") { Write-Host "FAIL split $($c[0]) -> $got (expected spell:$($c[1]))"; $failed++ }
}
# Valid words, names, and typos with a final letter in the middle are not split
foreach ($k in @('מהקורה', 'עלזה', 'אלאדין', 'עבדאללה', 'אולבני')) {
    $got = [HebFixNS.App]::SimulateHeb($k, 2)
    if ($got -ne '-') { Write-Host "FAIL no split $k -> $got (expected -)"; $failed++ }
}
foreach ($k in @('מישהוא', 'כלשהוא', 'כלשהיא', 'ומישהוא', 'אךשר', 'חוףשי', 'לשמןרה')) {
    $got = [HebFixNS.App]::SimulateHeb($k, 2)
    $opts = [HebFixNS.App]::SimulateOptions($k)
    if ($got -like '* *' -or $opts -like '* *') { Write-Host "FAIL no split $k -> $got / $opts"; $failed++ }
}
# A 7-letter name or typo is not long enough to be split on a rarer pair (suggesting it is fine)
foreach ($k in @('הואגינה', 'אוספינה', 'ולאישתו')) {
    $got = [HebFixNS.App]::SimulateHeb($k, 2)
    if ($got -like '* *') { Write-Host "FAIL no auto split $k -> $got"; $failed++ }
}
# Auto-correct off: only suggested. An ignored word, an ignored pair and a personal word are not split
[HebFixNS.App]::SetAutoFixForTest($false)
foreach ($c in @(@('ביןמילים', 'בין מילים'), @('נסעתילירושלים', 'נסעתי לירושלים'))) {
    if (([HebFixNS.App]::SimulateHeb($c[0], 2)) -ne '-') { Write-Host "FAIL autofix off: split $($c[0])"; $failed++ }
    if ((([HebFixNS.App]::SimulateOptions($c[0])) -split ',') -notcontains $c[1]) { Write-Host "FAIL autofix off: split not suggested $($c[0])"; $failed++ }
}
[HebFixNS.App]::SetAutoFixForTest($true)
$mine = [HebFixNS.App].GetField('myWords', [Reflection.BindingFlags]'NonPublic, Static').GetValue($null)
foreach ($c in @(@($ignore, 'ביןמילים', 'ביןמילים'), @($ignore, 'בין מילים', 'ביןמילים'), @($mine, 'ביןמילים', 'ביןמילים'),
        @($ignore, 'נסעתילירושלים', 'נסעתילירושלים'), @($mine, 'נסעתילירושלים', 'נסעתילירושלים'))) {
    [void]$c[0].Add($c[1])
    $got = [HebFixNS.App]::SimulateHeb($c[2], 2)
    if ($got -like '* *') { Write-Host "FAIL split although listed $($c[1]) -> $got"; $failed++ }
    [void]$c[0].Remove($c[1])
}
# The fix counter tells context fixes (עם/אם) from spelling ones
$dp = [HebFixNS.App].GetMethod('DecidePlain', [Reflection.BindingFlags]'NonPublic, Static')
foreach ($c in @(@('אם', 'ביחד', $true), @('תעות', $null, $false))) {
    $a = New-Object 'object[]' 8; $a[0] = 'zzz'; $a[1] = $c[0]; $a[2] = $false; $a[3] = 2; $a[4] = $c[1]; $a[6] = ' '
    $fix = $dp.Invoke($null, $a)
    if (-not $fix -or $a[7].Grammar -ne $c[2]) { Write-Host "FAIL counter kind $($c[1]) $($c[0])"; $failed++ }
}
# Fix counter: reads stats.txt (dates and numbers only) and draws the statistics window to a picture
$st = [IO.Path]::GetTempFileName(); $png = [IO.Path]::ChangeExtension($st, '.png')
[IO.File]::WriteAllText($st, "since=2026-01-01`n2026-01-01 5 3 1 0`nbad line`n2026-01-02 2 x 0 1`n")
try {
    [HebFixNS.App]::SaveStatsPreview($png, (Join-Path (Split-Path $PSScriptRoot -Parent) 'src\Rubik-Medium.ttf'), $st)
    if (-not (Test-Path $png) -or (Get-Item $png).Length -lt 1000) { Write-Host 'FAIL stats: no picture'; $failed++ }
} catch { Write-Host "FAIL stats: $($_.Exception.Message)"; $failed++ }
Remove-Item $st, $png -ErrorAction SilentlyContinue
# Offensive words are ignored. An innocent word stands in for one. Keep these last: the word stays listed
$keys = ',zfur,' # תזכורת typed on the English layout
if (([HebFixNS.App]::Simulate($keys, $true, 2)) -ne 'תזכורת') { Write-Host 'FAIL keys of the stand-in word'; $failed++ }
[HebFixNS.App]::AddRudeForTest('תזכורת')
if (-not [HebFixNS.App]::RudeForTest('תזכורת')) { Write-Host 'FAIL stand-in word not listed'; $failed++ }
if (([HebFixNS.App]::SimulateHeb('תסכורת', 2)) -eq 'spell:תזכורת') { Write-Host 'FAIL a typo was fixed to a listed word'; $failed++ }
if ((([HebFixNS.App]::SimulateOptions('תסכורת')) -split ',') -contains 'תזכורת') { Write-Host 'FAIL a listed word was suggested'; $failed++ }
if (([HebFixNS.App]::Simulate($keys, $true, 2)) -ne '-') { Write-Host 'FAIL a listed word was converted'; $failed++ }
if (([HebFixNS.App]::SimulateHeb('תזכורת', 2)) -ne '-') { Write-Host 'FAIL a listed word was changed'; $failed++ }
if ($failed) { throw "$failed detection test(s) failed" }
Write-Host 'Detection tests passed'
