@echo off
setlocal

REM ============================================================
REM Flutter SDK Version Check - check_flutter_version.bat
REM ============================================================
REM Exits 1 if the Flutter SDK on PATH is older than the version
REM this code needs. Called by install_service.bat and
REM update_service.bat before they stop or replace anything, so an
REM out-of-date kiosk fails early with the service still running.
REM
REM Why a minimum exists:
REM   - the app imports package:material_ui (Flutter 3.47+ era), and
REM   - the server is built with `dart build cli`, needed because the
REM     sqlite3 package bundles SQLite through a build hook.
REM
REM Keep MIN_FLUTTER in step with the SDK the project is tested on.
REM ============================================================

set MIN_FLUTTER=3.50.1

powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference = 'Stop';" ^
  "try { $v = (flutter --version --machine 2>$null | Out-String | ConvertFrom-Json).frameworkVersion } catch { $v = $null };" ^
  "if (-not $v) { Write-Host '  ERROR: could not read the Flutter version (is flutter on PATH?)'; exit 1 };" ^
  "if ([version]$v -lt [version]'%MIN_FLUTTER%') {" ^
  "  Write-Host ('  ERROR: Flutter ' + $v + ' found; ' + '%MIN_FLUTTER%' + ' or newer is required.');" ^
  "  Write-Host '  Upgrade it first:  flutter upgrade';" ^
  "  exit 1 };" ^
  "Write-Host ('  Flutter ' + $v + ' OK (minimum ' + '%MIN_FLUTTER%' + ')')"
if errorlevel 1 (
    endlocal
    exit /b 1
)

endlocal
exit /b 0
