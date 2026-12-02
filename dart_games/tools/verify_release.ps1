# ============================================================
# Release check before a kiosk update (tools\verify_release.ps1)
# ============================================================
# There is no CI. Run this on the development machine before any kiosk
# update (tools\verify_release.bat). It stops at the first failure and
# prints one PASS/FAIL line per stage:
#
#   analyze   flutter analyze lib/ test/   (errors fail; infos/warnings don't)
#   flutter   flutter test
#   server    cd server && dart test
#   bundle    dart build cli, start the exe on a spare port against an
#             empty data folder, check /api/v1/health, stop it
#   web       flutter build web (release) into a temp folder
#   harness   tools\kiosk_harness\Invoke-KioskHarness.ps1 (all scenarios;
#             tests the COMMITTED code - commit first)
#
#   -Skip harness,web     skip stages by name
#
# The UI suite takes hours and is not run here; the commands are printed
# at the end.
# ============================================================
param([string[]]$Skip = @())

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$results = New-Object System.Collections.Generic.List[object]
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('dg_verify_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

function Invoke-Stage([string]$Name, [string]$What, [scriptblock]$Body) {
    if ($Skip -contains $Name) { $results.Add([pscustomobject]@{ Stage = $Name; State = 'SKIP'; Secs = 0; What = $What }); return }
    Write-Host ''
    Write-Host "=== $Name - $What"
    $t0 = Get-Date
    $old = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & $Body
        $ok = $?
        if ($LASTEXITCODE -ne 0) { $ok = $false }
    } catch {
        Write-Host "    $($_.Exception.Message)"
        $ok = $false
    } finally { $ErrorActionPreference = $old }
    $results.Add([pscustomobject]@{ Stage = $Name; State = $(if ($ok) { 'PASS' } else { 'FAIL' }); Secs = [int]((Get-Date) - $t0).TotalSeconds; What = $What })
    if (-not $ok) { throw "stage '$Name' failed" }
}

$verdict = 'PASS'
try {
    Push-Location $repo
    Invoke-Stage 'analyze' 'flutter analyze lib/ test/ (no errors)' {
        flutter analyze lib/ test/ --no-fatal-infos --no-fatal-warnings
    }
    Invoke-Stage 'flutter' 'flutter test' { flutter test --reporter=compact }
    Invoke-Stage 'server' 'cd server && dart test' {
        Push-Location (Join-Path $repo 'server'); try { dart test --reporter=compact } finally { Pop-Location }
    }
    Invoke-Stage 'bundle' 'dart build cli + start the bundled server + /api/v1/health' {
        $out = Join-Path $tmp 'cli'
        Push-Location (Join-Path $repo 'server')
        try { dart build cli -t bin\server.dart -o $out; if ($LASTEXITCODE -ne 0) { throw 'dart build cli failed' } }
        finally { Pop-Location }
        $l = New-Object System.Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0); $l.Start(); $port = $l.LocalEndpoint.Port; $l.Stop()
        $data = Join-Path $tmp 'data'
        $p = Start-Process -FilePath (Join-Path $out 'bundle\bin\server.exe') -ArgumentList @('--port', "$port", '--data-dir', "`"$data`"") -WindowStyle Hidden -PassThru
        try {
            $h = $null
            foreach ($i in 1..30) { try { $h = Invoke-RestMethod "http://127.0.0.1:$port/api/v1/health" -TimeoutSec 2; break } catch { Start-Sleep 1 } }
            if (-not $h -or $h.status -ne 'ok') { throw 'the bundled server did not answer /api/v1/health' }
            Write-Host "    bundled server OK: schema $($h.schemaVersion), $($h.playerCount) players"
            $global:LASTEXITCODE = 0
        } finally { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
    }
    Invoke-Stage 'web' 'flutter build web (release)' {
        flutter build web --pwa-strategy=none --dart-define=API_BASE_URL= -o (Join-Path $tmp 'web')
    }
    Invoke-Stage 'harness' 'kiosk update harness (all scenarios)' {
        powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'kiosk_harness\Invoke-KioskHarness.ps1')
    }
} catch {
    $verdict = 'FAIL'
} finally {
    Pop-Location
    Start-Sleep -Milliseconds 500
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host '================ release check ================'
foreach ($r in $results) { Write-Host ('  {0,-4}  {1,-8} {2,5}s  {3}' -f $r.State, $r.Stage, $r.Secs, $r.What) }
Write-Host "  VERDICT: $verdict"
Write-Host '==============================================='
Write-Host ''
Write-Host 'Not run here - the UI suite (hours). Run it in batches of three games:'
Write-Host '  run_ui_tests_parallel.bat target_tag carnival_derby monster_mash'
Write-Host '  run_ui_tests_parallel.bat reef_royale clockwork_quest lunar_lander'
Write-Host '  run_ui_tests_parallel.bat pirates_grid gladiator_arena tiki_golf'
Write-Host '  run_ui_tests_parallel.bat home_screen pause_modal treasure_divide'
exit $(if ($verdict -eq 'PASS') { 0 } else { 1 })
