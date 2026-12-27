# HebFix - התקנה למשתמש הנוכחי (לא דורש הרשאות מנהל)
$ErrorActionPreference = 'Stop'

$src = $PSScriptRoot
$dst = Join-Path $env:LOCALAPPDATA 'HebFix'
$ps  = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$script = Join-Path $dst 'HebFix.ps1'
$runArgs = '-NoProfile -STA -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File "' + $script + '"'

# עצירת גרסה שכבר רצה
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -like '*HebFix.ps1*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force }

# העתקת הקבצים
New-Item -ItemType Directory -Force -Path $dst | Out-Null
foreach ($f in 'HebFix.ps1', 'he-freq.txt', 'he-freq-aosp.txt', 'LICENSE-he-freq-aosp.txt', 'he-pairs.txt.gz', 'Rubik-Medium.ttf', 'Rubik-OFL.txt', 'uninstall.ps1', 'uninstall.cmd', 'README.md') {
    Copy-Item -Path (Join-Path $src $f) -Destination $dst -Force
}

# גרסאות קודמות הוסיפו קיצור דרך בתיקיית ההפעלה בלי לשאול - מסירים אותו
Remove-Item -Path (Join-Path ([Environment]::GetFolderPath('Startup')) 'HebFix.lnk') -ErrorAction SilentlyContinue

# קיצור דרך בתפריט התחל בלבד. הפעלה עם Windows נבחרת על ידי המשתמש מתפריט האייקון.
$shell = New-Object -ComObject WScript.Shell
$lnk = $shell.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'HebFix.lnk'))
$lnk.TargetPath = $ps
$lnk.Arguments = $runArgs
$lnk.WorkingDirectory = $dst
$lnk.WindowStyle = 7
$lnk.Description = 'HebFix - תיקון עברית שהוקלדה באנגלית'
$lnk.Save()

Start-Process -FilePath $ps -ArgumentList $runArgs -WorkingDirectory $dst -WindowStyle Hidden
Write-Host "HebFix הותקן ב-$dst ופועל עכשיו."
Write-Host 'כדי שיעלה אוטומטית עם Windows: לחיצה ימנית על האייקון ליד השעון > "הפעל עם Windows".'
