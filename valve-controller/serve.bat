@echo off
rem Valve Controller - serve this folder on http://127.0.0.1:8765/ and open it
rem in Chrome or Edge (Web Serial needs a Chromium browser).
rem Server: Python if installed, otherwise the built-in PowerShell server
rem (serve.ps1). With neither, the page is opened directly as index.html.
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

rem --- prefer Python for the local web server --------------------------------
set "PY="
where py >nul 2>nul && set "PY=py -3"
if not defined PY ( where python >nul 2>nul && set "PY=python" )
if defined PY (
  start "Valve Controller server" /min %PY% -m http.server 8765 --bind 127.0.0.1 --directory "%~dp0."
  set "STARTED=1"
)

rem --- fallback: PowerShell static server (always present on Windows) --------
if not defined STARTED if exist "%~dp0serve.ps1" (
  start "Valve Controller server" /min powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0serve.ps1" -Port 8765
  set "STARTED=1"
)

if defined STARTED (
  rem give the server a moment to come up
  ping -n 3 127.0.0.1 >nul
) else (
  set "URL=%~dp0index.html"
)

rem --- open the page -----------------------------------------------------------
if defined BROWSER (
  start "" "%BROWSER%" "%URL%"
) else (
  start "" "%URL%"
)
echo Opened %URL%
endlocal
