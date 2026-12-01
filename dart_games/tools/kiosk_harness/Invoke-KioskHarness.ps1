# ============================================================
# Kiosk update harness (tools\kiosk_harness\Invoke-KioskHarness.ps1)
# ============================================================
# Proves the kiosk update works - and fails safely - WITHOUT a kiosk.
# Each scenario builds a fake kiosk: a real git clone of this repository,
# checked out at build 918 (e4fde55, what the kiosk runs today), in a
# folder whose path contains spaces, with
#   - the OLD single-exe server (built from e4fde55) as the "service",
#   - a WinSW stand-in (fake_winsw.dart) that re-reads the XML on every
#     start, as WinSW does,
#   - a service XML in install_service's format, with an ANSI password
#     containing '&' and a non-ASCII byte,
#   - generated data (players + game history).
# The "origin" is a local bare repository whose master is this repo's
# HEAD - so COMMIT FIRST: the harness tests what is committed.
#
# Usage (from dart_games):
#   powershell -ExecutionPolicy Bypass -File tools\kiosk_harness\Invoke-KioskHarness.ps1
#   ... -Scenario bridge-true,fail-health      run some scenarios
#   ... -List                                  list scenarios
#
# Runs unelevated: a `net.exe` shim (net_shim.dart) answers the admin check, and
# DART_GAMES_KIOSK_HARNESS=1 relaxes the checks that need a real Windows
# service. Nothing outside -Root is touched.
# ============================================================
param(
    [string]$Root = (Join-Path ([IO.Path]::GetTempPath()) 'dg kiosk harness'),
    [string[]]$Scenario = @('all'),
    [string]$OldCommit = 'e4fde55',
    [switch]$List,
    [switch]$KeepKiosks
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$repoDir = (Resolve-Path (Join-Path $here '..\..')).Path
$gitRoot = (git -C $repoDir rev-parse --show-toplevel).Trim() -replace '/', '\'
$head = (git -C $repoDir rev-parse HEAD).Trim()
$cache = Join-Path $Root 'cache'
$shims = Join-Path $cache 'shims'

Import-Module (Join-Path $repoDir 'kiosk_tools.psm1') -Force -DisableNameChecking

$scenarios = [ordered]@{
    'bridge-true'      = 'Dress rehearsal: old updater, autocrlf=true, REAL build'
    'bridge-false'     = 'Old updater, autocrlf=false (prebuilt)'
    'bridge-input'     = 'Old updater, autocrlf=input (prebuilt)'
    'bridge-negative'  = 'Negative control: no .gitattributes exception, autocrlf=false'
    'utf8-crlf'        = 'Old updater in a UTF-8 console (chcp 65001), CRLF checkout'
    'utf8-lf'          = 'Old updater, UTF-8 console + LF checkout: build 918 itself misreads - must stop untouched'
    'fail-pull'        = 'Step 1: pull fails (dirty tree) - service untouched'
    'fail-preflight'   = 'Step 3: preflight fails - service untouched'
    'fail-flutter'     = 'Step 4: Flutter SDK step fails - service untouched'
    'fail-build'       = 'Step 5: build fails - service untouched'
    'fail-trial'       = 'Step 5: trial run fails - service untouched'
    'fail-swap'        = 'Step 7: swap fails - automatic rollback'
    'fail-start'       = 'Step 7: service start fails - automatic rollback'
    'fail-health'      = 'Step 8: health check fails - automatic rollback'
    'fail-datacount'   = 'Step 8: new build sees no data - count check rolls back'
    'manual-rollback'  = 'rollback_service: keep data, then restore data'
    'schema-refusal'   = 'rollback_service refuses keep-data when data is newer'
    'prune'            = 'Backups pruned to 3; incomplete backups removed'
    'update-kiosk'     = 'update_kiosk.bat: stash local changes, leave a gone branch'
    'check-mode'       = 'update_kiosk.bat --check changes nothing'
    'flutter-spaces'   = 'check_flutter_version.ps1 with an SDK path containing spaces'
}
if ($List) { $scenarios.GetEnumerator() | ForEach-Object { '{0,-16} {1}' -f $_.Key, $_.Value }; exit 0 }
# `-File` passes "a,b" as ONE string: split on commas.
$Scenario = @($Scenario | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$run = if ($Scenario -contains 'all') { @($scenarios.Keys) } else { $Scenario }
foreach ($s in $run) { if (-not $scenarios.Contains($s)) { throw "unknown scenario '$s' (use -List)" } }

function Say([string]$m) { Write-Host "[harness] $m" }

# ---------------------------------------------------------------------------
# Cached inputs
# ---------------------------------------------------------------------------
# The block runs in a child scope of this function, so this function's own
# variables must not shadow the caller's (dynamic scoping): hence __ names.
function Invoke-Checked([string]$What, [scriptblock]$Block) {
    $__eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $__out = & $Block 2>&1 | ForEach-Object { "$_" }; $__code = $LASTEXITCODE }
    finally { $ErrorActionPreference = $__eap }
    if ($__code -ne 0) { $__out | Select-Object -Last 20 | ForEach-Object { Write-Host "    $_" }; throw "$What failed ($__code)" }
}

function Initialize-Cache {
    New-Item -ItemType Directory -Force -Path $cache | Out-Null
    $winsw = Join-Path $cache 'fake_winsw.exe'
    if (-not (Test-Path $winsw)) {
        Say 'compiling the WinSW stand-in'
        Invoke-Checked 'dart compile fake_winsw' { dart compile exe (Join-Path $here 'fake_winsw.dart') -o $winsw }
    }
    $net = Join-Path $shims 'net.exe'
    if (-not (Test-Path $net)) {
        New-Item -ItemType Directory -Force -Path $shims | Out-Null
        Invoke-Checked 'dart compile net shim' { dart compile exe (Join-Path $here 'net_shim.dart') -o $net }
    }
    $old = Join-Path $cache 'old_server.exe'
    if (-not (Test-Path $old)) {
        Say "building the build-918 server ($OldCommit) with dart compile exe"
        $wt = Join-Path $cache 'old src'
        if (Test-Path $wt) { git -C $repoDir worktree remove --force $wt 2>$null; Remove-TreeIfPresent $wt }
        Invoke-Checked 'worktree add' { git -C $repoDir worktree add --detach $wt $OldCommit }
        try {
            $srv = Join-Path $wt 'dart_games\server'
            Invoke-Checked 'old pub get' { Push-Location $srv; try { dart pub get } finally { Pop-Location } }
            Invoke-Checked 'old compile' { Push-Location $srv; try { dart compile exe bin\server.dart -o $old } finally { Pop-Location } }
        } finally {
            git -C $repoDir worktree remove --force $wt 2>$null | Out-Null
        }
    }
    $pre = Join-Path $cache 'prebuilt'
    $stampFile = Join-Path $pre 'head.txt'
    if (-not (Test-Path $stampFile) -or (Get-Content $stampFile) -ne $head) {
        Say "prebuilding HEAD ($($head.Substring(0,7))) once for the quick scenarios"
        Remove-TreeIfPresent $pre
        New-Item -ItemType Directory -Force -Path $pre | Out-Null
        $src = Join-Path $cache 'head src'
        if (Test-Path $src) { git -C $repoDir worktree remove --force $src 2>$null; Remove-TreeIfPresent $src }
        Invoke-Checked 'worktree add HEAD' { git -C $repoDir worktree add --detach $src $head }
        try {
            $app = Join-Path $src 'dart_games'
            Invoke-Checked 'server pub get' { Push-Location "$app\server"; try { dart pub get --enforce-lockfile } finally { Pop-Location } }
            Invoke-Checked 'dart build cli' { Push-Location "$app\server"; try { dart build cli -t bin\server.dart -o (Join-Path $pre 'cli') } finally { Pop-Location } }
            Invoke-Checked 'flutter pub get' { Push-Location $app; try { flutter pub get --enforce-lockfile } finally { Pop-Location } }
            Invoke-Checked 'flutter build web' { Push-Location $app; try { flutter build web --pwa-strategy=none --dart-define=API_BASE_URL= -o (Join-Path $pre 'web') } finally { Pop-Location } }
        } finally {
            git -C $repoDir worktree remove --force $src 2>$null | Out-Null
        }
        Set-Content -LiteralPath $stampFile -Value $head
    }
    $web = Join-Path $cache 'old web'
    if (-not (Test-Path $web)) {
        New-Item -ItemType Directory -Force -Path $web | Out-Null
        Set-Content -LiteralPath (Join-Path $web 'index.html') -Value '<html><body>flutter - build 918 stand-in</body></html>'
        Set-Content -Encoding ASCII -LiteralPath (Join-Path $web 'build_number.txt') -Value '918'
    }
    $data = Join-Path $cache 'fixture data'
    if (-not (Test-Path (Join-Path $data 'dart_games.db'))) {
        Say 'generating fixture data with the old server'
        New-Item -ItemType Directory -Force -Path $data | Out-Null
        $port = Get-FreePort
        $p = Start-Process -FilePath $old -ArgumentList @('--port', "$port", '--data-dir', "`"$data`"") -WindowStyle Hidden -PassThru
        try {
            $deadline = (Get-Date).AddSeconds(30)
            while ((Get-Date) -lt $deadline) { try { Invoke-WebRequest "http://127.0.0.1:$port/api/v1/players" -UseBasicParsing -TimeoutSec 2 | Out-Null; break } catch { Start-Sleep 1 } }
            foreach ($i in 1..3) {
                $body = @{ id = "fixture-$i"; name = "Fixture Player $i"; createdAt = '2026-12-01T00:00:00.000' } | ConvertTo-Json
                Invoke-WebRequest "http://127.0.0.1:$port/api/v1/players" -Method Post -Body $body -ContentType 'application/json' -UseBasicParsing | Out-Null
                foreach ($g in 1..$i) {
                    $h = @{ gameName = 'Target Tag'; timestamp = '2026-12-01T00:00:00.000'; durationMs = 1000 } | ConvertTo-Json
                    Invoke-WebRequest "http://127.0.0.1:$port/api/v1/players/fixture-$i/history" -Method Post -Body $h -ContentType 'application/json' -UseBasicParsing | Out-Null
                }
            }
        } finally {
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Start-Sleep 1
        }
    }
}

function Initialize-Origins {
    $origin = Join-Path $Root 'origin.git'
    Remove-TreeIfPresent $origin
    Invoke-Checked 'clone bare origin' { git clone -q --bare --shared $gitRoot $origin }
    Invoke-Checked 'origin master = HEAD' { git -C $origin update-ref refs/heads/master $head }
    # Like GitHub: origin's default branch is master. Without this the
    # clone checks out whatever branch the dev repo is on.
    Invoke-Checked 'origin HEAD' { git -C $origin symbolic-ref HEAD refs/heads/master }

    # Negative control: the same code with the update_service.bat
    # exception removed from .gitattributes.
    $neg = Join-Path $Root 'origin noexc.git'
    Remove-TreeIfPresent $neg
    $work = Join-Path $Root 'noexc work'
    Remove-TreeIfPresent $work
    Invoke-Checked 'clone work' { git clone -q --shared -c core.longpaths=true $origin $work }
    $ga = Join-Path $work 'dart_games\.gitattributes'
    $text = (Get-Content -LiteralPath $ga) | Where-Object { $_ -notmatch '^update_service\.bat\s' }
    Set-Content -LiteralPath $ga -Value $text
    Invoke-Checked 'commit noexc' { git -C $work -c user.name=harness -c user.email=harness@localhost commit -q -am 'harness: drop the update_service.bat exception' }
    Invoke-Checked 'clone bare noexc' { git clone -q --bare $work $neg }
    Remove-TreeIfPresent $work
}

# ---------------------------------------------------------------------------
# A fake kiosk
# ---------------------------------------------------------------------------
$Password = "p&amp;ss$([char]0xE9)!x"   # as it appears inside the XML

function New-FakeKiosk([string]$Name, [string]$AutoCrlf = 'true', [string]$Origin = 'origin.git') {
    $dir = Join-Path $Root $Name
    if (Test-Path $dir) { Stop-FakeService $dir; Remove-TreeIfPresent $dir }
    $originPath = Join-Path $Root $Origin
    Invoke-Checked "clone $Name" { git clone -q --shared -c "core.autocrlf=$AutoCrlf" -c core.longpaths=true $originPath $dir }
    # The kiosk is on master at build 918, tracking origin/master.
    Invoke-Checked 'master at 918' { git -C $dir checkout -q -B master $OldCommit }
    Invoke-Checked 'track origin' { git -C $dir branch -q --set-upstream-to=origin/master master }
    $kd = Join-Path $dir 'dart_games'
    Copy-Item (Join-Path $cache 'fake_winsw.exe') (Join-Path $kd 'dart-games-service.exe')
    Copy-Item (Join-Path $cache 'old_server.exe') (Join-Path $kd 'server\bin\server.exe')
    Copy-Tree (Join-Path $cache 'old web') (Join-Path $kd 'build\web')
    Copy-Tree (Join-Path $cache 'fixture data') (Join-Path $kd 'server\data')
    $port = Get-FreePort
    $xml = @(
        '<?xml version="1.0" encoding="UTF-8"?>', '<service>', '  <id>DartGamesServer</id>',
        '  <name>Dart Games Server</name>',
        "  <executable>$kd\server\bin\server.exe</executable>",
        "  <arguments>--port $port --web-root `"$kd\build\web`" --data-dir `"$kd\server\data`" --db-path `"$kd\server\data\dart_games.db`"</arguments>",
        "  <workingdirectory>$kd\server</workingdirectory>",
        '  <startmode>Automatic</startmode>',
        '  <serviceaccount>', '    <domain>.</domain>', '    <user>kiosk</user>',
        "    <password>$Password</password>", '    <allowservicelogon>true</allowservicelogon>',
        '  </serviceaccount>', '</service>', '') -join "`r`n"
    [IO.File]::WriteAllText((Join-Path $kd 'dart-games-service.xml'), $xml, [Text.Encoding]::Default)
    Invoke-Checked 'start old service' { & (Join-Path $kd 'dart-games-service.exe') start }
    $k = [pscustomobject]@{
        Dir = $dir; Kd = $kd; Port = $port; AutoCrlf = $AutoCrlf
        XmlBytes = [IO.File]::ReadAllBytes((Join-Path $kd 'dart-games-service.xml'))
        PrefixBytes = Get-PrefixBytes (Join-Path $kd 'update_service.bat')
        Pid = (Get-Content (Join-Path $kd 'fake_service.pid')).Trim()
        Before = $null
    }
    $k.Before = Wait-Answer $k
    return $k
}

# The bytes of the first 145 lines - the FROZEN part - as on disk.
function Get-PrefixBytes([string]$File) {
    $b = [IO.File]::ReadAllBytes($File)
    $lines = 0
    for ($i = 0; $i -lt $b.Length; $i++) {
        if ($b[$i] -eq 10) { $lines++; if ($lines -eq 145) { return $b[0..$i] } }
    }
    return $b
}

function Stop-FakeService([string]$Dir) {
    $exe = Join-Path $Dir 'dart_games\dart-games-service.exe'
    if (Test-Path $exe) { & $exe stop 2>$null | Out-Null }
}

function Wait-Answer($K, [int]$Seconds = 30) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        $s = Get-ServerSnapshot $K.Port
        if ($s.Reachable) { return $s }
        Start-Sleep 1
    }
    throw "fake kiosk on port $($K.Port) did not answer"
}

function Get-ServedBuild($K) {
    try { return (Invoke-WebRequest "http://127.0.0.1:$($K.Port)/build_number.txt" -UseBasicParsing -TimeoutSec 5).Content.Trim() }
    catch { return "(no answer: $($_.Exception.Message))" }
}

# Runs a batch file the way an operator would, with Enter piped in for the
# branch menu. Returns exit code + output.
# Runs in its OWN (hidden) console, like a double-click, so it gets the
# system's default console code page rather than whatever the calling
# shell uses. -CodePage forces one (chcp) for the code-page scenarios.
function Invoke-KioskBat($K, [string]$Bat, [string]$BatArgs = '', [hashtable]$Env = @{}, [int]$TimeoutSec = 1500, [int]$CodePage = 0) {
    $in = Join-Path $Root 'enter.txt'
    [IO.File]::WriteAllText($in, "`r`n`r`n`r`n")
    $out = Join-Path $Root "out $([guid]::NewGuid().ToString('N').Substring(0,6)).txt"
    $saved = @{}
    $vars = @{ DART_GAMES_KIOSK_HARNESS = '1'; DART_GAMES_NO_PAUSE = '1'; PATH = "$shims;$env:PATH" } + $Env
    foreach ($name in $vars.Keys) { $saved[$name] = [Environment]::GetEnvironmentVariable($name); [Environment]::SetEnvironmentVariable($name, $vars[$name]) }
    Write-Host "    run   $Bat $BatArgs (net resolves to: $((Get-Command net -ErrorAction SilentlyContinue).Source))"
    try {
        $chcp = if ($CodePage) { "chcp $CodePage >nul & " } else { '' }
        $p = Start-Process -FilePath 'cmd.exe' -ArgumentList "/c `"$chcp`"$(Join-Path $K.Kd $Bat)`" $BatArgs`"" `
            -WorkingDirectory $K.Kd -RedirectStandardInput $in -RedirectStandardOutput $out `
            -RedirectStandardError "$out.err" -WindowStyle Hidden -PassThru
        $null = $p.Handle   # without this, ExitCode is empty after the exit
        # The OLD update_service.bat stops at `pause <CON` on its error
        # paths, which waits for a key forever. Stop as soon as it asks.
        $deadline = (Get-Date).AddSeconds($TimeoutSec)
        $code = $null
        while ($null -eq $code) {
            if ($p.WaitForExit(2000)) { $code = $p.ExitCode; break }
            $sofar = if (Test-Path $out) { Get-Content -Raw $out -ErrorAction SilentlyContinue } else { '' }
            if ($sofar -match 'Press any key to continue') {
                Start-Sleep -Seconds 1
                & taskkill /PID $p.Id /T /F 2>$null | Out-Null
                $code = 'paused'
            } elseif ((Get-Date) -gt $deadline) {
                & taskkill /PID $p.Id /T /F 2>$null | Out-Null
                $code = 'timeout'
            }
        }
    } finally {
        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    }
    $text = ''
    if (Test-Path $out) { $text += Get-Content -Raw $out }
    if (Test-Path "$out.err") { $text += Get-Content -Raw "$out.err" }
    Remove-Item $out, "$out.err" -ErrorAction SilentlyContinue
    # Kept for reading after a failure.
    Set-Content -LiteralPath (Join-Path $Root "output $(Split-Path $K.Dir -Leaf).txt") -Value $text
    return [pscustomobject]@{ Code = $code; Text = $text }
}

function Invoke-Rollback($K, [string]$Answers) {
    $in = Join-Path $Root 'answers.txt'
    [IO.File]::WriteAllText($in, $Answers)
    $out = Join-Path $Root 'rollback out.txt'
    $env:DART_GAMES_KIOSK_HARNESS = '1'
    try {
        $p = Start-Process -FilePath 'powershell' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
            "`"$(Join-Path $K.Kd 'service_backup.ps1')`"", '-RepoDir', "`"$($K.Kd)`"", '-Action', 'Rollback') `
            -RedirectStandardInput $in -RedirectStandardOutput $out -NoNewWindow -PassThru
        # Not -Wait: that waits for the whole process tree, and the restarted
        # (fake) service is a descendant that keeps running.
        $null = $p.Handle
        if (-not $p.WaitForExit(300000)) { & taskkill /PID $p.Id /T /F 2>$null | Out-Null }
    } finally { Remove-Item Env:DART_GAMES_KIOSK_HARNESS -ErrorAction SilentlyContinue }
    return [pscustomobject]@{ Code = $p.ExitCode; Text = (Get-Content -Raw $out) }
}

# ---------------------------------------------------------------------------
# Assertions
# ---------------------------------------------------------------------------
$script:fails = New-Object System.Collections.Generic.List[string]
function Check([bool]$Ok, [string]$What) {
    if ($Ok) { Write-Host "    ok    $What" } else { Write-Host "    FAIL  $What"; $script:fails.Add($What) }
}
function Test-BytesEqual([byte[]]$A, [byte[]]$B) {
    if ($A.Length -ne $B.Length) { return $false }
    for ($i = 0; $i -lt $A.Length; $i++) { if ($A[$i] -ne $B[$i]) { return $false } }
    return $true
}
function Get-Xml($K) { return [IO.File]::ReadAllBytes((Join-Path $K.Kd 'dart-games-service.xml')) }
function Get-Backups($K) { $b = Join-Path $K.Kd 'backups'; if (Test-Path $b) { return @(Get-ChildItem $b -Directory) } else { return @() } }
function Get-LastUpdate($K) { $f = Join-Path $K.Kd 'last_update.txt'; if (Test-Path $f) { return Get-Content -Raw $f } else { return '' } }
function Get-NewBuildNumber($K) { return (git -C $K.Dir rev-list --count origin/master).Trim() }

function Assert-Untouched($K, $R) {
    Check ((Get-Content (Join-Path $K.Kd 'fake_service.pid') -ErrorAction SilentlyContinue) -eq $K.Pid) 'the old service was never stopped (same process)'
    Check (Test-BytesEqual (Get-Xml $K) $K.XmlBytes) 'service XML byte-identical'
    Check ((Get-Backups $K).Count -eq 0) 'no backup was taken'
    Check ((Get-ServedBuild $K) -eq '918') 'still serving build 918'
    $s = Get-ServerSnapshot $K.Port
    Check ($s.PlayerCount -eq $K.Before.PlayerCount -and $s.GamesPlayed -eq $K.Before.GamesPlayed) 'data unchanged'
}

function Assert-RolledBack($K, $R) {
    Check ($R.Code -ne 0 -and $R.Code -ne 'timeout' -and $R.Code -ne 'paused') "updater reported failure (exit $($R.Code))"
    Check ((Get-LastUpdate $K) -match 'rolled back to build 918') 'last_update.txt says rolled back to 918'
    Check ((Get-ServedBuild $K) -eq '918') 'serving build 918 again'
    Check (Test-BytesEqual (Get-Xml $K) $K.XmlBytes) 'service XML byte-identical to before the update'
    $s = Get-ServerSnapshot $K.Port
    Check ($s.PlayerCount -eq $K.Before.PlayerCount -and $s.GamesPlayed -eq $K.Before.GamesPlayed) "data intact ($($s.PlayerCount) players, $($s.GamesPlayed) games)"
    Check ((Get-Backups $K).Count -ge 1) 'backup kept'
}

function Assert-Updated($K, $R) {
    Check ($R.Code -eq 0) "updater exit code 0 (got $($R.Code))"
    $new = Get-NewBuildNumber $K
    Check ((Get-LastUpdate $K) -match 'Result:\s+SUCCESS') 'last_update.txt says SUCCESS'
    Check ((Get-ServedBuild $K) -eq $new) "serving the new build $new"
    $s = Get-ServerSnapshot $K.Port -WithSidecar
    Check ($s.PlayerCount -eq $K.Before.PlayerCount -and $s.GamesPlayed -eq $K.Before.GamesPlayed) "data intact ($($s.PlayerCount) players, $($s.GamesPlayed) games)"
    $xml = [Text.Encoding]::Default.GetString((Get-Xml $K))
    Check ($xml -match [regex]::Escape("<executable>$($K.Kd)\server\build\cli\bundle\bin\server.exe</executable>")) 'service now runs the bundled exe'
    Check ($xml -match '--sidecar-dir') 'service arguments include --sidecar-dir'
    Check ($xml.Contains("<password>$Password</password>")) 'password bytes preserved'
    Check ((Get-Backups $K).Count -ge 1) 'a backup of build 918 exists'
    $h = $null; try { $h = Get-Json "http://127.0.0.1:$($K.Port)/api/v1/players/face-landmarks/diagnostics" 60 } catch { }
    Check ($h -and $h.sidecarFound -and $h.taskModelFound) 'face-landmarks sidecar and model found by the new server'
    try { $c = (Invoke-WebRequest "http://127.0.0.1:$($K.Port)/main.dart.js" -UseBasicParsing -TimeoutSec 10).Headers['Cache-Control'] } catch { $c = '' }
    Check ($c -eq 'no-cache') "main.dart.js served no-cache (got '$c')"
    try { Invoke-WebRequest "http://127.0.0.1:$($K.Port)/api/v1/test/reset" -Method Post -UseBasicParsing | Out-Null; $reset = 'open' } catch { $reset = $_.Exception.Response.StatusCode.value__ }
    Check ("$reset" -eq '404') "test reset route not exposed (got $reset)"
}

# ---------------------------------------------------------------------------
# Scenarios
# ---------------------------------------------------------------------------
$prebuilt = Join-Path $cache 'prebuilt'
$pre = @{ DART_GAMES_HARNESS_PREBUILT = $prebuilt }

function Invoke-Scenario([string]$Name) {
    switch ($Name) {
        'bridge-true' {
            $k = New-FakeKiosk 'kiosk crlf true' 'true'
            $r = Invoke-KioskBat $k 'update_service.bat'
            Check (Test-BytesEqual (Get-PrefixBytes (Join-Path $k.Kd 'update_service.bat')) $k.PrefixBytes) 'FROZEN prefix bytes identical before and after the pull'
            Assert-Updated $k $r
            return $k
        }
        { $_ -in 'bridge-false', 'bridge-input' } {
            $mode = $Name.Split('-')[1]
            $k = New-FakeKiosk "kiosk crlf $mode" $mode
            $r = Invoke-KioskBat $k 'update_service.bat' -Env $pre
            Check (Test-BytesEqual (Get-PrefixBytes (Join-Path $k.Kd 'update_service.bat')) $k.PrefixBytes) 'FROZEN prefix bytes identical before and after the pull'
            Assert-Updated $k $r
            return $k
        }
        'bridge-negative' {
            $k = New-FakeKiosk 'kiosk negative' 'false' 'origin noexc.git'
            $r = Invoke-KioskBat $k 'update_service.bat' -Env $pre -TimeoutSec 240
            $same = Test-BytesEqual (Get-PrefixBytes (Join-Path $k.Kd 'update_service.bat')) $k.PrefixBytes
            Check (-not $same) 'without the exception the prefix bytes CHANGE across the pull (LF -> CRLF)'
            Write-Host "    note  without the exception: exit $($r.Code); last_update: $(((Get-LastUpdate $k) -split "`n" | Select-String 'Result') -join '')"
            return $k
        }
        'utf8-crlf' {
            $k = New-FakeKiosk 'kiosk utf8 crlf' 'true'
            $r = Invoke-KioskBat $k 'update_service.bat' -Env $pre -CodePage 65001
            Check (Test-BytesEqual (Get-PrefixBytes (Join-Path $k.Kd 'update_service.bat')) $k.PrefixBytes) 'FROZEN prefix bytes identical before and after the pull'
            Assert-Updated $k $r
            return $k
        }
        'utf8-lf' {
            # cmd.exe in code page 65001 miscounts its position in an
            # LF-only batch file containing multi-byte characters - and build
            # 918's update_service.bat has some. That old script then fails
            # its own admin check before doing anything. Nothing we ship can
            # change the old file; this proves the combination is SAFE: the
            # kiosk is left exactly as it was.
            $k = New-FakeKiosk 'kiosk utf8 lf' 'false'
            $r = Invoke-KioskBat $k 'update_service.bat' -Env $pre -CodePage 65001 -TimeoutSec 120
            Check ($r.Code -ne 0) "the old script stopped (exit $($r.Code))"
            Check ((git -C $k.Dir rev-parse --short HEAD).Trim() -eq $OldCommit) 'no pull happened'
            Assert-Untouched $k $r
            return $k
        }
        'fail-pull' {
            $k = New-FakeKiosk 'kiosk fail pull' 'true'
            Add-Content -LiteralPath (Join-Path $k.Kd 'pubspec.lock') -Value '# local edit'
            $r = Invoke-KioskBat $k 'update_service.bat' -Env $pre -TimeoutSec 120
            Check ($r.Text -match 'git pull failed') 'the old script stopped at the pull'
            Assert-Untouched $k $r
            return $k
        }
        { $_ -in 'fail-preflight', 'fail-flutter', 'fail-build', 'fail-trial' } {
            $step = @{ 'fail-preflight' = 'preflight'; 'fail-flutter' = 'flutter'; 'fail-build' = 'build'; 'fail-trial' = 'smoke' }[$Name]
            $k = New-FakeKiosk "kiosk $Name" 'true'
            $r = Invoke-KioskBat $k 'update_service.bat' -Env ($pre + @{ DART_GAMES_TEST_FAIL_AT = $step })
            Check ($r.Code -eq 1) "updater exit 1 (got $($r.Code))"
            Check ((Get-LastUpdate $k) -match 'nothing on the kiosk changed') 'last_update.txt says nothing changed'
            Assert-Untouched $k $r
            return $k
        }
        { $_ -in 'fail-swap', 'fail-start', 'fail-health' } {
            $step = $Name.Split('-')[1]
            $k = New-FakeKiosk "kiosk $Name" 'true'
            $r = Invoke-KioskBat $k 'update_service.bat' -Env ($pre + @{ DART_GAMES_TEST_FAIL_AT = $step })
            Assert-RolledBack $k $r
            return $k
        }
        'fail-datacount' {
            $k = New-FakeKiosk 'kiosk fail datacount' 'true'
            $r = Invoke-KioskBat $k 'update_service.bat' -Env ($pre + @{ DART_GAMES_TEST_WIPE_DATA = '1' })
            Check ($r.Text -match 'players went from') 'the count check noticed the missing data'
            Assert-RolledBack $k $r
            return $k
        }
        'manual-rollback' {
            $k = New-FakeKiosk 'kiosk manual rollback' 'true'
            $r = Invoke-KioskBat $k 'update_service.bat' -Env $pre
            Check ($r.Code -eq 0) 'update succeeded first'
            $body = @{ id = 'after-update'; name = 'After Update'; createdAt = '2026-12-01T00:00:00.000' } | ConvertTo-Json
            Invoke-WebRequest "http://127.0.0.1:$($k.Port)/api/v1/players" -Method Post -Body $body -ContentType 'application/json' -UseBasicParsing | Out-Null
            $keep = Invoke-Rollback $k "1`r`nn`r`n"
            Check ($keep.Code -eq 0) "rollback (keep data) exit 0 (got $($keep.Code))"
            Check ((Get-ServedBuild $k) -eq '918') 'serving 918 after rollback'
            Check ((Get-ServerSnapshot $k.Port).PlayerCount -eq $k.Before.PlayerCount + 1) 'keep data: the player added after the update is still there'
            Check (Test-BytesEqual (Get-Xml $k) $k.XmlBytes) 'XML back to the build-918 config (old exe, old arguments)'
            $restore = Invoke-Rollback $k "1`r`ny`r`n"
            Check ($restore.Code -eq 0) "rollback (restore data) exit 0 (got $($restore.Code))"
            Check ((Get-ServerSnapshot $k.Port).PlayerCount -eq $k.Before.PlayerCount) 'restore data: back to the data from before the update'
            return $k
        }
        'schema-refusal' {
            $k = New-FakeKiosk 'kiosk schema' 'true'
            $r = Invoke-KioskBat $k 'update_service.bat' -Env $pre
            Check ($r.Code -eq 0) 'update succeeded first'
            Stop-FakeService $k.Dir
            $db = Join-Path $k.Kd 'server\data\dart_games.db'
            & python -I -c "import sqlite3,sys;c=sqlite3.connect(sys.argv[1]);c.execute('update schema_version set version=99');c.commit();c.close()" $db
            $res = Invoke-Rollback $k "1`r`nn`r`n"
            Check ($res.Code -eq 1) "keep-data rollback refused (exit $($res.Code))"
            Check ($res.Text -match 'database version 99') 'the refusal explains the version mismatch'
            $res2 = Invoke-Rollback $k "1`r`ny`r`n"
            Check ($res2.Code -eq 0) 'restore-data rollback is allowed'
            Check ((Get-ServedBuild $k) -eq '918') 'serving 918 after the restore-data rollback'
            return $k
        }
        'prune' {
            $k = New-FakeKiosk 'kiosk prune' 'true'
            # service_backup.ps1 only exists in the new code.
            Invoke-Checked 'fast-forward' { git -C $k.Dir merge -q --ff-only origin/master }
            Stop-FakeService $k.Dir
            $env:DART_GAMES_KIOSK_HARNESS = '1'
            try {
                $bk = Join-Path $k.Kd 'backups\20000101-000000'
                New-Item -ItemType Directory -Force -Path $bk | Out-Null   # incomplete: no COMPLETE marker
                foreach ($i in 1..4) {
                    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $k.Kd 'service_backup.ps1') -RepoDir $k.Kd -Action Backup | Out-Null
                    Start-Sleep -Seconds 1
                }
                Check ((Get-Backups $k).Count -eq 5) "5 backup folders before pruning (got $((Get-Backups $k).Count))"
                & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $k.Kd 'service_backup.ps1') -RepoDir $k.Kd -Action Prune -Keep 3 | Out-Null
            } finally { Remove-Item Env:DART_GAMES_KIOSK_HARNESS -ErrorAction SilentlyContinue }
            $left = Get-Backups $k
            Check ($left.Count -eq 3) "3 left after pruning (got $($left.Count))"
            Check (-not ($left.Name -contains '20000101-000000')) 'the incomplete backup was removed'
            return $k
        }
        'update-kiosk' {
            # A kiosk already on the new code (update_kiosk.bat exists from
            # the second update on), on a branch origin no longer has, with
            # a local edit that would block the pull.
            $k = New-FakeKiosk 'kiosk update kiosk' 'true'
            Invoke-Checked 'fast-forward' { git -C $k.Dir merge -q --ff-only origin/master }
            Invoke-Checked 'gone branch' { git -C $k.Dir checkout -q -b gone-feature }
            Add-Content -LiteralPath (Join-Path $k.Kd 'pubspec.lock') -Value '# local edit'
            $r = Invoke-KioskBat $k 'update_kiosk.bat' -Env $pre
            Check ($r.Code -eq 0) "update_kiosk.bat exit 0 (got $($r.Code))"
            Check ((git -C $k.Dir stash list) -match 'update_kiosk') 'local edit saved with git stash'
            Check ((git -C $k.Dir branch --show-current).Trim() -eq 'master') 'switched from the gone branch to master'
            Check ((Get-LastUpdate $k) -match 'Result:\s+SUCCESS') 'update succeeded'
            return $k
        }
        'check-mode' {
            $k = New-FakeKiosk 'kiosk check' 'true'
            Invoke-Checked 'fast-forward' { git -C $k.Dir merge -q --ff-only origin/master }
            $r = Invoke-KioskBat $k 'update_kiosk.bat' '--check'
            Check ($r.Code -eq 0) "--check exit 0 (got $($r.Code))"
            Check ($r.Text -match 'Preflight passed') 'preflight passed'
            Assert-Untouched $k $r
            return $k
        }
        'flutter-spaces' {
            $sdk = Split-Path (Split-Path (Get-Command flutter).Source -Parent) -Parent
            $link = Join-Path $Root 'flutter sdk link'
            if (Test-Path $link) { cmd /c rmdir "$link" | Out-Null }
            cmd /c mklink /J "$link" "$sdk" | Out-Null
            try {
                $out = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoDir 'check_flutter_version.ps1') -Flutter (Join-Path $link 'bin\flutter.bat') 2>&1 | Out-String
                Check ($LASTEXITCODE -eq 0) "check passes with an SDK path containing spaces (exit $LASTEXITCODE)"
                Check ($out -match 'OK \(minimum') 'reports the version'
            } finally { cmd /c rmdir "$link" | Out-Null }
            return $null
        }
    }
}

# ---------------------------------------------------------------------------
$dirty = "$(git -C $repoDir status --porcelain --untracked-files=no -- '*.ps1' '*.psm1' '*.bat' 'server' 'lib' 'web')".Trim()
if ($dirty) { Write-Warning "uncommitted changes - the harness tests the COMMITTED code (HEAD $($head.Substring(0,7))):`n$dirty" }

New-Item -ItemType Directory -Force -Path $Root | Out-Null
Say "root: $Root"
Initialize-Cache
Initialize-Origins

$results = [ordered]@{}
foreach ($s in $run) {
    Write-Host ''
    Say "=== $s - $($scenarios[$s])"
    $before = $script:fails.Count
    $k = $null
    $t0 = Get-Date
    try { $k = Invoke-Scenario $s }
    catch {
        Check $false "scenario threw: $($_.Exception.Message)"
        Write-Host ($_.ScriptStackTrace -split "`n" | Select-Object -First 6 | ForEach-Object { "          $_" } | Out-String)
    }
    finally {
        if ($k -and -not $KeepKiosks) { Stop-FakeService $k.Dir; Remove-TreeIfPresent $k.Dir }
        elseif ($k) { Stop-FakeService $k.Dir }
    }
    $results[$s] = @{ Ok = ($script:fails.Count -eq $before); Secs = [int]((Get-Date) - $t0).TotalSeconds }
}

Write-Host ''
Write-Host '================ kiosk harness results ================'
foreach ($e in $results.GetEnumerator()) {
    Write-Host ('  {0,-4} {1,-16} {2,5}s  {3}' -f $(if ($e.Value.Ok) { 'PASS' } else { 'FAIL' }), $e.Key, $e.Value.Secs, $scenarios[$e.Key])
}
Write-Host "  HEAD $($head.Substring(0,7)), root '$Root'"
Write-Host '======================================================='
exit $(if ($script:fails.Count -eq 0) { 0 } else { 1 })
