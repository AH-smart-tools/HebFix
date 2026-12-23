# Bulk simulation of the HebFix engine, shown live in a window.
#   powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File build\show-tests.ps1 [-Fast] [-NoWindow] [-Out report.txt] [-Engine other\HebFix.ps1]
# Only the engine and its word lists are read: never the user's my-words / ignore-words, and nothing installed is changed.
param(
    [string]$Engine,     # another HebFix.ps1 to test (default: src\HebFix.ps1)
    [switch]$Fast,       # no delays
    [switch]$NoWindow,   # console only
    [string]$Label = '', # version name shown in the window title
    [string]$Out         # UTF-8 report: totals per category and every wrong case typed|got|expected
)
$ErrorActionPreference = 'Stop'
# Without STA the engine script would start a new hidden process instead of loading
if ([System.Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') { throw 'Run with: powershell.exe -STA' }

$root = Split-Path $PSScriptRoot -Parent
if (-not $Engine) { $Engine = Join-Path $root 'src\HebFix.ps1' }
$Engine = (Resolve-Path -LiteralPath $Engine).ProviderPath
if ($Out) { $Out = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out) }
$data = Split-Path $Engine -Parent
if (-not (Test-Path (Join-Path $data 'he-freq.txt'))) { $data = Join-Path $root 'src' }

# Compile the embedded C# without running the tool (as test.ps1 does)
$env:HEBFIX_TEST = '1'
. $Engine
Remove-Item Env:\HEBFIX_TEST
if (-not ('HebFixNS.App' -as [type])) { throw 'HebFix did not compile' }
if (-not [HebFixNS.Spell]::Init()) { throw 'Hebrew and English spell checkers are not available here' }

# ---------- window ----------
$state = @{ Closed = $false }
$form = $null
if (-not $NoWindow) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()
    $font = New-Object System.Drawing.Font('Segoe UI', 10)
    $boldFont = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
    $markFont = New-Object System.Drawing.Font('Segoe UI Symbol', 10, [System.Drawing.FontStyle]::Bold)

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "בדיקת HebFix $Label".Trim()
    $form.RightToLeft = [System.Windows.Forms.RightToLeft]::Yes
    $form.RightToLeftLayout = $true
    $form.TopMost = $true
    $form.StartPosition = 'CenterScreen'
    $form.Size = New-Object System.Drawing.Size(900, 700)
    $form.Font = $font

    function New-Table($columns) {
        $t = New-Object System.Windows.Forms.ListView
        $t.View = [System.Windows.Forms.View]::Details
        $t.FullRowSelect = $true
        $t.RightToLeft = [System.Windows.Forms.RightToLeft]::Yes
        $t.RightToLeftLayout = $true
        $t.HeaderStyle = [System.Windows.Forms.ColumnHeaderStyle]::Nonclickable
        foreach ($c in $columns) { $p = $c.Split('|'); [void]$t.Columns.Add($p[0], [int]$p[1]) }
        # DoubleBuffered is protected: without it the list flickers while rows are added
        $t.GetType().GetProperty('DoubleBuffered', [Reflection.BindingFlags]'Instance, NonPublic').SetValue($t, $true, $null)
        return $t
    }
    $list = New-Table @('הוקלד|280', 'יצא|240', 'צפוי|240', 'תוצאה|80')
    $list.Dock = 'Fill'
    $summary = New-Table @('קטגוריה|380', 'נבדקו|110', 'נכון|110', 'שגוי|110', 'אחוז הצלחה|130')
    $summary.Dock = 'Bottom'
    $summary.Height = 240
    $summary.Visible = $false
    $header = New-Object System.Windows.Forms.Label
    $header.Dock = 'Top'
    $header.Height = 64
    $header.TextAlign = 'MiddleCenter'
    $header.Font = New-Object System.Drawing.Font('Segoe UI', 13, [System.Drawing.FontStyle]::Bold)
    $header.Text = 'מכין את רשימות המילים...'
    # The Fill control is added first, so the docked ones take their space before it
    $form.Controls.Add($list)
    $form.Controls.Add($summary)
    $form.Controls.Add($header)
    $form.add_FormClosed({ $state.Closed = $true })
    $form.Show()
    [System.Windows.Forms.Application]::DoEvents()
}

# A cell with Hebrew reads right to left, one without reads left to right (punctuation stays on the correct side)
function Format-Cell([string]$text) {
    if ($text -ceq '-') { return 'ללא שינוי' }
    $mark = [string][char]0x200E
    if ($text -match '[א-ת]') { $mark = [string][char]0x200F }
    return $mark + $text + $mark
}

# ---------- data ----------
[HebFixNS.App]::LoadFreq((Join-Path $data 'he-freq.txt'))
[HebFixNS.App]::LoadPairs((Join-Path $data 'he-pairs.txt.gz'))

$flags = [Reflection.BindingFlags]'NonPublic, Static'
function Get-Engine([string]$name) {
    $f = [HebFixNS.App].GetField($name, $flags)
    if (-not $f) { return $null }
    return , $f.GetValue($null)   # the comma keeps a set as one object instead of unrolling it
}
$engKeys = [string](Get-Engine 'EngKeys')
$hebKeys = [string](Get-Engine 'HebKeys')
$enCommonList = [string](Get-Engine 'EnCommonList')
$enCommon = Get-Engine 'EnCommon'
$nunEnglish = Get-Engine 'NunEnglish'   # missing in an older engine
$techWords = Get-Engine 'TechWords'
$acronyms = Get-Engine 'Acronyms'
$knownTypos = Get-Engine 'KnownTypos'
$enFixed = Get-Engine 'EnFixed'
$enValid = [HebFixNS.App].GetMethod('EnValid', $flags)

# Keyboard layout maps. Dictionary[char,char] compares exactly (a PowerShell hashtable ignores case and may merge letters)
$toHeb = New-Object 'System.Collections.Generic.Dictionary[char,char]'
$toEng = New-Object 'System.Collections.Generic.Dictionary[char,char]'
for ($i = 0; $i -lt $engKeys.Length; $i++) {
    $toHeb[$engKeys[$i]] = $hebKeys[$i]
    $toEng[$hebKeys[$i]] = $engKeys[$i]
}
function Convert-Layout([string]$word, $map) {
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $word.ToCharArray()) {
        if ($map.ContainsKey($ch)) { [void]$sb.Append($map[$ch]) } else { [void]$sb.Append($ch) }
    }
    return $sb.ToString()
}

# Every case is: what is shown as typed, the expected result, then what the category passes to the engine
$cases0 = New-Object 'System.Collections.Generic.List[object]'
$cases1 = New-Object 'System.Collections.Generic.List[object]'
$cases2 = New-Object 'System.Collections.Generic.List[object]'
$cases3 = New-Object 'System.Collections.Generic.List[object]'
$cases4 = New-Object 'System.Collections.Generic.List[object]'
$cases5 = New-Object 'System.Collections.Generic.List[object]'
$cases6 = New-Object 'System.Collections.Generic.List[object]'
$cases7 = New-Object 'System.Collections.Generic.List[object]'
$cases8 = New-Object 'System.Collections.Generic.List[object]'

# 0: a short sample, slow enough to follow
foreach ($line in @('הןא|הוא', 'אןלי|אולי', 'כןס|fix', 'גןדל|disk', 'הןרוד|virus', 'שלןם|שלום', 'עןד|עוד', 'בןא|בוא', 'והןא|והוא', 'ןלא|ולא', 'יכןל|יכול', 'איןד|this')) {
    $p = $line.Split('|')
    $cases0.Add(@($p[0], $p[1], $p[0]))
}

# 8: כןס = fix or כוס, decided by the next word. typed|next word as on screen|layout of the next word|expected
if ([HebFixNS.App].GetMethod('SimulateNunNext')) {   # missing in an older engine
    foreach ($line in @(
            'כןס|מים|he|כוס מים', 'כןס|nho|en|כוס מים', 'כןס|קפה|he|כוס קפה', 'כןס|,v|en|כוס תה', 'כןס|יין|he|כוס יין',
            'כןס|בירה|he|כוס בירה', 'עןרך|דין|he|עורך דין', 'עןרך|הדין|he|עורך הדין', 'גןדל|המשפחה|he|גודל המשפחה', 'חשןך|לגמרי|he|חשוך לגמרי',
            'כןס|the|en|-', 'כןס|בקובץ|he|-', 'כןס|הזה|he|-', 'כןס|חדש|he|-', 'גןדל|של|he|-',
            'גןדל|במחשב|he|-', 'גןדל|חדש|he|-', 'הןרוד|על|he|-', 'הןרוד|במחשב|he|-', 'שןר|שחור|he|-')) {
        $p = $line.Split('|')
        $cases8.Add(@("$($p[0]) $($p[1])", $p[3], $p[0], $p[1], ($p[2] -eq 'en')))
    }
}

# 1, 3, 4: Hebrew words of 3+ letters that the spell checker accepts (he-freq.txt is ordered, most frequent first)
$vav = [char]'ו'
$nun = [string][char]'ן'
$read = 0
foreach ($line in [System.IO.File]::ReadLines((Join-Path $data 'he-freq.txt'))) {
    if ($cases1.Count -ge 4000 -and $cases3.Count -ge 4000 -and $cases4.Count -ge 2000) { break }
    $read++
    if (-not $NoWindow -and $read % 500 -eq 0) {
        [System.Windows.Forms.Application]::DoEvents()
        if ($state.Closed) { break }
    }
    if ($line -cnotmatch '^([א-ת]{3,}) \d+') { continue }
    $w = $Matches[1]
    if (-not [HebFixNS.Spell]::HeOk($w)) { continue }
    $i = $w.IndexOf($vav)
    if ($cases1.Count -lt 4000 -and $i -ge 0 -and $i -lt $w.Length - 1) {
        $typed = $w.Substring(0, $i) + $nun + $w.Substring($i + 1)
        $cases1.Add(@($typed, $w, $typed))
    }
    if ($cases3.Count -lt 4000 -and -not $knownTypos.ContainsKey($w)) { $cases3.Add(@($w, '-', $w)) }
    if ($cases4.Count -lt 2000) {
        $keys = Convert-Layout $w $toEng
        $bare = $keys.TrimEnd([char[]]';,.')
        $arg = New-Object 'object[]' 1
        $arg[0] = [string]$keys
        # keys that are an English word or a technical term are supposed to stay English
        if (-not ($enValid.Invoke($null, $arg) -or $enCommon.Contains($bare) -or $techWords.Contains($bare) -or $acronyms.Contains($bare))) {
            $cases4.Add(@($keys, $w, $keys))
        }
    }
}

# 2: English words with an i (the key of ן) typed on the Hebrew layout
$english = New-Object 'System.Collections.Generic.List[string]'
foreach ($w in $enCommonList.Split(' ')) { $english.Add($w) }
if ($nunEnglish) { foreach ($w in $nunEnglish) { $english.Add($w) } }
$seen = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($w in $english) {
    $i = $w.IndexOf([char]'i')
    if ($w.Length -lt 3 -or $i -lt 0 -or $i -ge $w.Length - 1 -or -not $seen.Add($w)) { continue }
    if (-not [HebFixNS.Spell]::EnOk($w)) { continue }
    $typed = Convert-Layout $w $toHeb
    $cases2.Add(@($typed, $w, $typed))
}

# 5: common English words typed right
foreach ($w in $enCommonList.Split(' ')) {
    if (-not $enFixed.ContainsKey($w)) { $cases5.Add(@($w, '-', $w)) }
}

# 6: English grammar. word|previous word|the one before|expected
$grammar = @(
    "ate|have|i|eaten", "ate|already|have|eaten", "went|has||gone", "went|had||gone", "saw|have||seen", "took|has||taken",
    "wrote|have|i|written", "did|have||done", "gave|never|have|given", "gone|of|could|have gone", "went|of|could|have gone",
    "been|of|should|have been", "been|of|would|have been", "made|of|must|have made", "worked|of|might|have worked",
    "apple|a||an apple", "hour|a||an hour", "orange|a||an orange", "honest|a||an honest", "car|an||a car", "dog|an||a dog",
    "dont|||don't", "cant|||can't", "doesnt|||doesn't", "im|||I'm", "i|||I", "alot|||a lot",
    "teh|||the", "recieve|||receive", "seperate|||separate", "definately|||definitely",
    "of|could||-", "course|of|could|-", "of|would||-", "late|of|would|-", "and|a|option|-", "or|a||-", "is|a|vitamin|-", "in|a||-",
    "hour|an||-", "honest|an||-", "university|a||-", "european|a||-", "one|a||-", "mri|an||-", "fbi|an||-", "llm|an||-",
    "apple|an||-", "car|a||-", "umbrella|an||-", "eaten|have||-", "gone|has||-", "ate|i||-", "went|they||-", "course|of||-",
    "hello|||-", "github|||-", "kubectl|||-", "receive|||-", "separate|||-"
)
foreach ($line in $grammar) {
    $p = $line.Split('|')
    $shown = (@($p[2], $p[1], $p[0]) | Where-Object { $_ }) -join ' '
    $cases6.Add(@($shown, $p[3], $p[0], $p[1], $p[2]))
}

# 7: עם/אם and לא/לו (the cases of test.ps1). Pairs: previous word|word|key after it|expected
$pairs = @(
    "ביחד|אם| |ביחד עם", "יחד|אם| |יחד עם", "עם|כן| |אם כן", "ועם|כן| |ואם כן", "עם|כי| |אם כי", "אם|זאת|,|עם זאת",
    "אם|זאת| |-", "מה|אם| |-", "מה|עם| |-", "יחד|עם| |-", "אם|כן| |-"
)
foreach ($line in $pairs) {
    $p = $line.Split('|')
    $cases7.Add(@("$($p[0]) $($p[1])$($p[2])".Trim(), $p[3], 'pair', $p[0], $p[1], $p[2]))
}
# Triples: word before|עם/אם as typed|next word|expected ('?x' = only suggested)
$triples = @(
    "דיברתי|אם|אבא|עם אבא", "נפגשתי|אם|חברים|עם חברים", "שאלתי|עם|הוא|אם הוא", "ביחד|אם|החברים|עם החברים",
    "דיברתי|עם|אבא|-", "לא|יודע|אם|-", "יודע|עם|מי|-", "אני|אם|אתה|-", "|אם|זאת|-", "לא|יודע|עם|?אם",
    "חיים|לו|יגיע|לא יגיע", "אני|לו|יודע|לא יודע", "נתתי|לא|את|לו את", "הוא|לא|אמר|-", "כי|לו|היה|-", "יש|לא|מעט|-",
    "אם|חיים|לו|?לא"
)
foreach ($line in $triples) {
    $p = $line.Split('|')
    $cases7.Add(@("$($p[0]) $($p[1]) $($p[2])".Trim(), $p[3], 'triple', $p[0], $p[1], $p[2]))
}

$categories = @(
    @{ Name = 'דוגמאות'; Cases = $cases0; Run = { param($c) [HebFixNS.App]::SimulateHeb($c[2], 2) }; Delay = 1200 },
    @{ Name = 'כוס או fix: לפי המילה הבאה'; Cases = $cases8; Run = { param($c) [HebFixNS.App]::SimulateNunNext($c[2], $c[3], $c[4]) }; Delay = 1200 },
    @{ Name = 'ן במקום ו'; Cases = $cases1; Run = { param($c) [HebFixNS.App]::SimulateHeb($c[2], 2) } },
    @{ Name = 'אנגלית כשהמקלדת על עברית'; Cases = $cases2; Run = { param($c) [HebFixNS.App]::SimulateHeb($c[2], 2) } },
    @{ Name = 'עברית תקינה'; Cases = $cases3; Run = { param($c) [HebFixNS.App]::SimulateHeb($c[2], 2) } },
    @{ Name = 'עברית כשהמקלדת על אנגלית'; Cases = $cases4; Run = { param($c) [HebFixNS.App]::SimulateEn($c[2], [NullString]::Value, [NullString]::Value) } },
    @{ Name = 'אנגלית תקינה'; Cases = $cases5; Run = { param($c) [HebFixNS.App]::SimulateEn($c[2], [NullString]::Value, [NullString]::Value) } },
    @{ Name = 'דקדוק באנגלית'; Cases = $cases6; Run = { param($c) [HebFixNS.App]::SimulateEn($c[2], $c[3], $c[4]) } },
    @{ Name = 'עם/אם ולא/לו'; Cases = $cases7; Run = {
            param($c)
            if ($c[2] -eq 'pair') { [HebFixNS.App]::SimulatePair($c[3], $c[4], $c[5]) }
            else { [HebFixNS.App]::SimulateTriple($c[3], $c[4], $c[5], ' ') }
        } }
)

# ---------- run ----------
$SlowCases = 25   # per category: shown one at a time
$SlowDelay = 350  # ms

function Add-Row($case, [string]$got, [bool]$passed) {
    $item = New-Object System.Windows.Forms.ListViewItem((Format-Cell $case[0]))
    $item.UseItemStyleForSubItems = $false
    [void]$item.SubItems.Add((Format-Cell $got))
    [void]$item.SubItems.Add((Format-Cell $case[1]))
    $mark = [string][char]0x2713
    $color = [System.Drawing.Color]::Green
    if (-not $passed) { $mark = [string][char]0x2717; $color = [System.Drawing.Color]::Red }
    $cell = $item.SubItems.Add($mark)
    $cell.ForeColor = $color
    $cell.Font = $markFont
    [void]$list.Items.Add($item)
    $item.EnsureVisible()
}

$results = New-Object 'System.Collections.Generic.List[object]'
foreach ($cat in $categories) {
    if ($state.Closed) { break }
    $result = @{ Name = $cat.Name; Total = 0; Good = 0; Wrong = (New-Object 'System.Collections.Generic.List[string]') }
    $results.Add($result)
    if ($NoWindow) { Write-Host "$($cat.Name): $($cat.Cases.Count)" }
    else {
        $item = New-Object System.Windows.Forms.ListViewItem($cat.Name)
        $item.Font = $boldFont
        $item.BackColor = [System.Drawing.Color]::Gainsboro
        [void]$list.Items.Add($item)
        $item.EnsureVisible()
    }
    $delay = $SlowDelay
    if ($cat.Delay) { $delay = $cat.Delay }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    foreach ($case in $cat.Cases) {
        $got = [string](& $cat.Run $case)
        if ($got.StartsWith('spell:', [StringComparison]::Ordinal)) { $got = $got.Substring(6) }
        $passed = [string]::Equals($got, [string]$case[1], [StringComparison]::Ordinal)
        $result.Total++
        if ($passed) { $result.Good++ } else { $result.Wrong.Add("$($case[0])|$got|$($case[1])") }
        if ($NoWindow) { continue }

        $slow = $result.Total -le $SlowCases
        if ($slow -or -not $passed) { Add-Row $case $got $passed }
        if ($slow -or $result.Total % 50 -eq 0 -or $result.Total -eq $cat.Cases.Count -or $clock.ElapsedMilliseconds -ge 200) {
            $header.Text = "$($cat.Name)  ($($result.Total) מתוך $($cat.Cases.Count))`r`nנכון: $($result.Good)    שגוי: $($result.Wrong.Count)"
            [System.Windows.Forms.Application]::DoEvents()
            if ($slow -and -not $Fast) {
                $wait = [System.Diagnostics.Stopwatch]::StartNew()
                while ($wait.ElapsedMilliseconds -lt $delay -and -not $state.Closed) {
                    Start-Sleep -Milliseconds 15
                    [System.Windows.Forms.Application]::DoEvents()
                }
            }
            $clock.Reset(); $clock.Start()
            if ($state.Closed) { break }
        }
    }
    if ($NoWindow) {
        Write-Host "  correct: $($result.Good)  wrong: $($result.Wrong.Count)"
        foreach ($line in $result.Wrong) { Write-Host "    $line" }
    }
}

# ---------- summary ----------
if ($Out) {
    $report = New-Object System.Text.StringBuilder
    [void]$report.AppendLine("HebFix simulation: $Engine")
    if ($state.Closed) { [void]$report.AppendLine('Stopped before the end (window closed): partial results') }
    [void]$report.AppendLine()
    foreach ($r in $results) { [void]$report.AppendLine("$($r.Name): total $($r.Total), correct $($r.Good), wrong $($r.Wrong.Count)") }
    foreach ($r in $results) {
        if (-not $r.Wrong.Count) { continue }
        [void]$report.AppendLine()
        [void]$report.AppendLine("== $($r.Name) (typed|got|expected)")
        foreach ($line in $r.Wrong) { [void]$report.AppendLine($line) }
    }
    [System.IO.File]::WriteAllText($Out, $report.ToString(), (New-Object System.Text.UTF8Encoding($true)))
}
if (-not $NoWindow -and -not $state.Closed) {
    $total = 0; $good = 0
    foreach ($r in $results) { $total += $r.Total; $good += $r.Good }
    $rows = $results.ToArray() + @{ Name = 'סך הכל'; Total = $total; Good = $good }
    foreach ($r in $rows) {
        $item = New-Object System.Windows.Forms.ListViewItem($r.Name)
        $percent = '-'
        if ($r.Total) { $percent = (Format-Cell ('{0:N1}%' -f (100.0 * $r.Good / $r.Total))) }
        foreach ($v in @($r.Total, $r.Good, ($r.Total - $r.Good), $percent)) { [void]$item.SubItems.Add([string]$v) }
        [void]$summary.Items.Add($item)
    }
    $header.Text = "הבדיקה הסתיימה`r`nנכון: $good    שגוי: $($total - $good)"
    $summary.Visible = $true
    if ($list.Items.Count) { $list.EnsureVisible($list.Items.Count - 1) }
    [System.Windows.Forms.Application]::Run($form)   # stays open until the window is closed
}
