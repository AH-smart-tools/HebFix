# HebFix - הסרה
$dst = Join-Path $env:LOCALAPPDATA 'HebFix'

Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -like '*HebFix.ps1*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force }

foreach ($folder in [Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('Programs')) {
    Remove-Item -Path (Join-Path $folder 'HebFix.lnk') -ErrorAction SilentlyContinue
}
Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'HebFix' -ErrorAction SilentlyContinue
Remove-Item -Path $dst -Recurse -Force -ErrorAction SilentlyContinue
Write-Host 'HebFix הוסר.'
