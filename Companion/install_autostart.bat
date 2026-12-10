@echo off
rem ============================================================
rem  Install GhostRoute bridge into the user's Startup folder.
rem  The bridge will start minimized (window in taskbar) at logon.
rem  Close that window to stop it.
rem ============================================================
setlocal
chcp 65001 >nul
cd /d "%~dp0"

set "STARTUP=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup"
set "LNK=%STARTUP%\GhostRoute Bridge.lnk"

echo Installing autostart ...
echo   target: %~dp0start_agent.bat
echo.

powershell -NoProfile -ExecutionPolicy Bypass -Command "$ws = New-Object -ComObject WScript.Shell; $s = $ws.CreateShortcut('%LNK%'); $s.TargetPath = '%~dp0start_agent.bat'; $s.WorkingDirectory = '%~dp0'; $s.WindowStyle = 7; $s.Description = 'GhostRoute desktop bridge'; $s.Save()" >nul 2>nul

if exist "%LNK%" (
  echo  [OK] Autostart installed.
  echo       %LNK%
  echo.
  echo       Remove it any time with uninstall_autostart.bat.
) else (
  echo  [X] Could not create the shortcut.
  echo      Create it manually: Win+R -^> shell:startup -^> paste a shortcut of start_agent.bat
)
echo.
pause
