@echo off
setlocal

REM ============================================================
REM Dart Games - Roll the service back to an earlier backup
REM ============================================================
REM update_service.bat backs up the running build and all data to
REM backups\<timestamp>\ before every update (and rolls back by
REM itself if the update fails). Use this script when a problem
REM shows up LATER: it lists the backups, restores the one you pick
REM and restarts the service.
REM
REM You are asked whether to restore the DATA too. Yes undoes every
REM game, player and photo change made since that backup; No keeps
REM today's data and only puts the old program back.
REM
REM The git checkout is not changed: the next update_service.bat run
REM rebuilds whatever branch you choose there.
REM
REM Run as Administrator.
REM ============================================================

set REPO_DIR=%~dp0
if "%REPO_DIR:~-1%"=="\" set REPO_DIR=%REPO_DIR:~0,-1%

net session >nul 2>&1
if errorlevel 1 (
    echo ERROR: This script must be run as Administrator.
    pause <CON
    exit /b 1
)

echo.
echo ============================================================
echo  Dart Games - Roll back to a backup
echo ============================================================
powershell -NoProfile -ExecutionPolicy Bypass -File "%REPO_DIR%\service_backup.ps1" -RepoDir "%REPO_DIR%" -Action Rollback
if errorlevel 1 (
    echo.
    echo Rollback did not complete - see the messages above.
    pause <CON
    exit /b 1
)

echo.
echo Done. Check the build number in Options -^> System Settings.
pause <CON
endlocal
exit /b 0
