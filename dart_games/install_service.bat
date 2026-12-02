@echo off
setlocal

REM ============================================================
REM Dart Games - Install as Windows Service (via WinSW)
REM ============================================================
REM Builds the server and the Flutter web app, writes the WinSW config
REM and installs + starts the DartGamesServer service on port 80.
REM
REM Prerequisites (one-time):
REM   1. Flutter SDK on PATH as a git checkout (any version - it is
REM      moved to the tested version automatically).
REM   2. WinSW exe placed here:   dart-games-service.exe
REM      Download WinSW-x64.exe from
REM        https://github.com/winsw/winsw/releases
REM      Rename it to:  dart-games-service.exe
REM      Place in:      this dart_games\ folder
REM   3. Python deps verified once (run check_python_deps.bat).
REM
REM Asks for administrator rights itself. Re-run safe: an existing
REM service is backed up (backups\) and then replaced.
REM
REM Update later:  update_kiosk.bat
REM Roll back:     rollback_service.bat
REM Remove:        uninstall_service.bat
REM
REM The work is in install_service_impl.ps1. This file is straight-line
REM commands only, so line endings cannot break it.
REM ============================================================

net session >nul 2>&1
if errorlevel 1 (
    echo Asking Windows for administrator rights...
    set "DG_SELF=%~f0"
    powershell -NoProfile -Command "Start-Process -FilePath $env:DG_SELF -Verb RunAs"
    exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install_service_impl.ps1" -RepoDir "%~dp0."
set "DG_RESULT=%errorlevel%"
if not defined DART_GAMES_NO_PAUSE pause <CON
endlocal & exit /b %DG_RESULT%
