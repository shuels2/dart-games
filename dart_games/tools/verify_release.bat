@echo off
REM Release check before a kiosk update - see tools\verify_release.ps1.
REM   tools\verify_release.bat                 everything (about an hour)
REM   tools\verify_release.bat -Skip harness   skip a stage
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0verify_release.ps1" %*
exit /b %errorlevel%
