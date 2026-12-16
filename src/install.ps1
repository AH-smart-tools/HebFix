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
foreach ($f in 'HebFix.ps1', 'uninstall.ps1', 'uninstall.cmd', 'README.md') {
    Copy-Item -Path (Join-Path $src $f) -Destination $dst -Force
}

# קיצורי דרך: הפעלה עם כניסה ל-Windows + תפריט התחל
$shell = New-Object -ComObject WScript.Shell
foreach ($folder in [Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('Programs')) {
    $lnk = $shell.CreateShortcut((Join-Path $folder 'HebFix.lnk'))
    $lnk.TargetPath = $ps
    $lnk.Arguments = $runArgs
    $lnk.WorkingDirectory = $dst
    $lnk.WindowStyle = 7
    $lnk.Description = 'HebFix - תיקון עברית שהוקלדה באנגלית'
    $lnk.Save()
}

Start-Process -FilePath $ps -ArgumentList $runArgs -WindowStyle Hidden
Write-Host "HebFix הותקן ב-$dst ויעלה אוטומטית עם כל כניסה ל-Windows."
