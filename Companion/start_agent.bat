@echo off
rem ============================================================
rem  GhostRoute Desktop Bridge - one click launcher (Windows)
rem  Double click this file. It will:
rem    1) find a Python 3.9+ interpreter
rem    2) install pymobiledevice3 on first run
rem    3) add the inbound firewall rule for TCP 8765
rem    4) start the bridge and show the address to type in the app
rem
rem  Extra args are passed to the agent, e.g.:
rem    start_agent.bat --backend mock
rem    start_agent.bat --doctor
rem
rem  If your Python is somewhere unusual, set GHOSTROUTE_PY first:
rem    set GHOSTROUTE_PY=C:\path\to\python.exe
rem ============================================================
setlocal EnableExtensions
chcp 65001 >nul
cd /d "%~dp0"
title GhostRoute Bridge
set "PYTHONIOENCODING=utf-8"

echo ============================================================
echo   GhostRoute  Desktop Bridge
echo ============================================================
echo.

call :find_python
if not defined PY goto :no_python

echo [1/4] Python = %PY%
"%PY%" --version
"%PY%" -c "import sys;raise SystemExit(0 if sys.version_info>=(3,9) else 1)" >nul 2>nul
if errorlevel 1 goto :old_python

if /I "%~1"=="--doctor" goto :doctor_mode

echo.
echo [2/4] Dependencies
call :ensure_deps
if errorlevel 1 exit /b 1

echo.
echo [3/4] Firewall rule for TCP 8765
call :ensure_firewall

echo.
echo [4/4] Starting bridge
echo ------------------------------------------------------------
"%PY%" ghostroute_agent.py --info
echo ------------------------------------------------------------
echo   Keep this window open while using the app.
echo   Press Ctrl+C to stop the bridge.
echo ------------------------------------------------------------
echo.

"%PY%" ghostroute_agent.py %*
set "CODE=%ERRORLEVEL%"

echo.
echo Bridge exited with code %CODE%.
if not "%CODE%"=="0" echo Tip: run  start_agent.bat --doctor  for a checklist.
echo.
pause
exit /b %CODE%


rem ------------------------------------------------------------
rem  helpers
rem ------------------------------------------------------------

:find_python
set "PY="
set "PY_OLD="

rem 0) explicit override
if not defined GHOSTROUTE_PY goto :fp_path
set "PY=%GHOSTROUTE_PY%"
set "PY=%PY:"=%"
if exist "%PY%" goto :fp_check
echo  [!!] GHOSTROUTE_PY does not exist: %PY%
set "PY="

:fp_path
rem 1) known-good versions first: 3.11 ~ 3.13. Newer ones (3.14/3.15)
rem    often have no prebuilt wheels for pymobiledevice3's dependencies.
for %%V in (3.11 3.12 3.13) do call :try_py %%V
if defined PY goto :fp_check

rem 2) python on PATH, accepted only in the 3.9 ~ 3.13 range
python -c "import sys;raise SystemExit(0 if (3,9)<=sys.version_info[:2]<(3,14) else 1)" >nul 2>nul
if errorlevel 1 goto :fp_too_new
for /f "delims=" %%P in ('python -c "import sys;print(sys.executable)"') do set "PY=%%P"
if defined PY goto :fp_check

:fp_too_new
python -c "import sys;raise SystemExit(0 if sys.version_info>=(3,14) else 1)" >nul 2>nul
if not errorlevel 1 echo        note: python on PATH is 3.14+ (too new), skipped

rem 3) common per-user install locations (python.org / PyCharm / VS)
for %%V in (311 312 313 310 39) do call :try_dir %%V
if defined PY goto :fp_check

rem 4) py launcher for the older good versions
for %%V in (3.10 3.9) do call :try_py %%V
if defined PY goto :fp_check

rem 5) nothing usable; remember an old python for a clearer message
python --version >nul 2>nul
if not errorlevel 1 set "PY_OLD=python"
exit /b 0

:fp_check
if exist "%PY%" exit /b 0
set "PY="
exit /b 0

:try_py
if defined PY exit /b 0
py -%1 -c "import sys;raise SystemExit(0 if sys.version_info>=(3,9) else 1)" >nul 2>nul
if errorlevel 1 exit /b 0
for /f "delims=" %%P in ('py -%1 -c "import sys;print(sys.executable)" 2^>nul') do set "PY=%%P"
exit /b 0

:try_dir
if defined PY exit /b 0
if exist "%LOCALAPPDATA%\Programs\Python\Python%1\python.exe" set "PY=%LOCALAPPDATA%\Programs\Python\Python%1\python.exe"
exit /b 0

:ensure_deps
if defined GHOSTROUTE_SKIP_DEPS (
  echo        skipped by GHOSTROUTE_SKIP_DEPS
  exit /b 0
)
"%PY%" -c "import pymobiledevice3" >nul 2>nul
if not errorlevel 1 (
  echo        pymobiledevice3 OK
  exit /b 0
)
echo        installing pymobiledevice3, first run only ...
"%PY%" -m pip install --disable-pip-version-check -U pymobiledevice3
if not errorlevel 1 goto :deps_ok
echo        PyPI seems slow/blocked, retrying with Tsinghua mirror ...
"%PY%" -m pip install --disable-pip-version-check -U -i https://pypi.tuna.tsinghua.edu.cn/simple pymobiledevice3
if not errorlevel 1 goto :deps_ok

echo.
echo  [X] pip install failed. Run one of these manually, then try again:
echo      "%PY%" -m pip install -U pymobiledevice3
echo      "%PY%" -m pip install -U -i https://pypi.tuna.tsinghua.edu.cn/simple pymobiledevice3
echo.
echo      Behind a proxy? set HTTPS_PROXY=http://127.0.0.1:7890 first.
echo.
pause
exit /b 1

:deps_ok
echo        pymobiledevice3 installed
exit /b 0

:ensure_firewall
if defined GHOSTROUTE_SKIP_FIREWALL (
  echo        skipped by GHOSTROUTE_SKIP_FIREWALL
  exit /b 0
)
netsh advfirewall firewall show rule name="GhostRoute 8765" >nul 2>nul
if not errorlevel 1 (
  echo        already exists
  exit /b 0
)
echo        adding rule, Windows may ask for Administrator ...
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Start-Process -Verb RunAs -Wait -WindowStyle Hidden -FilePath netsh -ArgumentList 'advfirewall','firewall','add','rule','name=GhostRoute 8765','dir=in','action=allow','protocol=TCP','localport=8765' -ErrorAction Stop } catch { exit 1 }" >nul 2>nul
netsh advfirewall firewall show rule name="GhostRoute 8765" >nul 2>nul
if errorlevel 1 (
  echo        NOT added - allow TCP 8765 manually, or run this file as Administrator
) else (
  echo        added
)
exit /b 0

:no_python
echo  [X] No usable Python found.
echo.
if defined PY_OLD (
  echo      Found %PY_OLD%:
  %PY_OLD% --version
  echo      pymobiledevice3 requires Python 3.9 or newer.
) else (
  echo      Python is not installed, or not on PATH.
)
echo.
echo      Install Python 3.11 from:
echo        https://www.python.org/downloads/windows/
echo      During setup, check "Add python.exe to PATH".
echo.
echo      Already installed it elsewhere? Point this script at it:
echo        set GHOSTROUTE_PY=C:\path\to\python.exe
echo        start_agent.bat
echo.
pause
exit /b 1

:old_python
echo.
echo  [X] %PY% is too old. pymobiledevice3 requires Python 3.9 or newer.
echo      Install Python 3.11 from:
echo        https://www.python.org/downloads/windows/
echo.
pause
exit /b 1

:doctor_mode
echo.
"%PY%" ghostroute_agent.py --doctor
set "DCODE=%ERRORLEVEL%"
echo.
pause
exit /b %DCODE%
