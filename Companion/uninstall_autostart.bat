@echo off
rem Removes the GhostRoute bridge shortcut from the Startup folder.
setlocal
chcp 65001 >nul

set "LNK=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\GhostRoute Bridge.lnk"

if exist "%LNK%" (
  del /q "%LNK%"
  echo  [OK] Autostart removed.
) else (
  echo  Autostart was not installed.
)
echo.
pause
