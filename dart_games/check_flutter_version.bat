@echo off
setlocal

REM ============================================================
REM Flutter SDK Version Check - check_flutter_version.bat
REM ============================================================
REM Thin wrapper around check_flutter_version.ps1, which holds the
REM required version and the logic. Exits 1 if the Flutter SDK on
REM PATH is older than the required version.
REM
REM Usage:
REM   check_flutter_version.bat            check only
REM   check_flutter_version.bat -Upgrade   if older, move the SDK to
REM                                        exactly the required version
REM
REM install_service.bat and update_service.bat call it with -Upgrade
REM before they stop or replace anything, so a failure leaves the
REM running service untouched.
REM ============================================================

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0check_flutter_version.ps1" %*
if errorlevel 1 (
    endlocal
    exit /b 1
)

endlocal
exit /b 0
