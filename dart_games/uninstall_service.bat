@echo off
setlocal

REM ============================================================
REM Dart Games - Uninstall Windows Service
REM ============================================================
REM Stops and removes the DartGamesServer service and deletes
REM dart-games-service.xml (it holds the service password). Leaves the
REM built program, web app, data, backups and logs in place.
REM
REM Asks for administrator rights itself. Straight-line commands only
REM (no goto / call :label), so line endings cannot break it.
REM ============================================================

net session >nul 2>&1
if errorlevel 1 (
    echo Asking Windows for administrator rights...
    set "DG_SELF=%~f0"
    powershell -NoProfile -Command "Start-Process -FilePath $env:DG_SELF -Verb RunAs"
    exit /b
)

set "SERVICE_ID=DartGamesServer"
set "WINSW_EXE=%~dp0dart-games-service.exe"
set "WINSW_XML=%~dp0dart-games-service.xml"
set "DG_RESULT=0"

if not exist "%WINSW_EXE%" echo ERROR: WinSW not found: "%WINSW_EXE%"
if not exist "%WINSW_EXE%" echo You can still remove the service with:  sc delete %SERVICE_ID%
if not exist "%WINSW_EXE%" set "DG_RESULT=1"

if "%DG_RESULT%"=="0" echo Stopping %SERVICE_ID%...
if "%DG_RESULT%"=="0" "%WINSW_EXE%" stop >nul 2>&1
if "%DG_RESULT%"=="0" echo Uninstalling %SERVICE_ID%...
if "%DG_RESULT%"=="0" "%WINSW_EXE%" uninstall
if "%DG_RESULT%"=="0" if errorlevel 1 set "DG_RESULT=1"
if "%DG_RESULT%"=="1" echo ERROR: the service was not removed - see the messages above.

REM The XML contains the service password: delete it once the service is gone.
if "%DG_RESULT%"=="0" if exist "%WINSW_XML%" echo Deleting dart-games-service.xml (it contained the service password)...
if "%DG_RESULT%"=="0" if exist "%WINSW_XML%" del /f /q "%WINSW_XML%"

if "%DG_RESULT%"=="0" echo.
if "%DG_RESULT%"=="0" echo Service '%SERVICE_ID%' removed.
if "%DG_RESULT%"=="0" echo The program, web app, data, backups and logs are still on disk.

pause
endlocal & exit /b %DG_RESULT%
