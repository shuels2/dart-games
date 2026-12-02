# ============================================================
# Dart Games - kiosk service tools (kiosk_tools.psm1)
# ============================================================
# Shared by update_service_impl.ps1, install_service_impl.ps1 and
# service_backup.ps1 (rollback_service.bat). All kiosk logic lives in
# PowerShell on purpose: cmd.exe misreads batch files with LF-only line
# endings, and the kiosk's git line-ending setting is unknown. PowerShell
# reads LF and CRLF the same. See docs/deployment/kiosk-setup.md.
#
# Paths: everything is derived from the repo folder (dart_games) and the
# WinSW XML that install_service set up. Paths may contain spaces.
# ============================================================

Set-StrictMode -Version 2.0

$script:ServiceId = 'DartGamesServer'
# ANSI in and out keeps dart-games-service.xml byte-for-byte apart from
# our edits (it holds the service password), and rewriting the existing
# file keeps its Administrators-only ACL.
$script:Ansi = [Text.Encoding]::Default

# ---------------------------------------------------------------------------
# Test hooks. ONLY honoured when DART_GAMES_KIOSK_HARNESS=1, which only
# tools\kiosk_harness sets. They let the harness run on a developer machine
# (no admin, no real Windows service) and force failures at named steps.
# ---------------------------------------------------------------------------
function Test-KioskHarness { return ($env:DART_GAMES_KIOSK_HARNESS -eq '1') }

function Invoke-TestFailpoint([string]$Step) {
    if ((Test-KioskHarness) -and $env:DART_GAMES_TEST_FAIL_AT -eq $Step) {
        throw "forced failure at step '$Step' (harness)"
    }
}

function Write-Step([string]$msg) { Write-Host ''; Write-Host "== $msg" }
function Write-Info([string]$msg) { Write-Host "   $msg" }
function Write-Warn([string]$msg) { Write-Host "   WARNING: $msg" }

# ---------------------------------------------------------------------------
# Paths and the WinSW XML
# ---------------------------------------------------------------------------

function Get-KioskPaths([Parameter(Mandatory)][string]$RepoDir) {
    $repo = (Resolve-Path -LiteralPath $RepoDir).Path.TrimEnd('\')
    $server = Join-Path $repo 'server'
    [pscustomobject]@{
        RepoDir    = $repo
        ServerDir  = $server
        XmlPath    = Join-Path $repo 'dart-games-service.xml'
        WinSW      = Join-Path $repo 'dart-games-service.exe'
        BackupRoot = Join-Path $repo 'backups'
        LogRoot    = Join-Path $repo 'logs\update'
        SidecarDir = Join-Path $server 'python'
        CliDir     = Join-Path $server 'build\cli'
        CliNext    = Join-Path $server 'build\cli_next'
        BundleExe  = Join-Path $server 'build\cli\bundle\bin\server.exe'
        WebNext    = Join-Path $repo 'build\web_next'
        WebDefault = Join-Path $repo 'build\web'
        DataDefault = Join-Path $server 'data'
    }
}

function Read-ServiceXml($Paths) {
    if (-not (Test-Path -LiteralPath $Paths.XmlPath)) {
        throw "service config not found: $($Paths.XmlPath) - run install_service.bat first"
    }
    return [IO.File]::ReadAllText($Paths.XmlPath, $script:Ansi)
}

function Write-ServiceXml($Paths, [string]$Text) {
    # Overwrite in place: keeps the file's ACL.
    [IO.File]::WriteAllText($Paths.XmlPath, $Text, $script:Ansi)
}

# Values in the XML are XML-escaped (&amp; etc.); paths rarely need it, but
# decode/encode so a path with '&' survives.
function ConvertFrom-XmlText([string]$s) { return [System.Net.WebUtility]::HtmlDecode($s) }
# Element text only needs & < > escaped. Leaving quotes alone keeps a
# rewritten <arguments> byte-identical to what install wrote.
function ConvertTo-XmlText([string]$s) { return $s.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;') }

function Get-ServiceConfig($Paths) {
    $x = Read-ServiceXml $Paths
    $exe = [regex]::Match($x, '<executable>([^<]*)</executable>')
    $arg = [regex]::Match($x, '<arguments>([^<]*)</arguments>')
    if (-not $exe.Success) { throw "no <executable> in $($Paths.XmlPath)" }
    $argText = if ($arg.Success) { ConvertFrom-XmlText $arg.Groups[1].Value } else { '' }
    $opt = {
        param($name)
        $m = [regex]::Match($argText, "--$name\s+(?:`"([^`"]*)`"|(\S+))")
        if (-not $m.Success) { return $null }
        if ($m.Groups[1].Success) { return $m.Groups[1].Value }
        return $m.Groups[2].Value
    }
    $port = & $opt 'port'
    $web = & $opt 'web-root'
    $data = & $opt 'data-dir'
    [pscustomobject]@{
        Exe        = ConvertFrom-XmlText $exe.Groups[1].Value
        Arguments  = $argText
        Port       = if ($port) { [int]$port } else { 80 }
        WebRoot    = if ($web) { $web } else { $Paths.WebDefault }
        DataDir    = if ($data) { $data } else { $Paths.DataDefault }
        DbPath     = & $opt 'db-path'
        SidecarDir = & $opt 'sidecar-dir'
    }
}

function Set-XmlElement([string]$Text, [string]$Name, [string]$Value) {
    $pattern = "<$Name>[^<]*</$Name>"
    if (-not [regex]::IsMatch($Text, $pattern)) { throw "no <$Name> in the service config" }
    $encoded = ConvertTo-XmlText $Value
    # A MatchEvaluator, not a replacement string, so '$' in a value can't
    # be read as a regex group reference.
    return [regex]::Replace($Text, $pattern,
        [Text.RegularExpressions.MatchEvaluator] { param($m) "<$Name>$encoded</$Name>" })
}

# Points the service at $Exe and fixes the argument list for the NEW
# server: adds --sidecar-dir if missing; removes test-only flags.
function Update-ServiceXmlForNewBuild($Paths, [string]$Exe) {
    $x = Read-ServiceXml $Paths
    $cfg = Get-ServiceConfig $Paths
    $a = $cfg.Arguments
    $a = [regex]::Replace($a, '\s*--(enable-test-routes|allow-default-db-reset)\b', '')
    if (-not $cfg.SidecarDir) {
        $a = "$a --sidecar-dir `"$($Paths.SidecarDir)`""
    }
    $n = Set-XmlElement $x 'executable' $Exe
    $n = Set-XmlElement $n 'arguments' $a.Trim()
    if ($n -ne $x) { Write-ServiceXml $Paths $n }
}

# Puts back the exact <executable> and <arguments> a backup recorded. The
# old (build 918) server exits on unknown options such as --sidecar-dir, so
# a rollback must restore the arguments too, not just the exe.
function Set-ServiceExeAndArguments($Paths, [string]$Exe, $Arguments) {
    $x = Read-ServiceXml $Paths
    $n = Set-XmlElement $x 'executable' $Exe
    if ($null -ne $Arguments) { $n = Set-XmlElement $n 'arguments' ([string]$Arguments) }
    if ($n -ne $x) { Write-ServiceXml $Paths $n }
}

# ---------------------------------------------------------------------------
# Native commands
# ---------------------------------------------------------------------------

# Runs a native command, echoing its output (so Start-Transcript records
# it) and throwing on a non-zero exit code. PowerShell 5.1 turns native
# stderr into error records, so error handling is relaxed while it runs.
function Invoke-Native {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [string]$WorkingDirectory,
        [string]$What
    )
    if (-not $What) { $What = "$FilePath $($ArgumentList -join ' ')" }
    $old = $ErrorActionPreference
    $pushed = $false
    try {
        $ErrorActionPreference = 'Continue'
        if ($WorkingDirectory) { Push-Location -LiteralPath $WorkingDirectory; $pushed = $true }
        & $FilePath @ArgumentList 2>&1 | ForEach-Object { Write-Host "     $_" }
        $code = $LASTEXITCODE
    } finally {
        if ($pushed) { Pop-Location }
        $ErrorActionPreference = $old
    }
    if ($code -ne 0) { throw "$What failed (exit code $code)" }
}

# Same, but returns the output text instead of echoing it.
function Get-NativeOutput([string]$FilePath, [string[]]$ArgumentList, [string]$WorkingDirectory) {
    $old = $ErrorActionPreference
    $pushed = $false
    try {
        $ErrorActionPreference = 'Continue'
        if ($WorkingDirectory) { Push-Location -LiteralPath $WorkingDirectory; $pushed = $true }
        $out = & $FilePath @ArgumentList 2>&1 | ForEach-Object { "$_" }
        $code = $LASTEXITCODE
    } finally {
        if ($pushed) { Pop-Location }
        $ErrorActionPreference = $old
    }
    return [pscustomobject]@{ ExitCode = $code; Text = ($out -join "`n") }
}

# ---------------------------------------------------------------------------
# The Windows service (WinSW)
# ---------------------------------------------------------------------------

function Get-KioskService {
    return Get-Service -Name $script:ServiceId -ErrorAction SilentlyContinue
}

function Wait-ServiceStopped([int]$Seconds = 60) {
    for ($i = 0; $i -lt $Seconds; $i++) {
        $svc = Get-KioskService
        if (-not $svc -or $svc.Status -eq 'Stopped') { return }
        Start-Sleep -Seconds 1
    }
    throw "the $script:ServiceId service did not stop within $Seconds seconds"
}

function Invoke-WinSW($Paths, [string]$Verb) {
    if (-not (Test-Path -LiteralPath $Paths.WinSW)) { throw "WinSW not found: $($Paths.WinSW)" }
    $r = Get-NativeOutput $Paths.WinSW @($Verb) $Paths.RepoDir
    if ($r.Text) { $r.Text -split "`n" | ForEach-Object { Write-Info $_ } }
    return $r
}

function Stop-KioskService($Paths) {
    Write-Info 'Stopping the service...'
    [void](Invoke-WinSW $Paths 'stop')   # not running is fine
    Wait-ServiceStopped
}

function Start-KioskService($Paths) {
    Write-Info 'Starting the service...'
    $r = Invoke-WinSW $Paths 'start'
    if ($r.ExitCode -ne 0) {
        $hint = ''
        if ($r.Text -match '1069|logon|log on') {
            $hint = ' The service account could not log on - its Windows password has probably changed. Re-run install_service.bat to enter the new one.'
        } elseif ($r.Text -match '1056') {
            $hint = ' It is already running.'
            return
        }
        throw "the service did not start (WinSW exit $($r.ExitCode)).$hint"
    }
}

# ---------------------------------------------------------------------------
# Health and data snapshots
# ---------------------------------------------------------------------------

function Get-Json([string]$Url, [int]$TimeoutSec = 5) {
    $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $TimeoutSec
    return ($r.Content | ConvertFrom-Json)
}

# What a running server reports. Works against the OLD server (build 918:
# only /players and the face-landmarks diagnostics exist) and the new one.
# Counts use the players list - present in both - so before/after compare
# like with like: number of players and the sum of their games played.
function Get-ServerSnapshot([int]$Port, [switch]$WithSidecar) {
    $base = "http://127.0.0.1:$Port"
    $snap = [ordered]@{
        Reachable = $false; Build = $null; Commit = $null
        PlayerCount = $null; GamesPlayed = $null
        SidecarOk = $null; WebOk = $false; Error = $null
    }
    try {
        $players = @(Get-Json "$base/api/v1/players" 10)
        $snap.Reachable = $true
        $snap.PlayerCount = $players.Count
        $sum = 0
        foreach ($pl in $players) {
            if ($pl.PSObject.Properties['gamesPlayed']) { $sum += [int]$pl.gamesPlayed }
        }
        $snap.GamesPlayed = $sum
    } catch { $snap.Error = $_.Exception.Message; return [pscustomobject]$snap }
    try {
        $h = Get-Json "$base/api/v1/health" 5
        if ($h.PSObject.Properties['build']) { $snap.Build = $h.build; $snap.Commit = $h.commit }
    } catch { }
    if (-not $snap.Build) {
        # Older servers (build 918) don't report the build in /health, but
        # every update stamps build_number.txt into the web root, and both
        # old and new servers serve it as a static file.
        try {
            $t = (Invoke-WebRequest -Uri "$base/build_number.txt" -UseBasicParsing -TimeoutSec 5).Content
            if ($t -is [byte[]]) { $t = [Text.Encoding]::ASCII.GetString($t) }
            if ("$t".Trim() -match '^\d+$|^dev$') { $snap.Build = "$t".Trim() }
        } catch { }
    }
    try {
        $app = Invoke-WebRequest -Uri "$base/" -UseBasicParsing -TimeoutSec 5
        $snap.WebOk = ($app.StatusCode -eq 200 -and $app.Content -match 'flutter')
    } catch { }
    if ($WithSidecar) {
        try {
            $d = Get-Json "$base/api/v1/players/face-landmarks/diagnostics" 40
            $snap.SidecarOk = [bool]($d.pythonFound -and $d.sidecarFound -and $d.mediapipeOk)
        } catch { $snap.SidecarOk = $false }
    }
    return [pscustomobject]$snap
}

# Waits until the server on $Port answers, then checks it against what is
# expected. Returns $null on success, or the reason it is not healthy.
function Test-ServerHealthy {
    param(
        [int]$Port,
        [int]$TimeoutSec = 60,
        [string]$ExpectBuild,
        $Before
    )
    Write-Info "Waiting for the server on port $Port (up to $TimeoutSec s)..."
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $snap = $null
    while ((Get-Date) -lt $deadline) {
        $snap = Get-ServerSnapshot $Port
        if ($snap.Reachable -and $snap.WebOk) { break }
        Start-Sleep -Seconds 2
    }
    if (-not $snap -or -not $snap.Reachable) {
        $why = if ($snap) { $snap.Error } else { 'no answer' }
        return "the server did not answer ($why)"
    }
    if (-not $snap.WebOk) { return 'the server answers but does not serve the web app' }
    if ($ExpectBuild -and "$($snap.Build)" -ne $ExpectBuild) {
        return "the server reports build '$($snap.Build)', expected $ExpectBuild"
    }
    if ($Before -and $Before.Reachable) {
        if ($snap.PlayerCount -lt $Before.PlayerCount) {
            return "players went from $($Before.PlayerCount) to $($snap.PlayerCount)"
        }
        if ($snap.GamesPlayed -lt $Before.GamesPlayed) {
            return "games played went from $($Before.GamesPlayed) to $($snap.GamesPlayed)"
        }
        if ($Before.SidecarOk -eq $true) {
            $side = Get-ServerSnapshot $Port -WithSidecar
            if ($side.SidecarOk -ne $true) {
                return 'face landmarks (Python/MediaPipe sidecar) worked before the update and does not now'
            }
        }
    }
    Write-Info ("Server OK: build {0}, {1} players, {2} games played." -f $snap.Build, $snap.PlayerCount, $snap.GamesPlayed)
    return $null
}

# Facts about a database file, read by a server exe that knows
# --print-db-info (new builds). Returns $null if no such exe is available.
function Get-DbInfo([string]$DbPath, [string[]]$ExeCandidates) {
    foreach ($exe in $ExeCandidates) {
        if (-not $exe -or -not (Test-Path -LiteralPath $exe)) { continue }
        $r = Get-NativeOutput $exe @('--print-db-info', $DbPath)
        if ($r.Text -match '^\s*\{') {
            try { return ($r.Text | ConvertFrom-Json) } catch { }
        }
    }
    return $null
}

# ---------------------------------------------------------------------------
# Files
# ---------------------------------------------------------------------------

function Copy-Tree([string]$From, [string]$To) {
    # /MIR makes $To an exact copy (deletes extras). Robocopy exit codes
    # below 8 are success.
    # /R:15 /W:2: a file can be locked for a few seconds right after it was
    # read (antivirus scanning a just-copied exe) - wait it out.
    $null = & robocopy $From $To /MIR /R:15 /W:2 /NFL /NDL /NJH /NJS /NP
    if ($LASTEXITCODE -ge 8) { throw "copy failed (robocopy $LASTEXITCODE): $From -> $To" }
}

# Copies one file, skipping it when the destination is already identical
# (the update never touches server\bin, so restoring the old exe usually
# needs no copy at all) and retrying for ~30 s while it is locked.
function Copy-FileSafely([string]$From, [string]$To) {
    if (Test-Path -LiteralPath $To) {
        $a = Get-Item -LiteralPath $From; $b = Get-Item -LiteralPath $To
        if ($a.Length -eq $b.Length -and
            (Get-FileHash -LiteralPath $From).Hash -eq (Get-FileHash -LiteralPath $To).Hash) { return }
    }
    for ($i = 1; ; $i++) {
        try { Copy-Item -LiteralPath $From -Destination $To -Force; return }
        catch {
            if ($i -ge 15) { throw }
            Start-Sleep -Seconds 2
        }
    }
}

function Get-TreeStats([string]$Dir) {
    if (-not (Test-Path -LiteralPath $Dir)) { return [pscustomobject]@{ Count = 0; Bytes = [long]0 } }
    $files = @(Get-ChildItem -LiteralPath $Dir -Recurse -File -Force -ErrorAction SilentlyContinue)
    $bytes = ($files | Measure-Object -Property Length -Sum).Sum
    if (-not $bytes) { $bytes = 0 }
    return [pscustomobject]@{ Count = $files.Count; Bytes = [long]$bytes }
}

function Assert-SameTree([string]$A, [string]$B) {
    $sa = Get-TreeStats $A; $sb = Get-TreeStats $B
    if ($sa.Count -ne $sb.Count -or $sa.Bytes -ne $sb.Bytes) {
        throw "copy check failed: $A has $($sa.Count) files/$($sa.Bytes) bytes, $B has $($sb.Count)/$($sb.Bytes)"
    }
}

function Remove-TreeIfPresent([string]$Dir) {
    if (Test-Path -LiteralPath $Dir) { Remove-Item -LiteralPath $Dir -Recurse -Force }
}

# ---------------------------------------------------------------------------
# Backups
# ---------------------------------------------------------------------------

function Get-KioskBackups($Paths) {
    if (-not (Test-Path -LiteralPath $Paths.BackupRoot)) { return @() }
    return @(Get-ChildItem -LiteralPath $Paths.BackupRoot -Directory |
        Where-Object { $_.Name -match '^\d{8}-\d{6}$' } |
        Sort-Object Name -Descending)
}

function Test-BackupComplete([string]$Dir) { return (Test-Path -LiteralPath (Join-Path $Dir 'COMPLETE')) }

function Read-BackupManifest([string]$Dir) {
    if (-not (Test-BackupComplete $Dir)) { throw "backup $Dir is incomplete and cannot be restored" }
    return (Get-Content -Raw -LiteralPath (Join-Path $Dir 'manifest.json') | ConvertFrom-Json)
}

# Copies the running build, web app, sidecar and data. The service MUST be
# stopped (consistent SQLite copy). $InfoExe: an exe that knows
# --print-db-info, used to record the schema version and check integrity.
# A failed backup deletes its own folder and throws.
function New-KioskBackup($Paths, [string[]]$InfoExe) {
    Wait-ServiceStopped
    $cfg = Get-ServiceConfig $Paths
    $dir = Join-Path $Paths.BackupRoot (Get-Date -Format 'yyyyMMdd-HHmmss')
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Write-Info "Backing up to $dir"
    try {
        Invoke-TestFailpoint 'backup'
        # Server build. A `dart build cli` bundle is copied whole (the exe
        # loads lib\sqlite3.dll relative to itself). An older single exe
        # (server\bin\server.exe) lives beside source files, so only it and
        # any DLLs next to it are copied.
        $exeKind = 'missing'; $exeHome = ''
        if (Test-Path -LiteralPath $cfg.Exe) {
            $binDir = Split-Path $cfg.Exe -Parent
            if ((Split-Path $binDir -Leaf) -eq 'bin' -and (Split-Path (Split-Path $binDir -Parent) -Leaf) -eq 'bundle') {
                $exeKind = 'bundle'; $exeHome = Split-Path $binDir -Parent
                Copy-Tree $exeHome (Join-Path $dir 'exe')
                Assert-SameTree $exeHome (Join-Path $dir 'exe')
            } else {
                $exeKind = 'files'; $exeHome = $binDir
                New-Item -ItemType Directory -Force -Path (Join-Path $dir 'exe') | Out-Null
                Copy-Item -LiteralPath $cfg.Exe -Destination (Join-Path $dir 'exe')
                Get-ChildItem -LiteralPath $binDir -Filter *.dll -File |
                    Copy-Item -Destination (Join-Path $dir 'exe')
            }
            Write-Info "Program:  $($cfg.Exe)"
        } else {
            Write-Warn "the service's program $($cfg.Exe) does not exist - it cannot be backed up"
        }

        $hasWeb = Test-Path -LiteralPath $cfg.WebRoot
        if ($hasWeb) {
            Copy-Tree $cfg.WebRoot (Join-Path $dir 'web')
            Assert-SameTree $cfg.WebRoot (Join-Path $dir 'web')
            Write-Info "Web app:  $($cfg.WebRoot)"
        }

        $hasSidecar = Test-Path -LiteralPath $Paths.SidecarDir
        if ($hasSidecar) {
            Copy-Tree $Paths.SidecarDir (Join-Path $dir 'sidecar')
            Assert-SameTree $Paths.SidecarDir (Join-Path $dir 'sidecar')
        }

        $hasData = Test-Path -LiteralPath $cfg.DataDir
        $dbInfo = $null
        if ($hasData) {
            Copy-Tree $cfg.DataDir (Join-Path $dir 'data')
            Assert-SameTree $cfg.DataDir (Join-Path $dir 'data')
            $s = Get-TreeStats (Join-Path $dir 'data')
            Write-Info ("Data:     {0} ({1} files, {2:N1} MB)" -f $cfg.DataDir, $s.Count, ($s.Bytes / 1MB))
            $dbName = if ($cfg.DbPath) { Split-Path $cfg.DbPath -Leaf } else { 'dart_games.db' }
            $dbCopy = Join-Path (Join-Path $dir 'data') $dbName
            if (Test-Path -LiteralPath $dbCopy) {
                $dbInfo = Get-DbInfo $dbCopy $InfoExe
                if ($dbInfo) {
                    if ($dbInfo.integrity -ne 'ok') {
                        throw "the database copy failed its integrity check ($($dbInfo.integrity)). Not updating - the live database may be damaged."
                    }
                    Write-Info ("Database: schema {0}, {1} players, {2} history rows, integrity ok" -f $dbInfo.schemaVersion, $dbInfo.playerCount, $dbInfo.gameHistoryCount)
                } else {
                    Write-Warn 'could not read the database copy (no --print-db-info program yet) - integrity not checked'
                }
            }
        }

        $build = 'unknown'; $commit = 'unknown'
        $bn = Join-Path $cfg.WebRoot 'build_number.txt'
        if (Test-Path -LiteralPath $bn) { $build = ((Get-Content -LiteralPath $bn -TotalCount 1) | Out-String).Trim() }
        $cm = Join-Path $cfg.WebRoot 'commit.txt'
        if (Test-Path -LiteralPath $cm) { $commit = ((Get-Content -LiteralPath $cm -TotalCount 1) | Out-String).Trim() }

        [pscustomobject]@{
            created       = (Get-Date).ToString('s')
            build         = $build
            commit        = $commit
            exeKind       = $exeKind
            exePath       = $cfg.Exe
            exeHome       = $exeHome
            arguments     = $cfg.Arguments
            webRoot       = $cfg.WebRoot
            hasWeb        = $hasWeb
            sidecarDir    = $Paths.SidecarDir
            hasSidecar    = $hasSidecar
            dataDir       = $cfg.DataDir
            hasData       = $hasData
            schemaVersion = if ($dbInfo) { $dbInfo.schemaVersion } else { $null }
        } | ConvertTo-Json | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $dir 'manifest.json')
        Set-Content -Encoding ASCII -LiteralPath (Join-Path $dir 'COMPLETE') -Value 'ok'
    } catch {
        Write-Warn "backup failed - removing the incomplete folder $dir"
        Remove-TreeIfPresent $dir
        throw
    }
    Write-Info 'Backup complete.'
    return $dir
}

# Puts a backup's program, web app and sidecar back, and points the service
# at that program with the arguments it had. -RestoreData also puts the
# data back. The service MUST be stopped.
function Restore-KioskBackup($Paths, [string]$Dir, [switch]$RestoreData) {
    Wait-ServiceStopped
    $m = Read-BackupManifest $Dir
    Write-Info "Restoring $Dir (build $($m.build), commit $($m.commit))"
    if ($m.exeKind -eq 'bundle') {
        Copy-Tree (Join-Path $Dir 'exe') $m.exeHome
    } elseif ($m.exeKind -eq 'files') {
        New-Item -ItemType Directory -Force -Path $m.exeHome | Out-Null
        foreach ($f in Get-ChildItem -LiteralPath (Join-Path $Dir 'exe') -File) {
            Copy-FileSafely $f.FullName (Join-Path $m.exeHome $f.Name)
        }
    } else {
        throw 'this backup has no server program to restore'
    }
    $recordedArgs = if ($m.PSObject.Properties['arguments']) { $m.arguments } else { $null }
    Set-ServiceExeAndArguments $Paths $m.exePath $recordedArgs
    if ($m.hasWeb) { Copy-Tree (Join-Path $Dir 'web') $m.webRoot; Write-Info "Web app restored." }
    if ($m.PSObject.Properties['hasSidecar'] -and $m.hasSidecar) {
        Copy-Tree (Join-Path $Dir 'sidecar') $m.sidecarDir
    }
    if ($RestoreData) {
        if ($m.hasData) { Copy-Tree (Join-Path $Dir 'data') $m.dataDir; Write-Info 'Data restored.' }
    } else {
        Write-Info 'Data left as it is.'
    }
    return $m
}

# Refuses "keep today's data" when today's data is newer than the program
# being restored understands (it would refuse to start, or worse).
function Assert-DataFitsBackup($Paths, $Manifest) {
    $cfg = Get-ServiceConfig $Paths
    $db = if ($cfg.DbPath) { $cfg.DbPath } else { Join-Path $cfg.DataDir 'dart_games.db' }
    $live = Get-DbInfo $db @($cfg.Exe, $Paths.BundleExe)
    $old = $Manifest.schemaVersion
    if ($null -eq $live -or $null -eq $live.schemaVersion -or $null -eq $old) {
        Write-Warn 'could not compare database versions - if the restored program refuses to start, roll back again and restore the data too.'
        return
    }
    if ([int]$live.schemaVersion -gt [int]$old) {
        throw "today's data is at database version $($live.schemaVersion) but that backup's program only understands version $old. Restore the data too (answer Yes), or pick a newer backup."
    }
}

function Remove-OldKioskBackups($Paths, [int]$Keep = 3) {
    $all = @(Get-KioskBackups $Paths)
    $keepSet = @($all | Where-Object { Test-BackupComplete $_.FullName } |
        Select-Object -First $Keep | ForEach-Object { $_.FullName })
    foreach ($b in $all) {
        if ($keepSet -notcontains $b.FullName) {
            Remove-Item -LiteralPath $b.FullName -Recurse -Force
            Write-Info "Removed old backup $($b.Name)"
        }
    }
}

# ---------------------------------------------------------------------------
# Building (into staging folders - the running service is untouched)
# ---------------------------------------------------------------------------

function Get-RepoBuildInfo($Paths) {
    $count = (Get-NativeOutput 'git' @('-C', $Paths.RepoDir, 'rev-list', '--count', 'HEAD')).Text.Trim()
    $short = (Get-NativeOutput 'git' @('-C', $Paths.RepoDir, 'rev-parse', '--short', 'HEAD')).Text.Trim()
    if ($count -notmatch '^\d+$') { $count = 'dev' }
    return [pscustomobject]@{ Number = $count; Commit = $short }
}

# Builds the server bundle into server\build\cli_next and the web app into
# build\web_next, with exactly the package versions in the lock files.
function Invoke-StagedBuild($Paths, $BuildInfo) {
    Remove-TreeIfPresent $Paths.CliNext
    Remove-TreeIfPresent $Paths.WebNext
    Invoke-TestFailpoint 'build'

    # Harness only: reuse a build made once, so scenarios that are about
    # the update logic don't each spend minutes compiling.
    if ((Test-KioskHarness) -and $env:DART_GAMES_HARNESS_PREBUILT) {
        Write-Info "Harness: using the prebuilt build in $env:DART_GAMES_HARNESS_PREBUILT"
        Copy-Tree (Join-Path $env:DART_GAMES_HARNESS_PREBUILT 'cli') $Paths.CliNext
        Copy-Tree (Join-Path $env:DART_GAMES_HARNESS_PREBUILT 'web') $Paths.WebNext
        Set-Content -Encoding ASCII -LiteralPath (Join-Path $Paths.WebNext 'build_number.txt') -Value $BuildInfo.Number
        Set-Content -Encoding ASCII -LiteralPath (Join-Path $Paths.WebNext 'commit.txt') -Value $BuildInfo.Commit
        return
    }

    Write-Info 'Server: dart pub get --enforce-lockfile'
    Invoke-Native 'dart' @('pub', 'get', '--enforce-lockfile') $Paths.ServerDir 'dart pub get'
    Write-Info 'Server: dart build cli (downloads SQLite on the first build)'
    # `dart build cli` DELETES its -o folder first: never point it at a
    # folder in use.
    Invoke-Native 'dart' @('build', 'cli', '-t', 'bin\server.dart', '-o', $Paths.CliNext) $Paths.ServerDir 'dart build cli'
    $exe = Join-Path $Paths.CliNext 'bundle\bin\server.exe'
    if (-not (Test-Path -LiteralPath $exe)) { throw "the server build produced no $exe" }

    Write-Info 'Web app: flutter pub get --enforce-lockfile'
    Invoke-Native 'flutter' @('pub', 'get', '--enforce-lockfile') $Paths.RepoDir 'flutter pub get'
    Write-Info "Web app: flutter build web (build $($BuildInfo.Number))"
    # Same flags as build.bat: no service worker (stale caches), relative
    # API URLs (same origin), and the build number for System Settings.
    Invoke-Native 'flutter' @('build', 'web', '--pwa-strategy=none',
        "--dart-define=BUILD_NUMBER=$($BuildInfo.Number)", '--dart-define=API_BASE_URL=',
        '-o', $Paths.WebNext) $Paths.RepoDir 'flutter build web'
    if (-not (Test-Path -LiteralPath (Join-Path $Paths.WebNext 'index.html'))) {
        throw "the web build produced no index.html in $($Paths.WebNext)"
    }
    Set-Content -Encoding ASCII -LiteralPath (Join-Path $Paths.WebNext 'build_number.txt') -Value $BuildInfo.Number
    Set-Content -Encoding ASCII -LiteralPath (Join-Path $Paths.WebNext 'commit.txt') -Value $BuildInfo.Commit
}

function Get-FreePort {
    $l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
    $l.Start(); $port = $l.LocalEndpoint.Port; $l.Stop()
    return $port
}

# Starts the STAGED build on a spare port against a COPY of the data and
# checks it, before the real service is touched. A build that cannot start
# never reaches the kiosk.
function Test-StagedBuild($Paths, $BuildInfo, [string]$DataDir, [string]$DbName = 'dart_games.db') {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("dart_games_smoke_" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $proc = $null
    try {
        Invoke-TestFailpoint 'smoke'
        New-Item -ItemType Directory -Force -Path $tmp | Out-Null
        if ($DataDir -and (Test-Path -LiteralPath $DataDir)) { Copy-Tree $DataDir $tmp }
        $dbName = $DbName
        $port = Get-FreePort
        $exe = Join-Path $Paths.CliNext 'bundle\bin\server.exe'
        $argList = @('--port', "$port", '--web-root', "`"$($Paths.WebNext)`"",
            '--data-dir', "`"$tmp`"", '--db-path', "`"$(Join-Path $tmp $dbName)`"",
            '--sidecar-dir', "`"$($Paths.SidecarDir)`"")
        Write-Info "Trying the new build on port $port with a copy of the data..."
        $proc = Start-Process -FilePath $exe -ArgumentList $argList -WorkingDirectory $Paths.ServerDir `
            -WindowStyle Hidden -PassThru
        $problem = Test-ServerHealthy -Port $port -TimeoutSec 60 -ExpectBuild $BuildInfo.Number
        if ($problem) { throw "the new build failed its trial run: $problem" }
    } finally {
        if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue; $proc.WaitForExit(10000) | Out-Null }
        Start-Sleep -Milliseconds 500
        Remove-TreeIfPresent $tmp
    }
}

# Moves the staged build into place. The service MUST be stopped.
function Install-StagedBuild($Paths) {
    $cfg = Get-ServiceConfig $Paths
    Invoke-TestFailpoint 'swap'
    Copy-Tree $Paths.CliNext $Paths.CliDir
    Copy-Tree $Paths.WebNext $cfg.WebRoot
    Update-ServiceXmlForNewBuild $Paths $Paths.BundleExe
    Remove-TreeIfPresent $Paths.CliNext
    Remove-TreeIfPresent $Paths.WebNext
    # Harness only: make the new build start on an empty database, to
    # prove the after-update data check catches lost data and rolls back.
    if ((Test-KioskHarness) -and $env:DART_GAMES_TEST_WIPE_DATA -eq '1') {
        Get-ChildItem -LiteralPath $cfg.DataDir -Filter 'dart_games.db*' -File | Remove-Item -Force
    }
}

# ---------------------------------------------------------------------------
# Preflight
# ---------------------------------------------------------------------------

function Test-TcpReachable([string]$HostName, [int]$Port = 443, [int]$TimeoutMs = 4000) {
    $c = New-Object System.Net.Sockets.TcpClient
    try {
        $ar = $c.BeginConnect($HostName, $Port, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne($TimeoutMs)) { return $false }
        $c.EndConnect($ar); return $true
    } catch { return $false } finally { $c.Close() }
}

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Checks everything that can be checked before touching anything. Prints a
# PASS/WARN/FAIL line each and throws if any check FAILs.
function Invoke-KioskPreflight($Paths, [switch]$Install) {
    $fails = New-Object System.Collections.Generic.List[string]
    $line = {
        param($state, $text)
        Write-Host ("   {0,-4}  {1}" -f $state, $text)
        if ($state -eq 'FAIL') { $fails.Add($text) }
    }

    if (Test-KioskHarness) { & $line 'PASS' 'administrator (harness: not required)' }
    elseif (Test-IsAdmin) { & $line 'PASS' 'running as administrator' }
    else { & $line 'FAIL' 'not running as administrator' }

    # cmd.exe breaks on these in a path; spaces are fine.
    if ($Paths.RepoDir -match '[!%^&]') {
        & $line 'FAIL' "the folder path contains ! % ^ or & - move the kiosk folder: $($Paths.RepoDir)"
    } else { & $line 'PASS' "folder path OK: $($Paths.RepoDir)" }

    foreach ($tool in 'git', 'dart', 'flutter', 'robocopy') {
        if (Get-Command $tool -ErrorAction SilentlyContinue) { & $line 'PASS' "$tool found" }
        else { & $line 'FAIL' "$tool not found on PATH" }
    }

    $cfg = $null
    if (-not $Install) {
        if (Test-Path -LiteralPath $Paths.WinSW) { & $line 'PASS' 'WinSW (dart-games-service.exe) present' }
        else { & $line 'FAIL' "WinSW missing: $($Paths.WinSW)" }
        try {
            $cfg = Get-ServiceConfig $Paths
            & $line 'PASS' "service config readable (port $($cfg.Port))"
        } catch { & $line 'FAIL' "service config: $($_.Exception.Message)" }
        if (Test-KioskHarness) { & $line 'PASS' 'service registered (harness: not required)' }
        elseif (Get-KioskService) { & $line 'PASS' "service $script:ServiceId is installed" }
        else { & $line 'FAIL' "service $script:ServiceId is not installed - run install_service.bat" }
    }

    # Disk: a backup (data + web + program) plus staging copies of web and
    # program, plus headroom for the builds. Everything is on one disk.
    try {
        $need = 3GB
        if ($cfg) {
            $data = (Get-TreeStats $cfg.DataDir).Bytes
            $web = (Get-TreeStats $cfg.WebRoot).Bytes
            $exe = (Get-TreeStats (Split-Path $cfg.Exe -Parent)).Bytes
            $need = 2 * ($data + $web + $exe) + 3GB
        }
        $drive = (Get-Item -LiteralPath $Paths.RepoDir).PSDrive
        $free = (Get-PSDrive -Name $drive.Name).Free
        $msg = "{0:N1} GB free on {1}:, {2:N1} GB needed" -f ($free / 1GB), $drive.Name, ($need / 1GB)
        if ($free -ge $need) { & $line 'PASS' $msg } else { & $line 'FAIL' "not enough disk space: $msg" }
    } catch { & $line 'WARN' "could not check disk space: $($_.Exception.Message)" }

    foreach ($h in 'github.com', 'pub.dev', 'storage.googleapis.com') {
        if (Test-TcpReachable $h) { & $line 'PASS' "network: $h reachable" }
        else { & $line 'FAIL' "network: cannot reach $h (needed to download packages and SQLite)" }
    }

    $st = Get-NativeOutput 'git' @('-C', $Paths.RepoDir, 'status', '--porcelain', '--untracked-files=no')
    if ($st.ExitCode -eq 0 -and -not $st.Text.Trim()) { & $line 'PASS' 'no local changes in the code folder' }
    elseif ($st.ExitCode -eq 0) { & $line 'WARN' "local changes in the code folder: $($st.Text -replace "`n", '; ')" }

    if ($cfg) {
        $snap = Get-ServerSnapshot $cfg.Port -WithSidecar
        if ($snap.Reachable) {
            & $line 'PASS' ("running build answers: {0} players" -f $snap.PlayerCount)
            if ($snap.SidecarOk) { & $line 'PASS' 'face landmarks (Python/MediaPipe) working' }
            else { & $line 'WARN' 'face landmarks (Python/MediaPipe) not working now - the update will not check it' }
        } else {
            & $line 'WARN' "the running service does not answer on port $($cfg.Port) - data counts cannot be compared after the update"
        }
    }

    Invoke-TestFailpoint 'preflight'
    if ($fails.Count -gt 0) {
        throw "preflight failed: $($fails -join '; ')"
    }
}

Export-ModuleMember -Function *
