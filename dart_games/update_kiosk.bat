@echo off
setlocal

REM ============================================================
REM Dart Games - update the kiosk  (double-click this)
REM ============================================================
REM The one script to run for an update. It:
REM   1. asks Windows for administrator rights if it does not have them,
REM   2. saves any local changes in the code folder (git stash - nothing
REM      is deleted) and leaves a branch that no longer exists on origin,
REM   3. hands over to update_service.bat: pick a branch (Enter = the
REM      current one), pull, then the update itself, which builds the new
REM      version while the kiosk keeps running, backs up, switches over,
REM      checks it and rolls back automatically if anything fails.
REM
REM   update_kiosk.bat --check   only runs the checks; changes nothing.
REM
REM Every run is logged to logs\update\. The result is in last_update.txt.
REM
REM Straight-line commands only (no goto / call :label), so this file
REM works whatever line endings git gave it. The last line hands over to
REM update_service.bat without `call`, so this file is never read again
REM after the pull may have replaced it.
REM ============================================================

net session >nul 2>&1
if errorlevel 1 (
    echo Asking Windows for administrator rights...
    set "DG_SELF=%~f0"
    set "DG_ARGS=%*"
    powershell -NoProfile -Command "if ($env:DG_ARGS) { Start-Process -FilePath $env:DG_SELF -ArgumentList $env:DG_ARGS -Verb RunAs } else { Start-Process -FilePath $env:DG_SELF -Verb RunAs }"
    exit /b
)

set "DG_REPO=%~dp0."

if /i "%~1"=="--check" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update_service_impl.ps1" -RepoDir "%DG_REPO%" -Mode Check
    if not defined DART_GAMES_NO_PAUSE pause <CON
    exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update_service_impl.ps1" -RepoDir "%DG_REPO%" -Mode Prepare
if errorlevel 1 (
    echo.
    echo Could not prepare the code folder - see the messages above.
    echo Nothing on the kiosk was changed.
    if not defined DART_GAMES_NO_PAUSE pause <CON
    exit /b 1
)

endlocal & "%~dp0update_service.bat"
