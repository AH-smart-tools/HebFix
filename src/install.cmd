@echo off
chcp 65001 >nul
more < "%~dp0install.ps1:Zone.Identifier" >nul 2>nul && goto blocked
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0install.ps1"
pause
exit /b

:blocked
echo.
echo These files are marked as downloaded from the internet, so Windows will block them.
echo Right-click the ZIP file, choose Properties, tick "Unblock", click OK, and extract it again.
echo.
echo הקבצים מסומנים כקבצים שהורדו מהאינטרנט, ולכן Windows יחסום אותם.
echo לחץ לחיצה ימנית על קובץ ה-ZIP, בחר "מאפיינים", סמן "בטל חסימה", לחץ "אישור" וחלץ את הקבצים שוב.
echo.
pause