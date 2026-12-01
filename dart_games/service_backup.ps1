# ============================================================
# Dart Games - service backup / restore - service_backup.ps1
# ============================================================
# Used by update_service.bat and rollback_service.bat. Everything is
# read from the WinSW XML (dart-games-service.xml), so it follows
# whatever paths install_service.bat set up.
#
# A backup is a folder backups\<yyyyMMdd-HHmmss>\ holding:
#   exe\      the server build the service is running
#   web\      the Flutter web build it serves (--web-root)
#   data\     the database, photos and music (--data-dir)
#   manifest.json, and COMPLETE once every copy has finished
# The XML itself is NOT copied: it holds the service password.
#
# Actions:
#   Backup        copy the running build + data. The service MUST be
#                 stopped (consistent SQLite copy). Writes the folder
#                 path to backups\last_backup.txt.
#   Restore       put a backup's exe + web back and point the service
#                 at that exe; -RestoreData also puts the data back.
#                 The service MUST be stopped.
#   AutoRollback  stop service, Restore -RestoreData, start, Health.
#                 For update_service.bat when an update fails.
#   Rollback      interactive: pick a backup, ask about data, then
#                 stop, restore, start, Health. For rollback_service.bat.
#   Health        wait until the server answers the API and the app.
#   SetExe        point the service's <executable> at -Exe.
#   Prune         delete all but the newest -Keep backups.
#   List          print the backups.
# Exit code 0 = success, 1 = failure.
# ============================================================
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Backup', 'Restore', 'AutoRollback', 'Rollback', 'Health', 'SetExe', 'Prune', 'List')]
    [string]$Action,
    [Parameter(Mandatory = $true)][string]$RepoDir,
    [string]$Backup,
    [switch]$RestoreData,
    [string]$Exe,
    [int]$Keep = 3,
    [int]$TimeoutSec = 60
)

$ErrorActionPreference = 'Stop'
$RepoDir    = $RepoDir.TrimEnd('\')
$XmlPath    = Join-Path $RepoDir 'dart-games-service.xml'
$WinSW      = Join-Path $RepoDir 'dart-games-service.exe'
$BackupRoot = Join-Path $RepoDir 'backups'
# ANSI in and out keeps the XML byte-for-byte apart from our edit (it
# holds the password), and rewriting the existing file keeps its
# Administrators-only ACL.
$Ansi = [Text.Encoding]::Default

function Say([string]$msg) { Write-Host "  $msg" }

function Get-ServiceConfig {
    if (-not (Test-Path $XmlPath)) { throw "service config not found: $XmlPath (run install_service.bat first)" }
    $x = [IO.File]::ReadAllText($XmlPath, $Ansi)
    $exe  = [regex]::Match($x, '<executable>([^<]*)</executable>').Groups[1].Value
    $argStr = [regex]::Match($x, '<arguments>([^<]*)</arguments>').Groups[1].Value
    $port = [regex]::Match($argStr, '--port\s+(\d+)').Groups[1].Value
    $web  = [regex]::Match($argStr, '--web-root\s+"([^"]+)"').Groups[1].Value
    $data = [regex]::Match($argStr, '--data-dir\s+"([^"]+)"').Groups[1].Value
    if (-not $exe)  { throw "no <executable> in $XmlPath" }
    if (-not $port) { $port = '80' }
    if (-not $web)  { $web  = Join-Path $RepoDir 'build\web' }
    if (-not $data) { $data = Join-Path $RepoDir 'server\data' }
    [pscustomobject]@{ Exe = $exe; Port = [int]$port; WebRoot = $web; DataDir = $data }
}

function Set-ServiceExe([string]$path) {
    $x = [IO.File]::ReadAllText($XmlPath, $Ansi)
    # A MatchEvaluator, not a replacement string, so '$' in a path
    # can't be read as a regex group reference.
    $n = [regex]::Replace($x, '<executable>[^<]*</executable>',
        [Text.RegularExpressions.MatchEvaluator] { param($m) "<executable>$path</executable>" })
    if ($n -ne $x) {
        [IO.File]::WriteAllText($XmlPath, $n, $Ansi)
        Say "Service now runs $path"
    }
}

function Copy-Tree([string]$from, [string]$to) {
    # /MIR makes $to an exact copy (deletes extras). Robocopy exit
    # codes below 8 are success.
    & robocopy $from $to /MIR /R:2 /W:2 /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "copy failed ($LASTEXITCODE): $from -> $to" }
}

function Get-TreeStats([string]$dir) {
    $files = @(Get-ChildItem -LiteralPath $dir -Recurse -File -Force -ErrorAction SilentlyContinue)
    $bytes = ($files | Measure-Object -Property Length -Sum).Sum
    if (-not $bytes) { $bytes = 0 }
    [pscustomobject]@{ Count = $files.Count; Bytes = [long]$bytes }
}

function Assert-SameTree([string]$a, [string]$b) {
    $sa = Get-TreeStats $a; $sb = Get-TreeStats $b
    if ($sa.Count -ne $sb.Count -or $sa.Bytes -ne $sb.Bytes) {
        throw "copy check failed: $a has $($sa.Count) files/$($sa.Bytes) bytes, $b has $($sb.Count)/$($sb.Bytes)"
    }
}

function Assert-ServiceStopped {
    $svc = Get-Service -Name 'DartGamesServer' -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -ne 'Stopped') { throw "the DartGamesServer service is $($svc.Status); stop it first" }
}

function Get-Backups {
    if (-not (Test-Path $BackupRoot)) { return @() }
    @(Get-ChildItem -LiteralPath $BackupRoot -Directory |
        Where-Object { $_.Name -match '^\d{8}-\d{6}$' } |
        Sort-Object Name -Descending)
}

function Test-Complete($dir) { Test-Path (Join-Path $dir.FullName 'COMPLETE') }

function Read-Manifest([string]$dir) {
    if (-not (Test-Path (Join-Path $dir 'COMPLETE'))) { throw "backup $dir is incomplete and cannot be restored" }
    Get-Content -Raw (Join-Path $dir 'manifest.json') | ConvertFrom-Json
}

# ---------------------------------------------------------------------------

function Invoke-Backup {
    Wait-ServiceStopped
    $cfg = Get-ServiceConfig
    $dir = Join-Path $BackupRoot (Get-Date -Format 'yyyyMMdd-HHmmss')
    New-Item -ItemType Directory -Force $dir | Out-Null
    Say "Backing up to $dir"

    # Server build. A `dart build cli` bundle is copied whole (the exe
    # loads lib\sqlite3.dll relative to itself). An older single exe
    # (server\bin\server.exe) lives beside source files, so only the exe
    # and any DLLs next to it are copied.
    $exeKind = 'missing'; $exeHome = ''; $exeRel = ''
    if (Test-Path -LiteralPath $cfg.Exe) {
        $binDir = Split-Path $cfg.Exe -Parent
        if ((Split-Path $binDir -Leaf) -eq 'bin' -and (Split-Path (Split-Path $binDir -Parent) -Leaf) -eq 'bundle') {
            $exeKind = 'bundle'; $exeHome = Split-Path $binDir -Parent
            $exeRel = 'bin\' + (Split-Path $cfg.Exe -Leaf)
            Copy-Tree $exeHome (Join-Path $dir 'exe')
            Assert-SameTree $exeHome (Join-Path $dir 'exe')
        } else {
            $exeKind = 'files'; $exeHome = $binDir; $exeRel = Split-Path $cfg.Exe -Leaf
            New-Item -ItemType Directory -Force (Join-Path $dir 'exe') | Out-Null
            Copy-Item -LiteralPath $cfg.Exe -Destination (Join-Path $dir 'exe')
            Get-ChildItem -LiteralPath $binDir -Filter *.dll -File | Copy-Item -Destination (Join-Path $dir 'exe')
        }
        Say "Server build: $($cfg.Exe)"
    } else {
        Say "WARNING: the service's exe $($cfg.Exe) does not exist - it cannot be backed up"
    }

    $hasWeb = Test-Path -LiteralPath $cfg.WebRoot
    if ($hasWeb) {
        Copy-Tree $cfg.WebRoot (Join-Path $dir 'web')
        Assert-SameTree $cfg.WebRoot (Join-Path $dir 'web')
        Say "Web app:      $($cfg.WebRoot)"
    }

    $hasData = Test-Path -LiteralPath $cfg.DataDir
    if ($hasData) {
        Copy-Tree $cfg.DataDir (Join-Path $dir 'data')
        Assert-SameTree $cfg.DataDir (Join-Path $dir 'data')
        $s = Get-TreeStats (Join-Path $dir 'data')
        Say ("Data:         {0} ({1} files, {2:N1} MB)" -f $cfg.DataDir, $s.Count, ($s.Bytes / 1MB))
    }

    # Stamped into the web build by update_service.bat, so they describe
    # the build being backed up, not the code just pulled.
    $build = 'unknown'; $commitId = 'unknown'
    $bn = Join-Path $cfg.WebRoot 'build_number.txt'
    if (Test-Path $bn) { $build = (Get-Content $bn -TotalCount 1).Trim() }
    $cm = Join-Path $cfg.WebRoot 'commit.txt'
    if (Test-Path $cm) { $commitId = (Get-Content $cm -TotalCount 1).Trim() }

    [pscustomobject]@{
        created = (Get-Date).ToString('s'); commit = $commitId; build = $build
        exeKind = $exeKind; exePath = $cfg.Exe; exeHome = $exeHome; exeRel = $exeRel
        webRoot = $cfg.WebRoot; hasWeb = $hasWeb
        dataDir = $cfg.DataDir; hasData = $hasData
    } | ConvertTo-Json | Set-Content -Encoding UTF8 (Join-Path $dir 'manifest.json')
    Set-Content -Encoding ASCII (Join-Path $dir 'COMPLETE') 'ok'
    Set-Content -Encoding ASCII (Join-Path $BackupRoot 'last_backup.txt') $dir
    Say 'Backup complete.'
}

function Invoke-Restore([string]$dir, [bool]$withData) {
    Assert-ServiceStopped
    $m = Read-Manifest $dir
    Say "Restoring backup $dir (build $($m.build), commit $($m.commit))"

    if ($m.exeKind -eq 'bundle') {
        Copy-Tree (Join-Path $dir 'exe') $m.exeHome
    } elseif ($m.exeKind -eq 'files') {
        New-Item -ItemType Directory -Force $m.exeHome | Out-Null
        Get-ChildItem -LiteralPath (Join-Path $dir 'exe') -File | Copy-Item -Destination $m.exeHome -Force
    } else {
        throw 'this backup has no server build to restore'
    }
    Set-ServiceExe $m.exePath
    if ($m.hasWeb) { Copy-Tree (Join-Path $dir 'web') $m.webRoot; Say "Web app restored to $($m.webRoot)" }
    if ($withData) {
        if ($m.hasData) { Copy-Tree (Join-Path $dir 'data') $m.dataDir; Say "Data restored to $($m.dataDir)" }
    } else {
        Say 'Data left as it is.'
    }
}

function Invoke-Health {
    $cfg = Get-ServiceConfig
    $base = "http://localhost:$($cfg.Port)"
    Say "Waiting for the server at $base (up to $TimeoutSec s)..."
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $last = ''
    while ((Get-Date) -lt $deadline) {
        try {
            $api = Invoke-WebRequest "$base/api/v1/settings" -UseBasicParsing -TimeoutSec 5
            $app = Invoke-WebRequest "$base/" -UseBasicParsing -TimeoutSec 5
            if ($api.StatusCode -eq 200 -and $app.StatusCode -eq 200 -and $app.Content -match 'flutter') {
                Say 'Server is answering (API and web app).'
                return $true
            }
            $last = "API $($api.StatusCode), app $($app.StatusCode)"
        } catch { $last = $_.Exception.Message }
        Start-Sleep -Seconds 2
    }
    Say "Server did not answer: $last"
    return $false
}

function Invoke-WinSW([string]$verb) {
    if (-not (Test-Path $WinSW)) { throw "WinSW not found: $WinSW" }
    & $WinSW $verb | Out-Host
}

function Wait-ServiceStopped {
    for ($i = 0; $i -lt 30; $i++) {
        $svc = Get-Service -Name 'DartGamesServer' -ErrorAction SilentlyContinue
        if (-not $svc -or $svc.Status -eq 'Stopped') { return }
        Start-Sleep -Seconds 1
    }
    throw 'the service did not stop within 30 seconds'
}

function Invoke-RollbackTo([string]$dir, [bool]$withData) {
    Say 'Stopping service...'
    Invoke-WinSW 'stop'
    Wait-ServiceStopped
    Invoke-Restore $dir $withData
    Say 'Starting service...'
    Invoke-WinSW 'start'
    if (-not (Invoke-Health)) { throw 'the restored build did not answer either - see logs\service\' }
}

# ---------------------------------------------------------------------------

try {
    switch ($Action) {
        'Backup' { Invoke-Backup }
        'Restore' {
            if (-not $Backup) { throw '-Backup is required' }
            Invoke-Restore $Backup $RestoreData.IsPresent
        }
        'AutoRollback' {
            if (-not $Backup) { throw '-Backup is required' }
            Write-Host ''
            Say '*** The update failed - rolling back to the backup taken before it ***'
            # Data is restored too: the backup was taken with the service
            # stopped, and only the failed build can have written since.
            Invoke-RollbackTo $Backup $true
            Say 'Rollback complete: the kiosk is back on the previous build.'
        }
        'Rollback' {
            $list = @(Get-Backups | Where-Object { Test-Complete $_ })
            if ($list.Count -eq 0) { throw "no backups in $BackupRoot" }
            Write-Host ''
            for ($i = 0; $i -lt $list.Count; $i++) {
                $m = Read-Manifest $list[$i].FullName
                Write-Host ("  [{0}] {1}  build {2}  commit {3}" -f ($i + 1), $list[$i].Name, $m.build, $m.commit)
            }
            Write-Host ''
            $pick = Read-Host '  Restore which backup? [1]'
            if (-not $pick) { $pick = '1' }
            $n = 0
            if (-not [int]::TryParse($pick, [ref]$n) -or $n -lt 1 -or $n -gt $list.Count) { throw "invalid choice '$pick'" }
            $dir = $list[$n - 1].FullName
            Write-Host ''
            Write-Host '  Restore the DATA too (database, photos, music)?'
            Write-Host '  Yes undoes every game, player and photo change made since that backup.'
            Write-Host '  No keeps today''s data and only puts the old program back.'
            $ans = Read-Host '  Restore data? [y/N]'
            Invoke-RollbackTo $dir ($ans -match '^[yY]')
            Say "Rolled back to $($list[$n - 1].Name)."
        }
        'Health' { if (-not (Invoke-Health)) { exit 1 } }
        'SetExe' {
            if (-not $Exe) { throw '-Exe is required' }
            Set-ServiceExe $Exe
        }
        'Prune' {
            $all = @(Get-Backups)
            $keepSet = @($all | Where-Object { Test-Complete $_ } | Select-Object -First $Keep | ForEach-Object { $_.FullName })
            foreach ($b in $all) {
                if ($keepSet -notcontains $b.FullName) {
                    Remove-Item -LiteralPath $b.FullName -Recurse -Force
                    Say "Removed old backup $($b.Name)"
                }
            }
        }
        'List' {
            foreach ($b in Get-Backups) {
                if (Test-Complete $b) {
                    $m = Read-Manifest $b.FullName
                    Write-Host ("  {0}  build {1}  commit {2}" -f $b.Name, $m.build, $m.commit)
                } else {
                    Write-Host ("  {0}  (incomplete)" -f $b.Name)
                }
            }
        }
    }
    exit 0
} catch {
    Write-Host "  ERROR: $($_.Exception.Message)"
    exit 1
}
