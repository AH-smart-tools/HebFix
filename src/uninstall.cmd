@echo off
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0uninstall.ps1"
pause
