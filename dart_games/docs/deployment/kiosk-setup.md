# Kiosk Setup (Windows Service)

The kiosk runs the Dart Games backend as an always-on Windows service. The
backend also serves the built Flutter web app (`--web-root`), so the kiosk
is ready at every boot, before anyone logs in. Tablets use the same web app
in a browser.

- **First install:** [One-time setup](#one-time-setup)
- **Upgrade the kiosk from build 918:** [The first upgrade](#the-first-upgrade-from-build-918)
- **Every update after that:** [Updating](#updating)
- **Something wrong after an update:** [Rolling back](#rolling-back)

---

## The first upgrade (from build 918)

The kiosk was on **build 918** when the current update system was written.
That kiosk still has the old `update_service.bat`, so the first upgrade
starts from it - and from the pull onwards the new update takes over by
itself (see [How the old updater hands over](#how-the-old-updater-hands-over)).

1. Open the app → **Options → System Settings** and check the bottom of the
   left sidebar says **Build 918**. If it says anything else, run `git pull`
   in the repo folder by hand first, then continue.
2. Right-click **`update_service.bat`** → **Run as administrator**.
3. Press **Enter** at the branch menu (`master`).
4. Wait - the build takes several minutes, and **the kiosk keeps running
   while it builds**. Read the last screen.
5. Afterwards: run one **Re-detect** (Options → Players → the face icon
   next to a player with a photo → **Re-detect with mediapipe**), and open
   the app once on a tablet.

Nothing else is needed: no manual `git pull`, no manual Flutter upgrade, no
Ctrl+F5. No data migration is needed either - the database format is
unchanged and the server's own migrations run on start as usual.

## Updating

From the second update on, double-click **`update_kiosk.bat`**. It asks
for administrator rights itself.

```
update_kiosk.bat           update
update_kiosk.bat --check   only run the checks; changes nothing
```

What happens, in order:

| # | Step | If it fails |
| --- | --- | --- |
| - | Save local changes in the code folder (`git stash`, nothing deleted); leave a branch that no longer exists on origin | stops; nothing changed |
| - | Branch menu (Enter = current branch), `git pull` | stops; nothing changed |
| 1 | **Preflight**: admin rights, folder path, `git`/`dart`/`flutter`/`robocopy`, free disk space, network (github.com, pub.dev, storage.googleapis.com), service installed, running build answers, face landmarks | stops; nothing changed |
| 2 | **Flutter SDK** moved to the tested version if older | stops; nothing changed |
| 3 | **Build** the server and web app into staging folders, with exactly the package versions in the lock files - *the kiosk keeps running* | stops; nothing changed |
| 4 | **Trial run**: start the new build on a spare port against a *copy* of the data and check it | stops; nothing changed |
| 5 | Record players, games played and face-landmarks state from the running kiosk | - |
| 6 | Stop the service, **back up** program, web app, face-landmarks sidecar and data | old build restarted; nothing changed |
| 7 | **Swap** the new build into place, update the service config | **automatic rollback** |
| 8 | Start, then **check**: the new build number is served, no fewer players or games, face landmarks still work if they did before | **automatic rollback** |

The kiosk is only down between steps 6 and 8 - seconds plus the time to
copy the data.

**Automatic rollback** stops the service, restores program, web app,
sidecar **and data** from the step-6 backup, puts the service config back
byte for byte, restarts the old build and checks it answers. Restoring the
data loses nothing: the backup was taken with the service stopped and only
the failed build ran since. The code folder stays on the new commit - fix
the problem and run the update again.

The last screen says what happened. The same summary is in
**`last_update.txt`** (also after a failure), and the full run is logged in
**`logs\update\<timestamp>-update.log`**.

### Confirming the update landed

Options → System Settings, bottom of the left sidebar: **Build N** must
match the number on the last screen. That number is
`git rev-list --count HEAD`, baked in with `--dart-define=BUILD_NUMBER`.
The server now sends cache headers that make browsers fetch the new app
(see [Browser caching](#browser-caching)), so a refresh is enough.

## Rolling back

For a problem noticed later, run **`rollback_service.bat`** (it asks for
administrator rights). It lists the backups, newest first, restores the
one you pick and restarts the service. It asks whether to restore the
**data** too:

- **Yes** undoes every game, player and photo change made since that backup.
- **No** keeps today's data and only puts the old program back. This is
  refused when today's data is newer than that backup's program
  understands (the database schema moved on); restore the data too, or pick
  a newer backup.

The code folder (git) is not changed.

## Backups

Each update keeps a full copy in `backups\<yyyyMMdd-HHmmss>\`:

| Folder | What |
| --- | --- |
| `exe\` | the server program the service was running |
| `web\` | the web app it served |
| `sidecar\` | the face-landmarks Python sidecar and model (`server\python`) |
| `data\` | database, photos and music |
| `manifest.json` | build, commit, the service's exact `<executable>` and `<arguments>`, database schema version |

`dart-games-service.xml` is **not** copied - it holds the service
password. The database copy is checked with SQLite's integrity check; a
damaged database stops the update before anything changes. A backup that
fails deletes its own folder. The newest **3** backups are kept.

- **One disk.** There is no second drive, so backups protect against a bad
  update, not a dead disk. For an off-machine copy, copy the newest
  `backups\<timestamp>\` folder to a USB stick by hand.
- **Disk space.** Preflight refuses to start unless there is room for a
  backup, the staging builds and 3 GB of build headroom.
- **Never run `git clean -x`** (or `-X`) in the repo folder on the kiosk:
  `backups\` and `server\data\` are git-ignored folders inside it and would
  be deleted. No script runs it (a meta test checks).

---

## One-time setup

1. **Install the Flutter SDK** (provides `dart` and `flutter` on PATH) as a
   git checkout - the standard install. Any version: the scripts move it
   to the tested version (see [Flutter SDK version](#flutter-sdk-version)).
2. **Install Python 3.9+ and MediaPipe** for the account you will run
   `install_service.bat` from:
   - Download from https://www.python.org/downloads/ and tick "Add
     python.exe to PATH". Disable the Windows Store `python`/`python3`
     aliases (**Settings → Apps → Advanced app settings → App execution
     aliases**) - Store shims are rejected.
   - Run **`check_python_deps.bat`** - it finds a real Python, runs
     `pip install --user mediapipe opencv-python pillow numpy` if needed,
     and checks the face-landmarker model file.
3. **Download WinSW**: `WinSW-x64.exe` from
   https://github.com/winsw/winsw/releases, renamed to
   `dart-games-service.exe`, in the `dart_games\` folder.
4. **Run `install_service.bat`** (it asks for administrator rights). It
   runs the same preflight, Flutter check, staged build and trial run as an
   update, then asks for the **Windows account** to run the service as
   (`.\USERNAME` for a local account, `AzureAD\USERNAME` for a Microsoft
   account; Enter = the current user) and its **password**, writes
   `dart-games-service.xml` (readable by Administrators and SYSTEM only),
   installs and starts the service, and checks it answers. Logged to
   `logs\install\`.

   Re-running it is safe: an existing service is backed up first, then
   replaced. It always rebuilds, so a re-run after a `git pull` never keeps
   a stale web app next to a new server.

When it finishes, browse `http://localhost/` on the kiosk, or
`http://<this-machine-ip>/` from any device on the network.

## What gets installed

- A Windows service **DartGamesServer**, run by
  [WinSW](https://github.com/winsw/winsw); starts at boot, restarts on
  failure, logs rotated at 10 MB.
- **Port 80**, so URLs are just `http://<machine>/`.
- The program `server\build\cli\bundle\bin\server.exe`, started in
  `server\` with
  `--port 80 --web-root "...\build\web" --data-dir "...\server\data" --db-path "...\server\data\dart_games.db" --sidecar-dir "...\server\python"`.
- Runs as the **Windows account chosen at install time**, with
  `DART_GAMES_PYTHON` / `PYTHONPATH` pinned (see below).

The server's **test routes are off**: `/api/v1/test/reset` (which wipes all
data) is only mounted with `--enable-test-routes`, which only the UI test
runners pass.

---

## Reference

### How the old updater hands over

`cmd.exe` reads a batch file a line at a time, by byte offset. When the old
`update_service.bat` runs `git pull`, the pull replaces the file, and
`cmd.exe` carries on reading the **new** file at the same offset. So the
new `update_service.bat` keeps the first 145 lines of build 918's copy
**byte for byte** (everything up to and including the pull), followed by
one line that runs `update_service_impl.ps1`. That works only if git
writes the file with the same line endings before and after the pull,
which depends on the kiosk's `core.autocrlf` - unknown, and different
settings give LF or CRLF. Hence:

- `.gitattributes` gives `update_service.bat` **no** line-ending attributes
  (`update_service.bat !text !eol`), exactly as at build 918, so git writes
  it the same way before and after the pull on any setting. Do not remove
  that line while any kiosk could still run an older updater.
- Everything else the update does is PowerShell (`update_service_impl.ps1`,
  `kiosk_tools.psm1`), which reads LF and CRLF files alike. The batch files
  are straight-line wrappers - no `goto`, no `call :label` (label lookup is
  what LF-only batch files break).
- `test/meta/kiosk_scripts_lint_test.dart` checks the frozen part's hash,
  the attributes, and that nothing after the frozen part uses labels.
- `tools\kiosk_harness` proves the hand-over with real git clones under
  `core.autocrlf` = `true`, `false` and `input`, plus a negative control
  without the `.gitattributes` exception.

`update_kiosk.bat` hands over to `update_service.bat` without `call`, so it
is never read again after the pull may have replaced it.

### Flutter SDK version

`check_flutter_version.ps1` holds `$Required`, the Flutter version the code
is tested on (a meta test keeps it equal to the `flutter:` floor in
`pubspec.yaml`). The update and the installer run it with `-Upgrade`:

- SDK at or above `$Required`: nothing happens.
- SDK older: the SDK's git checkout is moved to **exactly** the `$Required`
  release tag, on its `stable` branch (so a manual `flutter upgrade` still
  works later), and the matching Dart SDK and engine are downloaded (needs
  the network, takes minutes). Local edits inside the SDK are discarded, as
  `flutter upgrade --force` would.
- It never moves past `$Required` - plain `flutter upgrade` would jump to
  the newest stable release, which nobody has tested.

`run_app.bat` and `start_server.bat` only check (no `-Upgrade`); they use
the same SDK on PATH, so they pick up the update with no extra step.

### Why `dart build cli`

The server's `sqlite3` package (3.x) bundles SQLite through a Dart build
hook; `dart compile exe` refuses packages with build hooks. The scripts
use `dart build cli`, which produces `bundle\bin\server.exe` with
`sqlite3.dll` in `bundle\lib\`. The exe finds the DLL relative to itself -
keep the bundle together. `dart build cli` deletes its output folder first,
which is why it builds into `server\build\cli_next` and the result is
copied into place with the service stopped.

`server\pubspec.lock` and `pubspec.lock` are committed and the kiosk builds
with `pub get --enforce-lockfile`, so it gets exactly the tested package
versions.

Kiosks installed before this change ran `server\bin\server.exe`. That file
stays on disk; a backup taken from such a kiosk records it, and rolling
back to that backup puts the service back on it with its original
arguments.

### Browser caching

The server sends `Cache-Control` for the web app: `index.html` and
`flutter_service_worker.js` are never stored; `.js`, `.mjs`, `.wasm`,
`.json`, `.txt` are revalidated on every load (a cheap 304 when unchanged);
images, fonts and audio are cached 5 minutes - the same policy as
`web/.htaccess` for the Apache deploy.

### Python sidecar env vars (pinned at install time)

The Treasure Divide face-landmarks feature runs a Python sidecar for
MediaPipe. Windows services don't load the interactive user profile, so
`install_service.bat` resolves Python at install time and writes it into
`dart-games-service.xml`:

- **`DART_GAMES_PYTHON`** - absolute path of the interpreter `py` /
  `python` / `python3` resolves to (Store shims rejected).
- **`PYTHONPATH`** - that interpreter's user site-packages, only if `cv2/`
  or `mediapipe/` is there.

The shell you run `install_service.bat` from must have a working Python +
MediaPipe. If you change Python versions or move MediaPipe, re-run
`install_service.bat` - the updater keeps whatever the installer wrote.

The sidecar folder is passed explicitly with `--sidecar-dir`
(`server\python`); updates add it to older service configs.

### MediaPipe FaceLandmarker task model

The sidecar uses the **MediaPipe Tasks FaceLandmarker** (468 landmark
points) and falls back to an OpenCV Haar cascade - visibly less accurate
for avatar overlays - only when the model file is missing.

- **File:** `server/python/face_landmarker.task` (~3.8 MB, Apache 2.0),
  committed to the repo.
- **Source:** `https://storage.googleapis.com/mediapipe-models/face_landmarker/face_landmarker/float16/1/face_landmarker.task`
- `check_python_deps.bat` verifies it and re-downloads it if missing.

### Managing the service

```bat
dart-games-service.exe status
dart-games-service.exe restart
dart-games-service.exe stop
dart-games-service.exe start
```
…or `services.msc`.

### Logs

| Where | What |
| --- | --- |
| `logs\service\` | the running server (rotated, 10 MB × 5) |
| `logs\update\` | every update run (`-update`), check (`-check`), prepare (`-prepare`) |
| `logs\install\` | every install run |
| `last_update.txt` | summary of the last update, success or failure |

### When an update stops

The last screen and `last_update.txt` name the step and the reason.

| Message | Fix |
| --- | --- |
| `not running as administrator` | Use `update_kiosk.bat` (asks for rights itself), or right-click → Run as administrator |
| `the folder path contains ! % ^ or &` | Move the repo to a folder without those characters (spaces are fine) |
| `not enough disk space` | Free the amount shown; old `backups\` folders can go to a USB stick |
| `network: cannot reach ...` | Fix the internet connection - packages, SQLite and Flutter are downloaded |
| `git pull failed` (old updater) | Local changes in the code folder: `git stash`, then run again - `update_kiosk.bat` does this itself |
| `the service account could not log on` (error 1069) | The Windows password changed: re-run `install_service.bat` |
| `the database copy failed its integrity check` | The live database may be damaged - do not update; restore the newest backup's `data\` with `rollback_service.bat` |
| `REFUSING TO START ... schema version` in `logs\service\` | An old program is running on newer data: `rollback_service.bat`, answer **Yes** to restoring data, or update |

### Troubleshooting face landmarks

If Re-detect fails, use **Options → System Settings → Admin Options →
Diagnose face landmarks**. It reports the resolved Python, the sidecar
path, whether `import mediapipe` works, the model file, and the service's
working directory.

| Symptom | Cause | Fix |
| --- | --- | --- |
| Python interpreter - not found | `DART_GAMES_PYTHON` not pinned and no Python on the service's PATH | Install Python 3.9+, re-run `install_service.bat` |
| Python OK, MediaPipe not importable | `pip install --user` put it under another account | Re-run `check_python_deps.bat` from the account you install from, then `install_service.bat` |
| Python + MediaPipe OK, Re-detect still fails | No face MediaPipe can find in the photo | Retake with a clearer, front-facing photo |
| Overlays sit wrong on themed avatars | `face_landmarker.task` missing - Haar fallback | Re-run `check_python_deps.bat`, then Re-detect each affected player |

### Removing the service

Run **`uninstall_service.bat`** (it asks for administrator rights). The
service is removed and `dart-games-service.xml` (it contains the password)
is deleted. The program, web app, data, backups and logs stay on disk.

### Security notes

- `dart-games-service.xml` stores the service password in plain text,
  readable by Administrators and SYSTEM only. It is git-ignored and never
  copied into backups.
- `dart-games-service.exe` (WinSW) is git-ignored; each kiosk downloads its
  own.
- The data-wiping test route is not mounted on the kiosk (see
  [What gets installed](#what-gets-installed)).
- Port 80 must be free (no IIS/Apache on the same machine).

### For developers: proving an update before it reaches the kiosk

There is no CI. Before a kiosk update, commit, then run
**`tools\verify_release.bat`**: analyzer, `flutter test`, server tests, a
bundled-server smoke test, a release web build, and the kiosk harness
(`tools\kiosk_harness\Invoke-KioskHarness.ps1`, which runs every scenario
above against fake kiosks cloned at build 918 in paths with spaces). Then
run the UI suite in batches of three games. See
[Build Process](build-process.md).
