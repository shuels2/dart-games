# ============================================================
# Dart Games - update the kiosk service (update_service_impl.ps1)
# ============================================================
# Started by update_service.bat after it has pulled the new code, or by
# update_kiosk.bat. Do not run the steps by hand.
#
#   -Mode Update   (default) the update described below
#   -Mode Check    preflight only; changes nothing
#   -Mode Prepare  before the pull (update_kiosk.bat): stash local
#                  changes, leave a branch that no longer exists on origin
#
# The update, in order. Steps 1-4 leave the running kiosk untouched; a
# failure there just stops. From step 6 on, any failure restores the
# backup taken in step 6 and restarts the old build.
#   1. Preflight      admin, folder path, tools, disk, network, service
#   2. Flutter        move the SDK to the tested version if older
#   3. Build          server + web app into staging folders
#   4. Trial run      start the staged build on a spare port with a copy
#                     of the data and check it
#   5. Snapshot       players / games played / face landmarks from the
#                     running build, to compare afterwards
#   6. Backup         stop the service, back up program, web, sidecar, data
#   7. Swap           staged build into place, service config updated
#   8. Start + check  new build number served, counts not lower, face
#                     landmarks still working if they worked before
# Every run is logged to logs\update\<timestamp>.log; the summary goes to
# last_update.txt, also when the update fails.
# ============================================================
param(
    [Parameter(Mandatory = $true)][string]$RepoDir,
    [string]$Branch = '',
    [ValidateSet('Update', 'Check', 'Prepare')][string]$Mode = 'Update'
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'kiosk_tools.psm1') -Force -DisableNameChecking

$paths = Get-KioskPaths $RepoDir
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
New-Item -ItemType Directory -Force -Path $paths.LogRoot | Out-Null
$log = Join-Path $paths.LogRoot "$stamp-$($Mode.ToLower()).log"
try { Start-Transcript -LiteralPath $log -Append | Out-Null } catch { }

$summary = Join-Path $paths.RepoDir 'last_update.txt'
$step = 'start'
$exitCode = 0

function Write-Summary([string[]]$Lines) {
    $all = @('Dart Games - last service update', "Run:     $stamp", "Log:     $log", '') + $Lines
    Set-Content -Encoding ASCII -LiteralPath $summary -Value $all
}

function Show-Banner([string[]]$Lines) {
    Write-Host ''
    Write-Host '============================================================'
    foreach ($l in $Lines) { Write-Host " $l" }
    Write-Host '============================================================'
}

try {
    if ($Mode -eq 'Prepare') {
        # Runs BEFORE update_service.bat's git pull (update_kiosk.bat only).
        Write-Step 'Preparing the code folder for the update'
        $st = Get-NativeOutput 'git' @('-C', $paths.RepoDir, 'status', '--porcelain', '--untracked-files=no')
        if ($st.Text.Trim()) {
            Write-Info 'Local changes found - they would stop the update:'
            $st.Text -split "`n" | ForEach-Object { Write-Info "  $_" }
            Invoke-Native 'git' @('-C', $paths.RepoDir, 'stash', 'push', '-m', "update_kiosk $stamp") -What 'git stash'
            Write-Info "Saved them with 'git stash' (name: update_kiosk $stamp). Nothing was deleted."
        } else {
            Write-Info 'No local changes.'
        }
        Invoke-Native 'git' @('-C', $paths.RepoDir, 'fetch', '--prune', 'origin') -What 'git fetch'
        $cur = (Get-NativeOutput 'git' @('-C', $paths.RepoDir, 'branch', '--show-current')).Text.Trim()
        $onOrigin = (Get-NativeOutput 'git' @('-C', $paths.RepoDir, 'rev-parse', '--verify', '--quiet', "refs/remotes/origin/$cur")).ExitCode -eq 0
        if (-not $cur -or -not $onOrigin) {
            Write-Info "The current branch '$cur' no longer exists on origin - switching to master."
            Invoke-Native 'git' @('-C', $paths.RepoDir, 'checkout', 'master') -What 'git checkout master'
        }
        exit 0
    }

    Write-Step '1. Preflight'
    $step = 'preflight'
    Invoke-KioskPreflight $paths
    if ($Mode -eq 'Check') {
        Show-Banner @('Preflight passed. Nothing was changed.')
        exit 0
    }

    Write-Step '2. Flutter SDK'
    $step = 'flutter'
    Invoke-TestFailpoint 'flutter'
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $paths.RepoDir 'check_flutter_version.ps1') -Upgrade
    if ($LASTEXITCODE -ne 0) { throw 'the Flutter SDK could not be brought to the required version' }

    $info = Get-RepoBuildInfo $paths
    $cfg = Get-ServiceConfig $paths
    $prevBuild = 'unknown'
    $bnFile = Join-Path $cfg.WebRoot 'build_number.txt'
    if (Test-Path -LiteralPath $bnFile) { $prevBuild = ((Get-Content -LiteralPath $bnFile -TotalCount 1) | Out-String).Trim() }
    Write-Info "Running now: build $prevBuild.  Updating to: build $($info.Number) (commit $($info.Commit), branch $Branch)."

    Write-Step '3. Building the new version (the kiosk stays up)'
    $step = 'build'
    Invoke-StagedBuild $paths $info

    Write-Step '4. Trial run of the new version'
    $step = 'trial'
    $dbName = if ($cfg.DbPath) { Split-Path $cfg.DbPath -Leaf } else { 'dart_games.db' }
    Test-StagedBuild $paths $info $cfg.DataDir $dbName

    Write-Step '5. Recording what the running kiosk has'
    $step = 'snapshot'
    $before = Get-ServerSnapshot $cfg.Port -WithSidecar
    if ($before.Reachable) {
        Write-Info ("{0} players, {1} games played, face landmarks {2}" -f $before.PlayerCount, $before.GamesPlayed,
            $(if ($before.SidecarOk) { 'working' } else { 'not working' }))
    } else {
        Write-Warn 'the running service does not answer - counts will not be compared'
    }
    $xmlBefore = Read-ServiceXml $paths
}
catch {
    # Nothing on the kiosk has changed yet.
    $msg = $_.Exception.Message
    Show-Banner @("UPDATE STOPPED at step '$step' - the kiosk was NOT changed.", '', $msg, '', "Log: $log")
    Write-Summary @("Result:  STOPPED at '$step' - nothing on the kiosk changed", "Reason:  $msg")
    try { Stop-Transcript | Out-Null } catch { }
    exit 1
}

# ---- From here on the service is stopped and files change. ----
$backup = $null
try {
    Write-Step '6. Stopping the service and backing up'
    $step = 'backup'
    Stop-KioskService $paths
    try {
        $backup = New-KioskBackup $paths @((Join-Path $paths.CliNext 'bundle\bin\server.exe'), $cfg.Exe)
    } catch {
        $msg = $_.Exception.Message
        Write-Warn "backup failed: $msg"
        Write-Info 'Restarting the current build - nothing was changed.'
        Start-KioskService $paths
        Show-Banner @("UPDATE STOPPED at the backup - the kiosk is back on build $prevBuild.", '', $msg, '', "Log: $log")
        Write-Summary @("Result:  STOPPED at 'backup' - old build restarted, nothing changed", "Reason:  $msg")
        try { Stop-Transcript | Out-Null } catch { }
        exit 1
    }

    Write-Step '7. Switching to the new version'
    $step = 'swap'
    Install-StagedBuild $paths

    Write-Step '8. Starting and checking the new version'
    $step = 'start'
    Invoke-TestFailpoint 'start'
    Start-KioskService $paths
    $step = 'health'
    Invoke-TestFailpoint 'health'
    $problem = Test-ServerHealthy -Port $cfg.Port -TimeoutSec 90 -ExpectBuild $info.Number -Before $before
    if ($problem) { throw "the new version is not healthy: $problem" }

    Remove-OldKioskBackups $paths 3
    $lines = @(
        "Update complete. The kiosk is running build $($info.Number).",
        '',
        "Branch:  $Branch",
        "Commit:  $($info.Commit)",
        "Build:   $($info.Number)   (was $prevBuild)",
        "Backup:  $backup",
        '',
        'Check it: Options -> System Settings, bottom of the left sidebar',
        "should read ""Build $($info.Number)"". Then run one Re-detect:",
        'Options -> Players -> face icon -> Re-detect with mediapipe.',
        '',
        "Log: $log"
    )
    Show-Banner $lines
    Write-Summary (@('Result:  SUCCESS') + $lines)
}
catch {
    $msg = $_.Exception.Message
    $exitCode = 1
    Write-Host ''
    Write-Warn "step '$step' failed: $msg"
    Write-Step 'Rolling back to the backup taken before the update'
    $rolledBack = $false
    try {
        Stop-KioskService $paths
        if ($backup) {
            # Program, web app, sidecar AND data: the backup was taken with
            # the service stopped and only the failed build has run since.
            [void](Restore-KioskBackup $paths $backup -RestoreData)
        } else {
            Write-Info 'No backup was taken yet, so nothing was changed - restarting the current build.'
        }
        # Put the service config back exactly as it was (byte for byte).
        Write-ServiceXml $paths $xmlBefore
        Start-KioskService $paths
        $again = Test-ServerHealthy -Port $cfg.Port -TimeoutSec 90 -ExpectBuild $null -Before $null
        if ($again) { throw "the restored build is not answering either: $again" }
        $rolledBack = $true
    } catch {
        Write-Warn "ROLLBACK FAILED: $($_.Exception.Message)"
    }
    try { Remove-OldKioskBackups $paths 3 } catch { }
    if ($rolledBack) {
        $lines = @("UPDATE FAILED at step '$step' - the kiosk was rolled back",
            "and is running build $prevBuild again. Nothing was lost.", '', $msg, '',
            'The code folder is on the new commit: fix the problem and run the update again.',
            "Backup used: $backup", "Log: $log")
        Show-Banner $lines
        Write-Summary (@("Result:  FAILED at '$step' - rolled back to build $prevBuild") + $lines)
    } else {
        $lines = @("UPDATE FAILED at step '$step' AND THE ROLLBACK FAILED.",
            'The service may be down. Run rollback_service.bat.', '', $msg, '',
            "Backup: $backup", "Log: $log")
        Show-Banner $lines
        Write-Summary (@("Result:  FAILED at '$step' - ROLLBACK FAILED, service may be down") + $lines)
        $exitCode = 2
    }
}
finally {
    try { Stop-Transcript | Out-Null } catch { }
}
exit $exitCode
