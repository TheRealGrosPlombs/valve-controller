@echo off
rem Valve Controller - serve this folder on http://127.0.0.1:8765/ and open it
rem in Chrome or Edge (Web Serial needs a Chromium browser).
rem
rem Server: Python if it actually runs, otherwise the built-in PowerShell server
rem (serve.ps1). No execution-policy change is needed: PowerShell is called with
rem -ExecutionPolicy Bypass, so this works on a fresh Windows 10/11.
setlocal EnableExtensions
cd /d "%~dp0"

rem --- find a Chromium-based browser -----------------------------------------
set "BROWSER="
for %%P in (
  "%ProgramFiles%\Google\Chrome\Application\chrome.exe"
  "%ProgramFiles(x86)%\Google\Chrome\Application\chrome.exe"
  "%LocalAppData%\Google\Chrome\Application\chrome.exe"
  "%ProgramFiles%\Microsoft\Edge\Application\msedge.exe"
  "%ProgramFiles(x86)%\Microsoft\Edge\Application\msedge.exe"
) do if not defined BROWSER if exist "%%~P" set "BROWSER=%%~P"

set "URL=http://127.0.0.1:8765/"
set "STARTED="

rem --- page folder: this folder (laptop package) or .\web (repo checkout) ---
set "DIR=%~dp0."
if not exist "%~dp0index.html" if exist "%~dp0web\index.html" set "DIR=%~dp0web"

rem --- Python only if it actually runs ----------------------------------------
rem A fresh Windows 10/11 has a "python.exe" Microsoft Store stub in WindowsApps
rem that "where python" finds but that cannot start a server. Running
rem   python -c "import sys"
rem fails on that stub, so we use that as the test instead of "where".
set "PY="
py -3 -c "import sys" >nul 2>nul && set "PY=py -3"
if not defined PY (
  python -c "import sys" >nul 2>nul && set "PY=python"
)

if defined PY (
  start "Valve Controller server" /min %PY% -m http.server 8765 --bind 127.0.0.1 --directory "%DIR%"
  set "STARTED=1"
)

rem --- fallback: PowerShell static server (always present on Windows) --------
if not defined STARTED if exist "%~dp0serve.ps1" (
  start "Valve Controller server" /min powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0serve.ps1" -Port 8765
  set "STARTED=1"
)

if defined STARTED (
  rem wait until 127.0.0.1:8765 accepts connections (up to ~12 s)
  powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "for ($i = 0; $i -lt 48; $i++) { try { $c = New-Object Net.Sockets.TcpClient; $c.Connect('127.0.0.1', 8765); $c.Close(); exit 0 } catch { Start-Sleep -Milliseconds 250 } }; exit 1"
  if errorlevel 1 (
    echo The local server did not start - opening index.html directly.
    set "URL=%~dp0index.html"
  )
)

rem --- open the page -----------------------------------------------------------
if defined BROWSER (
  start "" "%BROWSER%" "%URL%"
) else (
  start "" "%URL%"
)
echo Opened %URL%
endlocal
