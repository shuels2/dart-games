@echo off
setlocal

REM ============================================================
REM Dart Games - roll the kiosk back to an earlier backup
REM ============================================================
REM Every update backs up the running program, web app, face-landmarks
REM sidecar and all data to backups\<timestamp>\, and rolls back by
REM itself if the update fails. Use this when a problem shows up LATER:
REM it lists the backups, restores the one you pick and restarts the
REM service.
REM
REM You are asked whether to restore the DATA too. Yes undoes every
REM game, player and photo change made since that backup. No keeps
REM today's data - refused if today's data is newer than that backup's
REM program understands.
REM
REM The code folder (git) is not changed.
REM
REM Straight-line commands only: the work is in service_backup.ps1.
REM ============================================================

net session >nul 2>&1
if errorlevel 1 (
    echo Asking Windows for administrator rights...
    set "DG_SELF=%~f0"
    powershell -NoProfile -Command "Start-Process -FilePath $env:DG_SELF -Verb RunAs"
    exit /b
)

echo.
echo ============================================================
echo  Dart Games - roll back to a backup
echo ============================================================
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0service_backup.ps1" -RepoDir "%~dp0." -Action Rollback
set "DG_RESULT=%errorlevel%"
echo.
if "%DG_RESULT%"=="0" echo Done. Check the build number in Options - System Settings.
if not "%DG_RESULT%"=="0" echo Rollback did not complete - see the messages above.
if not defined DART_GAMES_NO_PAUSE pause <CON
endlocal & exit /b %DG_RESULT%
