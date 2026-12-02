# ============================================================
# Dart Games - kiosk backups (service_backup.ps1)
# ============================================================
# Thin command-line front end to kiosk_tools.psm1.
#
#   -Action Rollback   interactive (rollback_service.bat): pick a backup,
#                      choose whether to restore data, then stop, restore,
#                      start and check. Refuses "keep data" when today's
#                      data is newer than the backup's program understands.
#   -Action List       print the backups
#   -Action Health     wait until the service answers
#   -Action Backup     back up now (the service must be stopped)
#   -Action Restore    restore -Backup <dir> [-RestoreData] (service stopped)
#   -Action Prune      keep the newest -Keep backups
#
# The update itself (with its own backup and automatic rollback) is
# update_service_impl.ps1. Exit code 0 = success, 1 = failure.
# ============================================================
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Rollback', 'List', 'Health', 'Backup', 'Restore', 'Prune')]
    [string]$Action,
    [Parameter(Mandatory = $true)][string]$RepoDir,
    [string]$Backup,
    [switch]$RestoreData,
    [int]$Keep = 3,
    [int]$TimeoutSec = 60
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'kiosk_tools.psm1') -Force -DisableNameChecking
$paths = Get-KioskPaths $RepoDir

function Get-CompleteBackups {
    return @(Get-KioskBackups $paths | Where-Object { Test-BackupComplete $_.FullName })
}

try {
    switch ($Action) {
        'List' {
            foreach ($b in Get-KioskBackups $paths) {
                if (Test-BackupComplete $b.FullName) {
                    $m = Read-BackupManifest $b.FullName
                    Write-Host ("  {0}  build {1}  commit {2}" -f $b.Name, $m.build, $m.commit)
                } else {
                    Write-Host ("  {0}  (incomplete)" -f $b.Name)
                }
            }
        }
        'Health' {
            $cfg = Get-ServiceConfig $paths
            $problem = Test-ServerHealthy -Port $cfg.Port -TimeoutSec $TimeoutSec
            if ($problem) { throw $problem }
        }
        'Backup' {
            [void](New-KioskBackup $paths @($paths.BundleExe))
        }
        'Restore' {
            if (-not $Backup) { throw '-Backup is required' }
            [void](Restore-KioskBackup $paths $Backup -RestoreData:$RestoreData)
        }
        'Prune' {
            Remove-OldKioskBackups $paths $Keep
        }
        'Rollback' {
            $list = Get-CompleteBackups
            if ($list.Count -eq 0) { throw "there are no backups in $($paths.BackupRoot)" }
            Write-Host ''
            Write-Host '  Backups (newest first):'
            for ($i = 0; $i -lt $list.Count; $i++) {
                $m = Read-BackupManifest $list[$i].FullName
                Write-Host ("  [{0}] {1}  build {2}  commit {3}" -f ($i + 1), $list[$i].Name, $m.build, $m.commit)
            }
            Write-Host ''
            $pick = Read-Host '  Restore which backup? [1]'
            if (-not $pick) { $pick = '1' }
            $n = 0
            if (-not [int]::TryParse($pick, [ref]$n) -or $n -lt 1 -or $n -gt $list.Count) {
                throw "invalid choice '$pick' - nothing was changed"
            }
            $dir = $list[$n - 1].FullName
            $m = Read-BackupManifest $dir
            Write-Host ''
            Write-Host '  Restore the DATA too (database, photos, music)?'
            Write-Host '  Yes undoes every game, player and photo change made since that backup.'
            Write-Host '  No keeps today''s data and only puts the old program back.'
            $ans = Read-Host '  Restore data? [y/N]'
            $withData = ($ans -match '^[yY]')
            if (-not $withData) { Assert-DataFitsBackup $paths $m }

            Stop-KioskService $paths
            [void](Restore-KioskBackup $paths $dir -RestoreData:$withData)
            Start-KioskService $paths
            $expect = if ($m.build -and $m.build -ne 'unknown') { [string]$m.build } else { $null }
            $problem = Test-ServerHealthy -Port (Get-ServiceConfig $paths).Port -TimeoutSec $TimeoutSec -ExpectBuild $expect
            if ($problem) { throw "the restored build is not healthy: $problem - see logs\service\" }
            Write-Host ''
            Write-Host "  Rolled back to $($list[$n - 1].Name) (build $($m.build))."
        }
    }
    exit 0
} catch {
    Write-Host "  ERROR: $($_.Exception.Message)"
    exit 1
}
