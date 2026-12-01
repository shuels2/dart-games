# ============================================================
# Flutter SDK version check / pin - check_flutter_version.ps1
# ============================================================
# Called by check_flutter_version.bat (from install_service.bat and
# update_service.bat). Exit 0 = SDK is at least $Required; exit 1 =
# it isn't, or it couldn't be upgraded.
#
#   -Upgrade   If the SDK is older than $Required, move it to EXACTLY
#              $Required (the version this code was tested on) instead
#              of failing. Deliberately not `flutter upgrade`, which
#              always jumps to the newest stable release - one nobody
#              has tested this app against. An SDK that is already
#              newer is left alone.
#   -Flutter   The flutter command to use (default: flutter on PATH).
#
# Why a minimum exists:
#   - the app imports package:material_ui, and
#   - the server is built with `dart build cli`, needed because the
#     sqlite3 package bundles SQLite through a build hook.
#
# Keep $Required in step with the SDK the project is tested on.
# ============================================================
param(
    [switch]$Upgrade,
    [string]$Flutter = 'flutter'
)

$Required = '3.50.1'

function Get-FlutterInfo {
    # `--machine` prints JSON, but a first run after an SDK change can
    # print download progress before it - keep only the JSON object.
    $raw = & $Flutter --version --machine 2>$null | Out-String
    $start = $raw.IndexOf('{'); $end = $raw.LastIndexOf('}')
    if ($start -lt 0 -or $end -le $start) { return $null }
    try { return $raw.Substring($start, $end - $start + 1) | ConvertFrom-Json } catch { return $null }
}

function Invoke-SdkGit {
    # safe.directory: the SDK usually belongs to the kiosk user while
    # this runs elevated, and git refuses "dubious ownership" repos.
    # core.longpaths: some SDK files exceed the 260-character limit.
    & git -C $script:root -c safe.directory=* -c core.longpaths=true @args
    if ($LASTEXITCODE -ne 0) { throw "git $($args -join ' ') failed (exit $LASTEXITCODE)" }
}

$info = Get-FlutterInfo
if (-not $info -or -not $info.frameworkVersion) {
    Write-Host '  ERROR: could not read the Flutter version (is flutter on PATH?)'
    exit 1
}
$current = $info.frameworkVersion

if ([version]$current -ge [version]$Required) {
    Write-Host "  Flutter $current OK (minimum $Required)"
    exit 0
}

if (-not $Upgrade) {
    Write-Host "  ERROR: Flutter $current found; $Required or newer is required."
    Write-Host '  To move the SDK to that version:  check_flutter_version.bat -Upgrade'
    exit 1
}

# ---- Pin the SDK to $Required --------------------------------------
$script:root = $info.flutterRoot
Write-Host "  Flutter $current is older than $Required - updating the SDK at"
Write-Host "    $root"
if (-not (Test-Path (Join-Path $root '.git'))) {
    Write-Host '  ERROR: the Flutter SDK is not a git checkout, so it cannot be'
    Write-Host "  updated automatically. Install Flutter $Required by hand."
    exit 1
}

try {
    Write-Host '  Fetching Flutter releases...'
    Invoke-SdkGit fetch --tags origin stable
    Invoke-SdkGit rev-parse --quiet --verify "refs/tags/$Required^{commit}" | Out-Null

    # Put the local `stable` branch on the release tag (not a detached
    # HEAD), so a later `flutter upgrade` still works. -f discards local
    # edits inside the SDK, the same as `flutter upgrade --force`; the
    # SDK's own tools sometimes leave such edits behind.
    Write-Host "  Switching the SDK to $Required..."
    Invoke-SdkGit checkout -f -B stable "refs/tags/$Required"
    Invoke-SdkGit branch --set-upstream-to=origin/stable stable | Out-Null

    # The first flutter command after a switch rebuilds the tool and
    # downloads the matching Dart SDK and engine.
    Write-Host '  Downloading the matching Dart SDK and engine (can take a few minutes)...'
    & $Flutter --version | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "flutter --version failed (exit $LASTEXITCODE)" }
} catch {
    Write-Host "  ERROR: could not update Flutter: $_"
    Write-Host '  Check the network connection and run the script again, or'
    Write-Host "  install Flutter $Required by hand."
    exit 1
}

$after = (Get-FlutterInfo).frameworkVersion
if ($after -ne $Required) {
    Write-Host "  ERROR: expected Flutter $Required after the update, found '$after'."
    exit 1
}
Write-Host "  Flutter updated: $current -> $after"
exit 0
