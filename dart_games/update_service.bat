@echo off
setlocal enabledelayedexpansion

REM ============================================================
REM Dart Games - Update Running Service
REM ============================================================
REM Prompts you to pick a branch from origin, checks it out,
REM pulls, recompiles the server, rebuilds the Flutter web app,
REM and restarts the DartGamesServer service.
REM
REM Safety net: once the service is stopped, the running build and
REM all data are copied to backups\<timestamp>\ (service_backup.ps1).
REM If any later step fails, or the new build does not answer after
REM starting, the backup is restored and the old build restarted
REM automatically. rollback_service.bat restores a backup by hand.
REM
REM Run as Administrator. Assumes install_service.bat has been
REM run successfully at least once.
REM ============================================================

set SERVICE_ID=DartGamesServer
set REPO_DIR=%~dp0
if "%REPO_DIR:~-1%"=="\" set REPO_DIR=%REPO_DIR:~0,-1%
set SERVER_DIR=%REPO_DIR%\server
set WINSW_EXE=%REPO_DIR%\dart-games-service.exe
set WINSW_XML=%REPO_DIR%\dart-games-service.xml
REM Must match SERVER_EXE in install_service.bat.
set SERVER_EXE=%SERVER_DIR%\build\cli\bundle\bin\server.exe
set BACKUP_PS1=powershell -NoProfile -ExecutionPolicy Bypass -File "%REPO_DIR%\service_backup.ps1" -RepoDir "%REPO_DIR%"
set "BACKUP_DIR="

net session >nul 2>&1
if errorlevel 1 (
    echo ERROR: This script must be run as Administrator.
    call :hold
    exit /b 1
)

if not exist "%WINSW_EXE%" (
    echo ERROR: Service does not appear to be installed.
    echo Run install_service.bat first.
    call :hold
    exit /b 1
)

echo.
echo [1/5] Choosing branch and pulling latest code...
pushd "%REPO_DIR%\.."

REM ---- Fetch every ref from origin so the branch menu is current ----
echo   Fetching remote refs...
git fetch --all --prune
if errorlevel 1 ( echo ERROR: git fetch failed. & popd & call :hold & exit /b 1 )

REM ---- Record the currently-checked-out branch to use as default ----
set "CURRENT_BRANCH="
for /f "usebackq tokens=*" %%B in (`git branch --show-current 2^>nul`) do set "CURRENT_BRANCH=%%B"

REM ---- Build a numbered list of branches available on origin ----
REM     Skips the 'origin/HEAD' symbolic ref; each remaining branch
REM     is offered as an option. The current branch (if it matches
REM     an origin/ ref) is flagged and becomes the default when the
REM     operator just hits Enter.
set /a _BRANCH_COUNT=0
set "_DEFAULT_CHOICE="
echo.
echo Available branches on origin:
REM     Do NOT caret-escape the parens in --format. Inside a `for /f`
REM     backtick set the carets are NOT consumed, so git receives a
REM     literal "%^(refname:short^)" and echoes the placeholder back
REM     verbatim instead of expanding it. Plain double quotes are
REM     enough to protect the parens from the `in (...)` parser.
REM     `strip=3` drops "refs/remotes/origin/", leaving the bare
REM     branch name, so no substring surgery is needed afterwards.
for /f "usebackq tokens=*" %%B in (`git for-each-ref --format="%%(refname:strip=3)" "refs/remotes/origin/*"`) do (
    set "_LOCAL=%%B"
    REM origin/HEAD is a symbolic ref pointing at the default branch,
    REM not a checkout-able branch of its own - skip it. (With
    REM refname:short it would have shortened to plain "origin" and
    REM slipped past this filter.)
    if /i not "!_LOCAL!"=="HEAD" (
        set /a _BRANCH_COUNT+=1
        set "_BRANCH_!_BRANCH_COUNT!=!_LOCAL!"
        if /i "!_LOCAL!"=="!CURRENT_BRANCH!" (
            echo   [!_BRANCH_COUNT!] !_LOCAL!  ^(current^)
            set "_DEFAULT_CHOICE=!_BRANCH_COUNT!"
        ) else (
            echo   [!_BRANCH_COUNT!] !_LOCAL!
        )
    )
)

if !_BRANCH_COUNT! equ 0 (
    echo ERROR: No branches found on origin. Is the remote configured?
    popd
    call :hold
    exit /b 1
)

echo.
if defined _DEFAULT_CHOICE (
    set "_CHOICE="
    set /p "_CHOICE=Choose a branch number [!_DEFAULT_CHOICE!]: "
    if "!_CHOICE!"=="" set "_CHOICE=!_DEFAULT_CHOICE!"
) else (
    set "_CHOICE="
    set /p "_CHOICE=Choose a branch number: "
    if "!_CHOICE!"=="" (
        echo ERROR: No branch chosen.
        popd
        call :hold
        exit /b 1
    )
)

REM ---- Look up the chosen number in _BRANCH_<N> ----
set "_TARGET_BRANCH=!_BRANCH_%_CHOICE%!"
if "!_TARGET_BRANCH!"=="" (
    REM Delayed-expansion form for the array index lookup.
    call set "_TARGET_BRANCH=%%_BRANCH_!_CHOICE!%%"
)
if "!_TARGET_BRANCH!"=="" (
    echo ERROR: Invalid choice '!_CHOICE!'.
    popd
    call :hold
    exit /b 1
)

echo   Selected: !_TARGET_BRANCH!

REM ---- Switch branches if needed ----
REM     `git checkout <branch>` creates a local tracking branch on
REM     first use when a matching remote-only ref exists (default git
REM     2.x behaviour). If the working tree has local edits that
REM     would conflict, this fails loudly and we bail — the operator
REM     needs to resolve manually rather than have us discard work.
if /i not "!_TARGET_BRANCH!"=="!CURRENT_BRANCH!" (
    echo   Switching from !CURRENT_BRANCH! to !_TARGET_BRANCH!...
    git checkout !_TARGET_BRANCH!
    if errorlevel 1 (
        echo ERROR: git checkout failed.
        echo Local changes may prevent switching. Resolve with:
        echo   git status
        popd
        call :hold
        exit /b 1
    )
)

REM ---- Pull. --ff-only refuses to merge divergent history, which
REM     surfaces a real problem instead of silently making a merge
REM     commit on the kiosk.
echo   Pulling !_TARGET_BRANCH!...
git pull --ff-only
if errorlevel 1 ( echo ERROR: git pull failed. & popd & call :hold & exit /b 1 )
popd

REM ---- Check the Flutter SDK BEFORE stopping the service. Runs after
REM      the pull so the minimum comes from the code being deployed. An
REM      out-of-date SDK fails here with the old version still running.
echo.
echo   Checking Flutter SDK version...
call "%REPO_DIR%\check_flutter_version.bat" -Upgrade
if errorlevel 1 (
    echo   The service was NOT stopped and is still running the old build.
    call :hold
    exit /b 1
)

echo.
echo [2/5] Stopping service and backing up...
"%WINSW_EXE%" stop
REM Ignore errorlevel - service may not be running, that's OK

REM ---- Back up the running build + data while the service is stopped
REM      (a consistent SQLite copy). Nothing has been rebuilt yet, so a
REM      failed backup just restarts the old build and stops here.
%BACKUP_PS1% -Action Backup
if errorlevel 1 (
    echo ERROR: Backup failed - NOT updating. Restarting the current build...
    "%WINSW_EXE%" start
    call :hold
    exit /b 1
)
set /p BACKUP_DIR=<"%REPO_DIR%\backups\last_backup.txt"

echo.
echo [3/5] Recompiling server...
pushd "%SERVER_DIR%"
call dart pub get
if errorlevel 1 ( echo ERROR: dart pub get failed. & popd & goto :rollback )
REM `dart build cli`, not `dart compile exe`: the sqlite3 package bundles
REM SQLite through a build hook, which `dart compile` refuses. Output is
REM build\cli\bundle\bin\server.exe with sqlite3.dll in bundle\lib\.
REM It deletes build\cli first, which is why the service is stopped above.
call dart build cli -t bin\server.dart -o build\cli
if errorlevel 1 ( echo ERROR: dart build cli failed. & popd & goto :rollback )
popd

REM ---- Point the service at the bundled exe. Services installed before
REM      the switch to `dart build cli` still name server\bin\server.exe in
REM      their WinSW XML, which would keep running the old build. WinSW
REM      reads the XML on every start, so rewriting <executable> is
REM      enough - no reinstall needed. Set-ServiceExe in
REM      service_backup.ps1 keeps the password-holding file intact.
%BACKUP_PS1% -Action SetExe -Exe "%SERVER_EXE%"
if errorlevel 1 ( echo ERROR: could not update %WINSW_XML%. & goto :rollback )

echo.
echo [4/5] Rebuilding Flutter web app...
pushd "%REPO_DIR%"

REM ---- Which build is currently deployed? Stamped into
REM      build\web\build_number.txt by this script at the end of the
REM      previous successful run. Absent on the first run after this
REM      feature landed, hence the 'unknown' default.
set "PREV_BUILD=unknown"
if exist "build\web\build_number.txt" set /p PREV_BUILD=<build\web\build_number.txt

REM ---- Compute BUILD_NUMBER exactly the way build.bat does
REM      (git rev-list --count HEAD, from inside the repo). This is the
REM      value baked into the bundle via --dart-define and rendered as
REM      "Build N" at the bottom of the Options -> System Settings
REM      sidebar, so it is what the operator verifies against.
set "BUILD_NUMBER="
for /f %%i in ('git rev-list --count HEAD') do set "BUILD_NUMBER=%%i"
if "%BUILD_NUMBER%"=="" set "BUILD_NUMBER=dev"

set "COMMIT_SHORT="
for /f %%i in ('git rev-parse --short HEAD') do set "COMMIT_SHORT=%%i"

echo   Currently deployed: Build %PREV_BUILD%
echo   Building:           Build %BUILD_NUMBER%  ^(commit %COMMIT_SHORT%^)
echo.

if exist "build.bat" (
    call build.bat build web
) else (
    call flutter build web --pwa-strategy=none
)
if errorlevel 1 ( echo ERROR: flutter build web failed. & popd & goto :rollback )

REM ---- Stamp what we just deployed so the next run can report
REM      old -^> new, and so the next backup can say which build and
REM      commit it holds. Lives under build\ which is gitignored.
> "build\web\build_number.txt" echo %BUILD_NUMBER%
> "build\web\commit.txt" echo %COMMIT_SHORT%
popd

echo.
echo [5/5] Starting service...
"%WINSW_EXE%" start
if errorlevel 1 ( echo ERROR: Failed to start service after update. & goto :rollback )

REM ---- "Started" only means the process launched. Wait until the new
REM      build actually answers the API and serves the web app.
%BACKUP_PS1% -Action Health
if errorlevel 1 ( echo ERROR: The new build is not answering. & goto :rollback )

REM ---- Success: keep the newest 3 backups, delete older ones.
%BACKUP_PS1% -Action Prune -Keep 3

REM ---- Summary. Also written to last_update.txt so the details
REM      survive even if the console window is lost.
> "%REPO_DIR%\last_update.txt" (
    echo Dart Games - last service update
    echo.
    echo Branch:   !_TARGET_BRANCH!
    echo Commit:   %COMMIT_SHORT%
    echo Build:    %BUILD_NUMBER%   ^(previous: %PREV_BUILD%^)
    echo.
    echo Verify in the app: Options -^> System Settings, bottom of the
    echo left sidebar. It should read "Build %BUILD_NUMBER%".
)

echo.
echo ============================================================
echo  Update complete. Service is running with new code.
echo ============================================================
echo.
echo    Branch:   !_TARGET_BRANCH!
echo    Commit:   %COMMIT_SHORT%
echo    Build:    %BUILD_NUMBER%      ^(was: %PREV_BUILD%^)
echo.
echo  ------------------------------------------------------------
echo   HOW TO CONFIRM THE UPDATE WORKED
echo  ------------------------------------------------------------
echo    1. Open the app:  http://localhost/
echo    2. Go to  Options  -^>  System Settings
echo    3. Look at the BOTTOM of the left sidebar
echo    4. It must read:
echo.
echo             Build %BUILD_NUMBER%
echo.
REM ---- Only meaningful when the number actually moved. Re-running the
REM      updater with no new commits leaves them equal.
if not "%PREV_BUILD%"=="%BUILD_NUMBER%" (
    echo    Still showing "Build %PREV_BUILD%"? The browser is serving a
    echo    cached bundle - hard-refresh with Ctrl+F5.
    echo.
)
echo    This summary is also saved to:
echo      %REPO_DIR%\last_update.txt
echo ============================================================

endlocal
call :hold
exit /b 0

REM ============================================================
REM  :rollback - an update step failed after the service was
REM  stopped. Restore the backup taken in step 2 (program, web app
REM  and data - only the failed build can have written to the data
REM  since), restart the old build and check that it answers.
REM ============================================================
:rollback
echo.
%BACKUP_PS1% -Action AutoRollback -Backup "%BACKUP_DIR%"
if errorlevel 1 (
    echo.
    echo ============================================================
    echo  ROLLBACK FAILED - the service may be down.
    echo  Backup: %BACKUP_DIR%
    echo  Run rollback_service.bat, and check logs\service\
    echo ============================================================
) else (
    echo.
    echo ============================================================
    echo  UPDATE FAILED - the kiosk was rolled back and is running
    echo  the previous build. Nothing was lost.
    echo  The code is still at the new commit: fix the problem and
    echo  run update_service.bat again.
    echo ============================================================
)
call :hold
exit /b 1

REM ============================================================
REM  :hold - keep the console window open until a key is pressed.
REM
REM  A bare `pause` is not enough here. `pause` reads stdin, and the
REM  child processes this script runs (`flutter build web`, `dart pub
REM  get`) leave the inherited stdin handle at EOF. `pause` then reads
REM  EOF, returns instantly, and the window vanishes before the
REM  operator can read the summary. Redirecting from CON reattaches
REM  the real console keyboard so it blocks as intended.
REM ============================================================
:hold
echo.
pause <CON
exit /b 0
