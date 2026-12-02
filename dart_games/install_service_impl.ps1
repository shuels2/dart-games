# ============================================================
# Dart Games - install the kiosk service (install_service_impl.ps1)
# ============================================================
# Started by install_service.bat (which asks for administrator rights).
# Re-run safe: if the service already exists it is backed up first, then
# replaced.
#
#   1. Preflight      admin, folder path, tools, disk, network, WinSW
#   2. Flutter        move the SDK to the tested version if older
#   3. Build          server + web app into staging folders (always: a
#                     re-run after `git pull` must not keep a stale web
#                     app next to a new server)
#   4. Trial run      start the staged build on a spare port with a copy
#                     of the data
#   5. Account        Windows account + password for the service
#   6. Existing       if a service is installed: stop it, back it up,
#                     uninstall it
#   7. Install        build into place, write dart-games-service.xml
#                     (Administrators-only), install, start, check
# Logged to logs\install\<timestamp>.log.
# ============================================================
param([Parameter(Mandatory = $true)][string]$RepoDir)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'kiosk_tools.psm1') -Force -DisableNameChecking

$paths = Get-KioskPaths $RepoDir
$port = 80
$dataDir = $paths.DataDefault
$webRoot = $paths.WebDefault
$logDir = Join-Path $paths.RepoDir 'logs\service'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$installLogs = Join-Path $paths.RepoDir 'logs\install'
New-Item -ItemType Directory -Force -Path $installLogs | Out-Null
$log = Join-Path $installLogs "$stamp.log"
try { Start-Transcript -LiteralPath $log -Append | Out-Null } catch { }

function Find-ServicePython {
    # An absolute interpreter path, pinned into the service as
    # DART_GAMES_PYTHON: the service account's PATH may not include the
    # user PATH entries where Python was installed. Store shims are
    # rejected - services cannot run WindowsApps.
    foreach ($cmd in 'py', 'python', 'python3') {
        if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) { continue }
        $r = Get-NativeOutput $cmd @('-c', 'import sys; print(sys.executable)')
        $exe = ($r.Text -split "`n" | Select-Object -Last 1).Trim()
        if ($r.ExitCode -ne 0 -or -not $exe) { continue }
        if ($exe -match 'WindowsApps') { Write-Info "Skipping Store-shim Python at $exe"; continue }
        return $exe
    }
    return $null
}

function Find-UserSite([string]$Python) {
    # Services don't load the user profile, so pip --user packages
    # (mediapipe, cv2) are invisible unless PYTHONPATH points at them.
    $r = Get-NativeOutput $Python @('-c', 'import site; print(site.getusersitepackages())')
    $site = ($r.Text -split "`n" | Select-Object -Last 1).Trim()
    if ($r.ExitCode -ne 0 -or -not $site) { return $null }
    if ((Test-Path -LiteralPath (Join-Path $site 'cv2')) -or (Test-Path -LiteralPath (Join-Path $site 'mediapipe'))) { return $site }
    Write-Info "User site $site has no cv2/mediapipe - not pinning PYTHONPATH."
    return $null
}

function ConvertTo-Plain([Security.SecureString]$s) {
    $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
}

$step = 'start'
$exit = 0
try {
    Write-Step '1. Preflight'
    $step = 'preflight'
    if (-not (Test-Path -LiteralPath $paths.WinSW)) {
        throw "WinSW not found: $($paths.WinSW). Download WinSW-x64.exe from https://github.com/winsw/winsw/releases, rename it to dart-games-service.exe and put it in this folder."
    }
    Invoke-KioskPreflight $paths -Install

    Write-Step '2. Flutter SDK'
    $step = 'flutter'
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $paths.RepoDir 'check_flutter_version.ps1') -Upgrade
    if ($LASTEXITCODE -ne 0) { throw 'the Flutter SDK could not be brought to the required version' }

    $info = Get-RepoBuildInfo $paths
    Write-Step "3. Building build $($info.Number)"
    $step = 'build'
    Invoke-StagedBuild $paths $info

    Write-Step '4. Trial run'
    $step = 'trial'
    Test-StagedBuild $paths $info $dataDir

    Write-Step '5. Service account'
    $step = 'account'
    Write-Host '   The service runs as a Windows account. It must be able to run the'
    Write-Host '   Python face-landmarks sidecar (see check_python_deps.bat).'
    Write-Host '   Format DOMAIN\USERNAME:  .\USERNAME = local account on this machine,'
    Write-Host '   AzureAD\USERNAME (or your tenant prefix) = Microsoft account.'
    $default = ".\$env:USERNAME"
    $user = Read-Host "   Service account [$default]"
    if (-not $user) { $user = $default }
    if ($user -notmatch '\\') { $user = ".\$user" }
    $domain, $account = $user.Split('\', 2)
    $secure = Read-Host "   Windows password for $user" -AsSecureString
    $password = ConvertTo-Plain $secure
    if (-not $password) { throw 'no password entered' }

    Write-Step '6. Existing service'
    $step = 'existing'
    $existing = Get-KioskService
    if ($existing -and (Test-Path -LiteralPath $paths.XmlPath)) {
        Stop-KioskService $paths
        $backup = New-KioskBackup $paths @((Join-Path $paths.CliNext 'bundle\bin\server.exe'))
        Write-Info "Backed up the existing install to $backup (rollback_service.bat can restore it)."
        [void](Invoke-WinSW $paths 'uninstall')
    } elseif ($existing) {
        Write-Info 'A service exists but its config file is missing - removing it.'
        [void](Invoke-WinSW $paths 'stop')
        [void](Invoke-WinSW $paths 'uninstall')
    } else {
        Write-Info 'No existing service.'
    }

    Write-Step '7. Installing'
    $step = 'install'
    Copy-Tree $paths.CliNext $paths.CliDir
    Copy-Tree $paths.WebNext $webRoot
    Remove-TreeIfPresent $paths.CliNext
    Remove-TreeIfPresent $paths.WebNext
    New-Item -ItemType Directory -Force -Path $dataDir, $logDir | Out-Null

    $python = Find-ServicePython
    $site = if ($python) { Find-UserSite $python } else { $null }
    if ($python) { Write-Info "Sidecar Python: $python" }
    else { Write-Warn 'no Python found - face landmarks will report python-not-found until Python 3.9+ is installed and this installer is re-run.' }

    # Attribute values: full escaping (quotes too). Element text: & < >
    # only - the same as kiosk_tools.psm1, so a rollback that rewrites
    # <arguments> produces the same bytes the installer wrote.
    $e = { param($s) [System.Security.SecurityElement]::Escape($s) }
    $t = { param($s) ConvertTo-XmlText $s }
    $arguments = "--port $port --web-root `"$webRoot`" --data-dir `"$dataDir`" --db-path `"$(Join-Path $dataDir 'dart_games.db')`" --sidecar-dir `"$($paths.SidecarDir)`""
    $xml = New-Object System.Collections.Generic.List[string]
    $xml.Add('<?xml version="1.0" encoding="UTF-8"?>')
    $xml.Add('<service>')
    $xml.Add('  <id>DartGamesServer</id>')
    $xml.Add('  <name>Dart Games Server</name>')
    $xml.Add("  <description>Dart Games backend + Flutter web app on port $port.</description>")
    if ($python) { $xml.Add("  <env name=`"DART_GAMES_PYTHON`" value=`"$(& $e $python)`" />") }
    if ($site) { $xml.Add("  <env name=`"PYTHONPATH`" value=`"$(& $e $site)`" />") }
    $xml.Add("  <executable>$(& $t $paths.BundleExe)</executable>")
    $xml.Add("  <arguments>$(& $t $arguments)</arguments>")
    $xml.Add("  <workingdirectory>$(& $t $paths.ServerDir)</workingdirectory>")
    $xml.Add('  <startmode>Automatic</startmode>')
    $xml.Add('  <onfailure action="restart" delay="5 sec"/>')
    $xml.Add('  <log mode="roll-by-size">')
    $xml.Add('    <sizeThreshold>10240</sizeThreshold>')
    $xml.Add('    <keepFiles>5</keepFiles>')
    $xml.Add('  </log>')
    $xml.Add("  <logpath>$(& $t $logDir)</logpath>")
    $xml.Add('  <serviceaccount>')
    $xml.Add("    <domain>$(& $t $domain)</domain>")
    $xml.Add("    <user>$(& $t $account)</user>")
    $xml.Add("    <password>$(& $t $password)</password>")
    $xml.Add('    <allowservicelogon>true</allowservicelogon>')
    $xml.Add('  </serviceaccount>')
    $xml.Add('</service>')
    # Create empty, lock down, THEN write the password into it.
    if (Test-Path -LiteralPath $paths.XmlPath) { Remove-Item -LiteralPath $paths.XmlPath -Force }
    [IO.File]::WriteAllText($paths.XmlPath, '', [Text.Encoding]::Default)
    $null = & icacls $paths.XmlPath /inheritance:r /grant:r '*S-1-5-32-544:F' '*S-1-5-18:F'
    if ($LASTEXITCODE -ne 0) { Write-Warn "could not restrict access to $($paths.XmlPath) - it holds your password. Restrict it by hand to Administrators and SYSTEM." }
    [IO.File]::WriteAllText($paths.XmlPath, (($xml -join "`r`n") + "`r`n"), [Text.Encoding]::Default)
    $password = $null

    $r = Invoke-WinSW $paths 'install'
    if ($r.ExitCode -ne 0) { throw "WinSW install failed (exit $($r.ExitCode))" }
    Start-KioskService $paths
    $problem = Test-ServerHealthy -Port $port -TimeoutSec 90 -ExpectBuild $info.Number
    if ($problem) { throw "the service started but is not healthy: $problem - see $logDir" }

    Write-Host ''
    Write-Host '============================================================'
    Write-Host " SUCCESS - the kiosk service is running build $($info.Number)."
    Write-Host ''
    Write-Host "  This machine:   http://localhost/"
    Write-Host "  Other devices:  http://<this-machine-ip>/"
    Write-Host ''
    Write-Host '  Update later:   update_kiosk.bat'
    Write-Host '  Roll back:      rollback_service.bat'
    Write-Host '  Remove:         uninstall_service.bat'
    Write-Host "  Log:            $log"
    Write-Host '============================================================'
} catch {
    $exit = 1
    Write-Host ''
    Write-Host '============================================================'
    Write-Host " INSTALL FAILED at step '$step'"
    Write-Host ''
    Write-Host " $($_.Exception.Message)"
    if ($step -in 'install') {
        Write-Host ''
        Write-Host ' If a previous install was backed up above, rollback_service.bat'
        Write-Host ' can restore it.'
    }
    Write-Host ''
    Write-Host " Log: $log"
    Write-Host '============================================================'
} finally {
    try { Stop-Transcript | Out-Null } catch { }
}
exit $exit
