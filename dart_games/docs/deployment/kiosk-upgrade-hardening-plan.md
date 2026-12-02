# Kiosk Upgrade Hardening Plan

**Status:** implemented on `chore/upgrade-flutter-and-deps` - see section 9 for what changed from the plan and the follow-ups.
**Branch reviewed:** `chore/upgrade-flutter-and-deps` (7 commits, `fae5117` … `770b89b`, not pushed).
**Goal:** the kiosk operator double-clicks one script and the upgrade either
works or leaves the kiosk exactly as it was. No hand steps, no silent data
risk, short downtime.

This plan is written for the engineer (or model) who will build it. Each
finding says what is wrong, the evidence, what to build, and how to prove
it works. Build in the order of the "Build order" section at the end.

## 0. Decisions already made by the user (2026-12-01)

| Question | Answer | Consequence |
| --- | --- | --- |
| Kiosk build today | **Build 918** | That is `master` at `e4fde55` (`git rev-list --count master` = 918). The kiosk's `update_service.bat` is byte-for-byte `master`'s, so the old-script → new-stub bridge (P1-1) can be built against a known file. |
| Kiosk repo path | **Contains spaces** | Spaces are a hard requirement, not an edge case. The harness runs in a folder with spaces by default (P1-11). |
| GitHub Actions | **Not wanted** | No CI. Everything CI would have run becomes a local script, `tools\verify_release.bat` (P1-4). The dead workflow file is deleted. |
| Timing | **Build everything first, upgrade the kiosk once, later** | No upgrade has been run on the kiosk. It will jump straight from build 918 to the finished work, in a single run started from the OLD updater. There is no intermediate release to lean on: the first run must work. |
| Kiosk upgraded yet? | **No** | Nothing on the kiosk has changed. Its Flutter is whatever it was; its service still points at `server\bin\server.exe`. |
| Kiosk `core.autocrlf` | **Unknown — the user cannot check** | The upgrade must work under `true`, `false` and `input`. Design rule (P0-3, P1-1): no step may depend on the kiosk's line-ending setting, and the harness proves all three with real git clones. |
| `google_sign_in`, `flutter_secure_storage` | **Remove them (unused)** | Decided, not a question: P1-12. |
| Second drive for backups | **None** | Backups stay on the kiosk's one disk, inside the repo folder. Disk-space preflight and guarding that folder matter more (P2-1). No `BACKUP_ROOT` option is built. |
| How tablets run the app | **In a browser** | There are no native Android/iOS builds to verify. Drop the APK/iOS checks; test the release web build in tablet-sized browsers instead (P2-3). |

---

## 1. What the branch already does (do not redo)

| Commit | What it did |
| --- | --- |
| `fae5117` | Flutter 3.50.1 / Dart 3.14.0, all packages to latest, `file_picker` 13 API migration |
| `ffb2906` | All 254 imports moved to `package:material_ui/material_ui.dart` |
| `b1d8b19` | Service scripts build the server with `dart build cli` (sqlite3 3.x has a build hook; `dart compile exe` refuses it). `update_service.bat` rewrites `<executable>` in the WinSW XML |
| `2b82d1f` | `check_flutter_version.ps1 -Upgrade` moves an old SDK to exactly 3.50.1 |
| `6cb7906` | `run_app.bat` / `start_server.bat` check the Flutter version (check only) |
| `c45fff8` | `service_backup.ps1`: backup before update, health check, automatic rollback, `rollback_service.bat`, prune to 3 |
| `770b89b` | Doc fix: where Re-detect lives |

Verified on this branch: `flutter test` exit 0, `cd server && dart test` exit 0,
analyzer 0 errors, full UI suite 871/871 (run in four batches of three games),
release web build loads in headless Chrome, real MediaPipe re-detect through
the bundled exe, backup/rollback on a fake kiosk folder.

**Never verified anywhere:** `update_service.bat` / `install_service.bat` run
end to end as Administrator with the real WinSW; the service account; the
Flutter SDK update against the kiosk's own SDK; Android/iOS builds; any
kiosk path that contains spaces.

---

## 2. Findings

Severity: **P0** = can lose kiosk data or strand the kiosk. **P1** = makes
the upgrade unreliable or needs hand steps. **P2** = hardening / hygiene.

### P0-1. An unauthenticated endpoint wipes the kiosk's data

- **Evidence:** `server/bin/server.dart:62` mounts `TestRoutes` on every
  start. `POST /api/v1/test/reset` (`server/lib/routes/test_routes.dart:28`)
  deletes all players, game history, saved games, victory music and photo
  files. Without an `X-DB-Session` header it runs against the **default**
  database (`server/lib/database/database_registry.dart:32-35`), i.e. the
  kiosk's real data. The kiosk listens on port 80 on the LAN. A plain
  cross-site `POST` needs no CORS preflight, so any web page opened on any
  device on that network can trigger it.
- **Not caused by this branch**, but it is the single biggest "corrupt the
  kiosk" risk and the backup system is the only thing standing behind it.
- **Build:**
  1. Add a server flag `--enable-test-routes` (default off). Mount
     `/api/v1/test` only when it is set.
  2. Pass the flag where UI tests start the server: `run_ui_tests.bat:327`,
     `:453`, `run_ui_tests_parallel.bat:513`,
     `run_ui_tests_parallel_worker.bat:219`. Check `run_app.bat` and
     `start_server.bat`: they must NOT pass it.
  3. Even with the flag on, refuse `/reset` when there is no `X-DB-Session`
     header unless a second flag `--allow-default-db-reset` is given (check
     how `UITestHelpers.resetServerState()` calls it first — if the suites
     rely on resetting the default DB of a throwaway data dir, the runner
     passes both flags).
- **Prove:** server test: route returns 404 without the flag; 200 with it.
  UI suite for one small target (`home_screen pause_modal`) still passes.
  `install_service.bat` XML arguments contain neither flag.

### P0-2. The kiosk is down for the whole build, and the build needs the network

- **Evidence:** `update_service.bat:171` stops the service, and only then
  runs `dart pub get` (`:190`), `dart build cli` (`:196`, downloads a
  prebuilt SQLite from GitHub through the sqlite3 hook — see
  `sqlite3-3.9.2/hook/build.dart`, `PrecompiledBinary` branch) and
  `build.bat build web` (`:237`). That is several minutes of downtime, and
  every network or compile failure happens while the kiosk is dark. Rollback
  recovers, but the outage and the risk are avoidable.
- **Build — "build first, swap second":**
  1. With the service still running: `dart pub get`, then
     `dart build cli -t bin\server.dart -o build\cli_next`, then
     `build.bat build web -o build\web_next` (extra args are passed through
     to `flutter build web`; verified `-o` works). Stamp
     `build_number.txt` and `commit.txt` into `build\web_next`.
  2. Sanity-check the staged build before touching the service: start
     `build\cli_next\bundle\bin\server.exe` on a spare port (e.g. 18080)
     against a **copy** of the data folder in `%TEMP%`, with
     `--web-root build\web_next`, working directory `server\`; run the same
     health check; stop it; delete the copy. A build that cannot start
     never reaches the kiosk.
  3. Only now: stop service → backup → swap → start → health.
     Swap = robocopy `/MIR` `cli_next` → `build\cli` and `web_next` →
     `build\web` (or directory renames; renames are faster but must handle
     "target exists").
  4. Any failure in steps 1–2 exits with the old build still running and
     untouched: no rollback needed.
- **Notes:** the service runs a compiled exe, so `dart pub get` and builds
  in other folders do not disturb it. `flutter build web` without `-o`
  wipes `build\web` (the live web root) — never run it un-staged again.
- **Prove:** on the fake-kiosk harness (section 4): simulate a failing
  build → service PID unchanged, XML unchanged, no backup folder created.
  Measure downtime in the success path (stop → health OK); target under
  30 seconds plus data-copy time.

### P0-3. Batch files can arrive with the wrong line endings

- **Evidence:** there is no `.gitattributes`. `git ls-files --eol` shows
  every `.bat`/`.ps1` as `i/lf w/crlf attr/` — CRLF in the working tree
  only because this dev machine has `core.autocrlf=true`. On a kiosk with
  `autocrlf=false` or `input`, the scripts check out with LF only. `cmd`
  mis-parses LF-only batch files (labels such as `:rollback` and `:hold`
  are found by byte offset and can be missed) — the rollback path is the
  one most likely to break.
- **The kiosk's setting is unknown and cannot be checked**, so the design
  must not care. Two rules:
  1. **New logic goes in PowerShell, not batch.** PowerShell parses LF and
     CRLF files identically, so a `.ps1` cannot be broken by line endings.
     Batch files shrink to thin wrappers: a few straight-line commands, no
     `goto`, no `call :label` (label lookup is what LF breaks). This is
     why the updater's new body is `update_service_impl.ps1` (P1-1), and
     why `rollback_service.bat`, `update_kiosk.bat` and the checks stay
     one-call wrappers.
  2. **Pin line endings anyway**, as a second layer: add
     `dart_games/.gitattributes` with `*.bat text eol=crlf`,
     `*.cmd text eol=crlf`, `*.ps1 text eol=crlf`, `*.sh text eol=lf`,
     and then — after those lines — `update_service.bat !text !eol`.
     That last line resets `update_service.bat` to "unspecified", i.e.
     exactly how git treats it on the kiosk today. It is required by the
     bridge in P1-1 (see there) and must never be removed while any kiosk
     can still be running an older updater.
  Then `git add --renormalize .` and confirm the diff is only what you
  expect. `build.sh` is currently `w/crlf` on Windows; the `eol=lf` rule
  fixes that.
- **Existing batch files that keep labels** (`install_service.bat`,
  `run_app.bat`, the UI runners) get CRLF from rule 2 once the new
  `.gitattributes` is checked out. Do not rely on that for anything that
  runs *during* the first kiosk upgrade: only `update_service.bat` (frozen,
  already working on the kiosk as it is) and `.ps1` files run then.
- **Prove:**
  - Meta test (`test/meta/`): every tracked `.bat`/`.cmd`/`.ps1` shows
    `attr/text eol=crlf` in `git ls-files --eol`, **except**
    `update_service.bat`, which must show an empty `attr/` and `i/lf`
    (LF in the index, no stray CRs — git only converts cleanly then).
  - Meta test: no `.bat` other than the grandfathered list contains
    `goto ` or `call :`; `update_service.bat` contains none after the
    FROZEN marker.
  - Harness: three real clones of the repo at `e4fde55` with
    `core.autocrlf` = `true`, `false`, `input`; pull the new code in each;
    the full update runs in all three (this is the P1-1 bridge test).
- **Trap met while building this branch:** `perl -pi` and some `sed -i`
  invocations in Git Bash silently strip CRs, and the Edit tool can add
  LF-only lines to a CRLF file. After any script edit run
  `file <script>` and expect "with CRLF line terminators" only.

### P1-1. The updater modifies itself while it runs (first-step failure on the kiosk)

- **Evidence:** `cmd.exe` re-reads a batch file by byte offset. The
  updater's own `git pull` (`update_service.bat:154`) replaces the file
  under it. `docs/deployment/kiosk-setup.md` works around this with "pull
  by hand first", which is a hand step the operator will forget — and this
  release changes `update_service.bat` heavily.
- **Build — two-file updater:**
  1. `update_service.bat` becomes a small, frozen **stub**: fetch, choose
     branch, checkout, pull (all of that is the frozen prefix, unchanged),
     then one line that runs the new body:
     `powershell -NoProfile -ExecutionPolicy Bypass -File "%REPO_DIR%\update_service_impl.ps1" -RepoDir "%REPO_DIR%" -Branch "!_TARGET_BRANCH!"`,
     then `pause <CON` and `exit /b`. No `goto` and no `call :label` after
     the frozen part.
  2. Everything else moves to `update_service_impl.ps1` — **PowerShell,
     not batch**, so it is immune to line endings and is never the file
     `cmd` is reading during the pull. It absorbs `service_backup.ps1`'s
     callers: preflight, Flutter check, staged build, backup, swap,
     health, rollback, summary. The old `:hold` label stays at the end of
     `update_service.bat` because the frozen prefix calls it on its own
     error paths.
  3. **Bridge from the kiosk's current script (required — this is how the
     one real upgrade will start):** the kiosk is at build 918 =
     `e4fde55`, whose `update_service.bat` equals `master`'s. Make the new
     stub byte-identical to that file from byte 0 through the `popd` after
     `git pull --ff-only` (`e4fde55` lines 1–144). The branch has already
     changed the header comment (lines 8–15) and added `set` lines (20–22)
     above the pull — move all of that below the frozen part. When the old
     script's `git pull` returns, `cmd` reads the next line at the saved
     byte offset; with an identical prefix that offset is the same place
     in the new file, and the next lines are the new ones: `popd`, then
     the `powershell … update_service_impl.ps1` line from step 1.
     Variables the old prefix set (`REPO_DIR`,
     `SERVER_DIR`, `WINSW_EXE`, `_TARGET_BRANCH`, `CURRENT_BRANCH`) are
     still set; the impl must define everything else itself.
     Reference: `git show e4fde55:dart_games/update_service.bat`.
  4. The frozen prefix has no self-elevation and no dirty-tree handling
     (it cannot be changed). Put those in a new first-line-safe way: the
     impl checks elevation itself, and P1-2's dirty-tree handling goes
     into the impl as a *post-pull* report plus a **pre-pull helper for
     future runs**: after this upgrade, the operator's entry point becomes
     a new `update_kiosk.bat` (elevate → preflight → stash if dirty →
     `call update_service.bat`). `update_service.bat` stays as the frozen
     bridge and keeps working when run directly.
  5. Meta test: SHA-256 of the frozen prefix (normalised to LF before
     hashing) equals the hash of the same lines in `e4fde55`; failing
     message: "never edit update_service.bat above the FROZEN marker".
- **Why the bridge holds whatever `core.autocrlf` is on the kiosk** (the
  user cannot check it, so this must be true by construction):
  - Byte offsets match only if the frozen prefix has the same bytes on
    disk before and after the pull. On disk bytes = blob bytes run through
    git's checkout conversion, which depends on (a) the kiosk's
    `core.autocrlf`/`core.eol` and (b) the file's attributes.
  - (a) is the same before and after — it is the same machine.
  - (b) is kept the same by the `update_service.bat !text !eol` line in
    `.gitattributes` (P0-3): the file had no attributes at `e4fde55` and
    has none afterwards. **Without that line, an `autocrlf=false`/`input`
    kiosk would have LF before and CRLF after, every offset would shift
    by one byte per line, and `cmd` would resume in the wrong place.**
  - The blob prefix is identical (frozen), and the new blob is LF-only in
    the index like the old one, so git's whole-file "is this text, does
    it already have CRs" decision comes out the same.
  - Result: `true` → CRLF before and after; `false`/`input` → LF before
    and after. Identical bytes through the prefix in every case.
  - The lines after the prefix run under whichever ending the kiosk has,
    which is why they are straight-line commands with no labels, and why
    everything real happens in the `.ps1`.
- **Second layer — the stub does not trust the checkout either:** before
  running it, the `powershell` line may be given the impl from a temp
  copy (`%TEMP%\dart_games_update\`), so later git operations in the run
  cannot change the file being executed. Optional; decide in the harness.
- **What can still defeat the bridge, and what happens then:**
  - The kiosk's script is not `e4fde55`'s (someone edited it): the tree is
    dirty, so the old script's own `git pull` fails **before the service
    is stopped**. Safe.
  - The kiosk is on a different commit than build 918 suggests: only
    `e4fde55` has commit count 918 among all refs, so this needs a wrong
    reading of the build number. The day-of instructions (section 8) say
    to confirm "Build 918" on screen first; if it differs, use the
    fallback.
- **Fallback, documented but not required:** `git pull` by hand, then run
  the updater. Keep it in the doc under "If the update will not start".
- **Prove:** harness test, in a path with spaces, with **real git** (no
  fake `git`): a bare "origin" repo holding the new `master`, and three
  fake-kiosk clones checked out at `e4fde55` with `core.autocrlf` set to
  `true`, `false` and `input`. In each: run the old `update_service.bat`,
  let its own `git pull` bring in the new files, and confirm (1) the
  `.ps1` body starts, (2) `fc /b` of the prefix bytes before and after
  the pull reports no difference, (3) the update completes. Also run the
  negative control once — remove the `!text !eol` line, `autocrlf=false`
  — and record that it mis-resumes, so the reason for the line is on
  record in the test.

### P1-2. A dirty or orphaned checkout stops the pull

- **Evidence:** `git pull --ff-only` (`:154`) fails if tracked files are
  modified. `pubspec.lock` is tracked and this release changes it; an older
  Flutter on the kiosk may already have rewritten it. Feature branches are
  deleted after merge, so a kiosk parked on one has no upstream.
- **Build (in `update_kiosk.bat`, before it calls the frozen
  `update_service.bat` — the frozen prefix itself cannot change):** run
  `git status --porcelain --untracked-files=no`. If anything is listed:
  print it, then `git stash push -m "update_kiosk <timestamp>"` (keep,
  never drop) and say so. If the current branch no longer exists on
  origin, say so and `git checkout master` before continuing.
- **For the one real upgrade (started from the old script, which has none
  of this):** the kiosk is on `master` at `e4fde55`, so the branch exists.
  A dirty `pubspec.lock` is still possible. The old script then fails at
  `git pull` with the service **not yet stopped** — safe, but confusing.
  The upgrade instructions (section 8) therefore start with one check
  the operator can read off the screen; do not rely on it being clean.
- **Prove:** harness: modified `pubspec.lock` + `update_kiosk.bat` →
  update proceeds, stash entry exists. Current branch missing on origin →
  switches to master. Old script + dirty tree → fails before the service
  is stopped (documents today's behaviour).

### P1-3. Server builds are not reproducible

- **Evidence:** `server/.gitignore:4` ignores `server/pubspec.lock`. Every
  kiosk update runs `dart pub get` and resolves whatever is newest that
  day — versions nobody tested (the sqlite3 2→3 break is exactly this kind
  of change arriving). The app's `pubspec.lock` is tracked, but nothing
  enforces it during the build.
- **Build:** stop ignoring and commit `server/pubspec.lock`. Use
  `dart pub get --enforce-lockfile` for the server and
  `flutter pub get --enforce-lockfile` before the web build, in
  `install_service.bat` and the updater impl. Dev scripts (`run_app.bat`,
  `start_server.bat`) keep plain `pub get`.
- **Prove:** edit a version in the lock by hand → updater fails in the
  build-first phase with the service untouched.

### P1-4. The Flutter version lives in three places; nothing checks a release end to end

- **Evidence:** `check_flutter_version.ps1` has `$Required = '3.50.1'`.
  `pubspec.yaml:22` still says `sdk: ^3.6.0` with no `flutter:` constraint;
  `server/pubspec.yaml:7` says `sdk: ^3.0.0`.
  `dart_games/.github/workflows/flutter_test.yml` uses
  `flutter-version: '3.x'` — and it sits in a subfolder, not the repo
  root (`dart-games/.github` does not exist), so GitHub has never run it
  (`gh run list` is empty). It also uses retired `@v3` actions.
- **Build:**
  1. `pubspec.yaml` `environment:` → `sdk: ^3.14.0` and
     `flutter: ">=3.50.1"`; `server/pubspec.yaml` → `sdk: ^3.14.0`. An old
     SDK then fails `pub get` with a clear message on every platform,
     including macOS/Linux users of `build.sh`.
  2. Meta test: `$Required` in `check_flutter_version.ps1` equals the
     lower bound of the `flutter:` constraint.
  3. **No GitHub Actions (user decision).** Delete
     `dart_games/.github/workflows/flutter_test.yml`: it has never run and
     suggests a safety net that does not exist.
  4. Instead add `tools\verify_release.bat`, run on the dev machine before
     any kiosk upgrade. It runs, stopping at the first failure:
     `flutter analyze lib/ test/` → `flutter test` → `cd server && dart
     test` → `dart build cli` into a temp folder, start the exe, call the
     health route → `build.bat build web -o <temp>` → the script harness
     from section 4. It prints one PASS/FAIL line per stage and a final
     verdict. This is the check that would have caught the `dart compile
     exe` break. It does not run the UI suite (hours) — it prints the
     batch commands for that as a reminder.
  5. Add it to CLAUDE.md "Before Any Build" and
     `docs/deployment/build-process.md`.

### P1-5. Health check is too shallow to catch a wrong or data-losing update

- **Evidence:** `Invoke-Health` (`service_backup.ps1:211-231`) passes when
  `/api/v1/settings` is 200 and `/` contains "flutter". It does not check
  that the served build is the new one, that the data survived, or that the
  face-landmarks sidecar is reachable.
- **Build:**
  1. Server: `GET /api/v1/health` → `{ build, commit, schemaVersion,
     playerCount, gameHistoryCount, sidecar: {pythonFound, sidecarFound,
     mediapipeOk, taskModelFound} }`. Build/commit come from
     `build_number.txt`/`commit.txt` in the web root (or new
     `--build-number`/`--commit` flags). Reuse
     `FaceLandmarksService.diagnostics()` for the sidecar block.
  2. Updater: read counts **before** stopping the old service (old servers
     have no `/health`: fall back to `GET /api/v1/players` length). After
     start require: build == expected, `playerCount >= before`,
     `gameHistoryCount >= before`, and — if the sidecar was OK before —
     still OK. Any miss → automatic rollback.
  3. Use `127.0.0.1`, not `localhost`, in health URLs.
- **Prove:** server route test. Harness: new build serving an emptied data
  folder → rollback triggered by the count check.

### P1-6. Old program + newer data after a "keep data" rollback

- **Evidence:** `server/lib/database/migration.dart:70`:
  `if (storedVersion >= currentVersion) return;` — an older exe opens a
  database with a newer schema and carries on. `rollback_service.bat`
  offers "keep today's data" with no check. Not a problem for this release
  (no schema change; schema stays at 5) but it is a trap for the next one.
- **Build:** record `schemaVersion` in each backup's `manifest.json`
  (read from the backup's database copy). On manual rollback with "keep
  data": compare the live schema version to the manifest's; if the live
  one is newer, refuse and explain that data must be restored too (or the
  rollback cancelled). Server: when `storedVersion > currentVersion`, log
  a loud error and exit non-zero instead of running.
- **Reading the schema version from PowerShell:** there is no SQLite CLI on
  the kiosk. Add a server flag `--print-db-info <db>` that prints
  `{schemaVersion, integrity}` (runs `PRAGMA integrity_check`) and exits;
  the backup script calls the exe it is backing up, with a fallback of
  "unknown" for pre-flag builds. This also gives **backup integrity
  verification** (currently only file count + bytes, `:97-102`).
- **Prove:** server tests for both flags; harness: bump `schema_version`
  in the live DB → "keep data" rollback refuses.

### P1-7. Sidecar found only by luck of the working directory; not in backups

- **Evidence:** `face_landmarks_service.dart:328-355`: the primary lookup
  is "parent of the exe's folder + `python\`", which for the new bundle is
  `server\build\cli\bundle\python\` — it does not exist. Detection works
  only through the fallback `Directory.current.path\python\` (`:345`),
  because WinSW sets `<workingdirectory>` to `server\`. The same applies to
  `face_landmarker.task`. Also, `server\python\` is not part of a backup, so
  a rolled-back exe runs against whatever sidecar script git last pulled.
- **Build:** add `--sidecar-dir` (and env `DART_GAMES_SIDECAR_DIR`) to the
  server, checked first. `install_service.bat` writes it into the XML
  arguments; the updater impl adds it to an existing XML if missing (same
  ANSI read/write helper as `Set-ServiceExe`). Copy `server\python\` into
  each backup (`sidecar\`) and restore it with the program.
- **Prove:** server test with an explicit dir and a different cwd. Harness:
  start the bundled exe from a cwd that is not `server\` with the flag →
  `/face-landmarks/diagnostics` reports `sidecarFound: true`.

### P1-8. Browsers can keep serving the old build after an update

- **Evidence:** `server/bin/server.dart:82` uses `createStaticHandler`
  with default headers; only the SPA fallback (`:114-118`) sends
  `cache-control: no-cache`. `index.html`, `flutter_bootstrap.js` and
  `main.dart.js` are therefore cached heuristically. The Apache deploy has
  `web/.htaccess` for this; the Dart server (the kiosk path) has nothing,
  which is why the updater's summary tells the operator to press Ctrl+F5.
- **Build:** wrap the static handler: `no-cache` for `index.html`,
  `flutter_bootstrap.js`, `flutter.js`, `main.dart.js`, `version.json`,
  `flutter_service_worker.js`, `build_number.txt`; `max-age=300` for the
  rest — the same policy as `web/.htaccess`.
- **Prove:** server test on response headers. Remove the Ctrl+F5 hint from
  the updater summary only after this ships.

### P1-9. `install_service.bat` lags behind the updater

- **Evidence:** `install_service.bat:114` and `:148` skip the server and
  web builds if outputs already exist — re-running it after a pull keeps a
  stale web app next to a new server. It writes no `build_number.txt` /
  `commit.txt`, takes no backup when replacing an existing service, and
  after `winsw start` (`:374`) reports SUCCESS without a health check.
- **Build:** rebuild when `commit.txt` differs from `HEAD` (or always);
  stamp build number and commit; if a service already exists, take a
  backup first; run the health check after start and fail loudly.
  Share the build/stamp/health steps with the updater impl through
  `service_backup.ps1` (rename it `service_tools.ps1` if it grows) rather
  than duplicating batch code.

### P1-10. No preflight, no log, needs "Run as administrator" by hand

- **Build:**
  1. **Self-elevation:** if not admin, relaunch with
     `powershell Start-Process -Verb RunAs` instead of printing an error.
     Applies to update, install, rollback, uninstall.
  2. **Preflight** (also runnable alone as `update_service.bat --check`,
     changes nothing): WinSW exe + XML present and parseable; service
     exists; `git`, `dart`, `flutter`, `robocopy` on PATH; free disk space
     ≥ 2 × (data + web + exe) + 3 GB build headroom; reachability of
     `github.com`, `pub.dev`, `storage.googleapis.com`; working tree state;
     Python/MediaPipe via the existing diagnostics route. Print one
     PASS/FAIL line each.
  3. **Transcript:** every run writes `logs\update\<timestamp>.log`
     (`Start-Transcript` in the PowerShell parts, `>> log 2>&1` tee for
     the batch parts). `last_update.txt` gets written on failure too, with
     the failing step, the log path and whether rollback succeeded.
  4. **Clear messages for known failures:** service logon failure (error
     1069 — password changed: "re-run install_service.bat"), port in use,
     disk full, no network.
  5. Prune backups after a **rollback** as well (today only after success,
     `update_service.bat:261` — repeated failures pile up full data copies).

### P2-1. Backups share a disk and a folder with the thing they protect

- **There is no second drive** (user decision), so backups stay in
  `backups\` inside the repo, on the same disk as the data. They protect
  against a bad update, not against a dead disk. Say so plainly in
  `kiosk-setup.md`, with one line on copying the newest `backups\<stamp>\`
  folder to a USB stick by hand if the user ever wants an off-disk copy.
  Do **not** build a `BACKUP_ROOT` option.
- Because everything shares one disk, the disk-space preflight (P1-10) is
  mandatory, not optional: refuse to start if free space is under
  2 × (data + web + exe) + 3 GB, and say how much is needed. A backup
  that fails for lack of space must leave the old build running
  (already true: `update_service.bat:178-184`) and delete its own
  half-written folder (not done today — incomplete folders are only
  removed by the next successful prune).
- `backups\` and `server\data\` are gitignored folders inside the repo; a
  `git clean -xfd` deletes both. The updater never runs `git clean`. Add a
  meta test that no script in the repo contains `git clean`, and a line
  in the doc never to run it on the kiosk.
- Do not move the data directory of an existing kiosk.

### P1-11. The kiosk path has spaces and nothing was tested with spaces

- **Evidence:** the user confirmed the kiosk's repo path contains spaces.
  Every hand test of backup / rollback / XML rewrite on this branch ran in
  a path **without** spaces. Places most likely to break: the unquoted
  `%BACKUP_PS1%` expansion (`update_service.bat:29`), `-RepoDir "…"` and
  `-Exe "…"` arguments passed through `powershell -File`, the
  `--web-root "…"` / `--data-dir "…"` regexes in `Get-ServiceConfig`
  (`service_backup.ps1:61-63`), robocopy arguments, `set /p … <"file"`,
  and `check_flutter_version.ps1` when the Flutter SDK path has spaces.
- **Build:** the harness (section 4) creates its fake kiosk under a
  folder named like `kiosk test dir\dart games\` **by default**, and
  points `-Flutter` at an SDK path with spaces in one scenario. Fix
  whatever breaks. Treat a failure here as P0 for the release.
- **Also:** `!` in a path breaks `setlocal enabledelayedexpansion`, and
  `&`/`)` break unquoted expansions. Preflight (P1-10) refuses to run
  from such a path with a clear message rather than misbehaving.

### P1-12. Remove `google_sign_in` and `flutter_secure_storage` (user decision)

- **Evidence:** neither package is imported anywhere in `lib/`, `test/`,
  `integration_test/` or `test_driver/` (`git grep "package:google_sign_in/"`
  and `"package:flutter_secure_storage/"` return nothing). The only traces
  are `pubspec.yaml:45` and `:54`, `pubspec.lock`, and in the web shell:
  `web/index.html:18` loads `https://accounts.google.com/gsi/client` and
  `:19` loads `google_sign_in_helper.js`; `web/google_sign_in_helper.js`
  (50 lines) defines `window.googleSignInHelper`, which no Dart code
  calls. So today every app start fetches a Google script the app never
  uses — on a kiosk, that is a needless external dependency at boot.
- **Build:**
  1. Re-run the greps first (the "if they are not used" condition). Also
     grep `lib/` for `googleSignInHelper`, `google.accounts` and
     `dart:js`/`js_interop` calls that could reach the helper. If anything
     turns up, stop and report instead of removing.
  2. Remove both lines from `pubspec.yaml`; `flutter pub get`; commit the
     resulting `pubspec.lock` (their transitive packages drop out too).
  3. Remove `web/index.html:18-19` and delete
     `web/google_sign_in_helper.js`.
  4. Check `android/`, `ios/`, `windows/` for leftover config that only
     those plugins needed (e.g. `AndroidManifest.xml` entries, `Info.plist`
     URL schemes, client-ID `<meta>` tags in `web/index.html`). Remove
     only what is clearly theirs.
  5. Docs: grep `docs/` and both skill copies for the two names and fix.
- **Do not remove `cupertino_icons`** — it has no imports because it is an
  icon-font asset; check for `CupertinoIcons` usage before even
  considering it. Out of scope.
- **Prove:** `flutter analyze lib/ test/` 0 errors; `flutter test` exit 0;
  `build.bat build web` succeeds; the release smoke (P2-3) shows the home
  screen with **no** request to `accounts.google.com` in the browser log;
  UI suite for `home_screen pause_modal` passes.

### P2-3. Release mode and tablet browsers have never been exercised

- **The tablets run the app in a browser** (user decision): there are no
  native Android/iOS builds to verify. Do not build an APK. The
  `android/` and `ios/` folders are unused by the deployment; leave them.
- The UI suite runs debug builds. Before the kiosk upgrade, run one
  `play_to_complete` test per game with `flutter drive --release`
  (one-time check; decide afterwards whether to add a `--release` option
  to the runner).
- Tablet browsers get the same release web build the kiosk serves. Run
  the release smoke at tablet viewport sizes (e.g. 1024×768 and 1366×1024,
  both orientations) for the home screen and one game menu, and read the
  screenshots. Real iPad Safari cannot be automated from this machine:
  put "open the app on one tablet after the upgrade" in section 8's
  checklist rather than claiming it was tested.

### P2-4. Stale references and follow-ups

- Add a meta lint in `test/meta/` that fails on any
  `package:flutter/material.dart` import in `lib/`, `test/`,
  `integration_test/`, `test_driver/`, docs code samples and both skill
  copies, so new games cannot reintroduce the deprecated import.
- Analyzer deprecations that predate the upgrade (`withOpacity`,
  `.red/.green/.blue`, `activeColor`, `MaterialState*`, `dart:html`) are
  not blocking. List them in a follow-up issue; do not mix into this work.
- `google_fonts` fetches fonts at runtime (no bundled font assets), so the
  kiosk needs internet at every app start. Out of scope here; note it.

### P2-5. Leftovers

- `C:\fsdk_t` (test copy of the Flutter SDK) — the user deletes it by hand.
- `server\bin\server.exe` stays on upgraded kiosks; harmless, and old
  backups point at it. Leave it.
- `kiosk-setup.md` must be rewritten once the above lands: one short
  "Upgrade" section (double-click `update_service.bat`), one "If it
  fails" section, everything else as reference.

---

## 3. Target operator experience

**Every upgrade after this one:**

1. Double-click `update_kiosk.bat` (it elevates itself).
2. Preflight prints PASS lines. Press Enter to accept `master`.
3. "Building the new version… the kiosk stays up." (several minutes)
4. "Switching over…" (seconds) → "Update complete. Build N."
5. On any failure: one clear sentence, the kiosk still or again on the old
   build, and the path to the log.

**This one upgrade (from build 918):** `update_kiosk.bat` does not exist
on the kiosk yet, so the operator right-clicks the existing
`update_service.bat` → Run as administrator, exactly as today. From the
pull onwards it is the new flow (steps 3–5). See section 8.

No manual `git pull`, no manual Flutter upgrade, no Ctrl+F5.

---

## 4. Test harness to commit (it exists only in a temp folder today)

Put it under `tools/kiosk_harness/`; `tools\verify_release.bat` (P1-4)
runs it. There is no CI. The fake kiosk lives in a path **with spaces**.

- **Fake kiosk folder:** `repo\dart-games-service.exe` (stand-in below),
  `repo\dart-games-service.xml` in the exact format `install_service.bat`
  writes (include a password with `&amp;` and a non-ASCII byte, written as
  ANSI), `repo\server\data` (copy of a small fixture DB), `repo\build\web`,
  and an old-style `repo\server\bin\server.exe` built from `master`
  (`dart compile exe` works there: sqlite3 2.x).
- **WinSW stand-in** (`fake_winsw.dart`, compiled with `dart compile exe`):
  `start` reads `dart-games-service.xml` from its own folder **as latin1**
  (WinSW re-reads the XML on every start — the behaviour the `<executable>`
  rewrite relies on), parses `<executable>`, `<arguments>`,
  `<workingdirectory>`, launches the exe detached, writes the PID to
  `fake_service.pid`; `stop` runs `taskkill /PID <pid> /T /F`.
  `Get-Service DartGamesServer` returns nothing in the harness, which
  `Wait-ServiceStopped` treats as stopped.
- **Scenarios** (each asserts XML bytes, served `WHICH.txt`, player count):
  failed build (service untouched) · staged build fails its own health
  check · new build fails health after swap → auto rollback, XML
  byte-identical · success · manual rollback keep-data / restore-data ·
  schema-newer refusal · bundle wiped then restored · prune keeps 3 ·
  dirty working tree · old-script (`e4fde55`) → new-stub bridge with
  `core.autocrlf` = `true`, `false` and `input` (real git clones) · Flutter SDK path with spaces.
- **The dress rehearsal (most important scenario):** the fake kiosk
  starts as a faithful copy of build 918 — `e4fde55`'s scripts, the old
  single `server\bin\server.exe`, an XML pointing at it — and one run of
  the old `update_service.bat` must end on the new build with data intact.
  This is the exact path the real kiosk will take, once, with no retry.

What was already proven by hand with this harness (re-prove after the
refactor): failed update rolled back exe path + web + data with the XML
byte-identical; good update passed health; keep-data left 21 players and
restore-data returned to 20; prune kept 3; a `dart build cli` bundle was
restored after `build\cli` was wiped.

---

## 5. Rules and traps for whoever builds this

- CLAUDE.md applies: never push without permission; never change failing
  tests without asking A/B; never touch dartboard emulator code;
  `test/shared` ↔ `integration_test/shared` and `skills/game.build` ↔
  `.claude/skills/game.build` stay in sync.
- Gates before calling it done: `flutter test`, `cd server && dart test`,
  `flutter analyze lib/ test/` — all green — plus the harness scenarios.
- The UI runner builds worktrees from `HEAD`: commit before running it.
  Run it in batches of three games (`run_ui_tests_parallel.bat a b c`) —
  five slots at once exhausted memory on the dev machine twice. From
  PowerShell, `Remove-Item Env:NoDefaultCurrentDirectoryInExePath` first.
- `dart build cli` **deletes its `-o` folder** before building. Never
  point it at `server\bin` or anything shared.
- The bundled exe must stay inside `bundle\` (`bin\server.exe` loads
  `..\lib\sqlite3.dll`).
- WinSW XML: read and write with `[Text.Encoding]::Default`, replace with a
  `MatchEvaluator`, never copy the file into a backup (it holds the service
  password and has an Administrators-only ACL).
- Line endings: see P0-3. Python heredocs in Git Bash eat backslashes in
  Windows paths — use the Edit tool for script edits.
- Server changes in this plan (flags, `/health`, cache headers, sidecar
  dir) are ordinary server code, not dartboard emulator code.

---

## 6. Build order

1. **P0-3** `.gitattributes` (including the `update_service.bat !text
   !eol` exception) + renormalize. Do first: every later script edit
   depends on it.
2. **P0-1** gate the test reset route. **P1-12** remove the two unused
   packages and the Google script from `web/index.html` (small,
   independent; get it in early so every later test run covers it).
3. **Harness** (section 4) committed, in a path with spaces (**P1-11**),
   covering today's behaviour; fix what spaces break.
4. **P1-3** lock files + `--enforce-lockfile`; **P1-4** version
   constraints, meta test, delete the dead workflow, add
   `tools\verify_release.bat`.
5. **P1-1** frozen-prefix `update_service.bat` + `update_service_impl.ps1`
   + `update_kiosk.bat`; **P1-2** dirty tree handling; **P1-10**
   self-elevation, preflight, transcript.
6. **P0-2** build-first / swap-second (the largest change; lands on top of
   the two-file split).
7. Server work: **P1-5** `/health`, **P1-6** `--print-db-info` + downgrade
   guard, **P1-7** `--sidecar-dir`, **P1-8** cache headers — each with
   server tests — then wire them into the scripts.
8. **P1-9** bring `install_service.bat` level.
9. **P2-x**, rewrite `kiosk-setup.md` around section 8.
10. Full gates + `tools\verify_release.bat`, the dress rehearsal under all
    three `core.autocrlf` settings, then the one-time release-mode and
    tablet-viewport checks (P2-3). No APK build.

Commit per numbered step. Do not push. Nothing goes to the kiosk until
step 10 passes and the user has merged to `master` — the kiosk's old
script offers `master` as its default branch.

---

## 7. Open questions for the user

Answered (see section 0): kiosk build (918), path has spaces, no GitHub
Actions, build first and upgrade once later, kiosk not yet upgraded.

Also answered since: remove the two unused packages (P1-12); no second
drive (P2-1); tablets use a browser (P2-3); `core.autocrlf` on the kiosk
is unknown and stays unknown — the design no longer depends on it
(P0-3, P1-1).

**Nothing is open.** Two things are unknown and are handled by measuring
at run time rather than asking:

- Size of the kiosk's `server\data` — the preflight measures it and
  refuses to start without enough free space.
- The kiosk's current Flutter version — `check_flutter_version.ps1
  -Upgrade` handles any older version.

If something unexpected turns up while building (a removal that is not
clean, a test that fails), stop and ask; do not guess.

---

## 8. The one real upgrade — what the finished work must make true

The kiosk goes from build 918 (`e4fde55`, old single-exe server, old
updater, unknown older Flutter, repo path with spaces) to the finished
build in **one run**, started the only way the kiosk knows today.

**Before the day (dev machine):** all of section 6 done;
`tools\verify_release.bat` green; UI suite green in batches of three;
dress rehearsal green; branch merged to `master` with the user's
permission.

**On the kiosk — the whole operator procedure:**

0. Open the app → Options → System Settings and confirm the sidebar says
   **Build 918**. (If it says anything else, stop: run `git pull` by hand
   first, then continue — the automatic hand-over is built for 918.)
1. Right-click `update_service.bat` → Run as administrator.
2. Press Enter at the branch menu (`master`).
3. Wait. Read the last screen.
4. Afterwards: run one Re-detect (Options → Players → face icon →
   Re-detect with mediapipe), and open the app once on a tablet.

**What must happen underneath, in order:**

1. Old script fetches and pulls `master`. If the pull fails (dirty tree,
   no network) it stops here: service never touched.
2. `cmd` resumes in the new file at the frozen-prefix boundary and calls
   `update_service_impl.ps1` (P1-1).
3. Preflight (P1-10): admin, disk space, network, tools on PATH, path
   characters. Failure: stop, service untouched.
4. Flutter SDK moved to exactly 3.50.1 if older (already built, `2b82d1f`).
   Failure: stop, service untouched.
5. New server and web app built into staging folders and smoke-started on
   a spare port against a copy of the data (P0-2). Failure: stop, service
   untouched.
6. Record player and history counts from the running old service (P1-5).
7. Stop service → backup old exe (`server\bin\server.exe`, the `files`
   kind), web, data, sidecar → swap in the staged build → rewrite
   `<executable>` and add `--sidecar-dir` in the XML → start.
8. Health: new build number served, counts not lower, sidecar still OK.
   Failure at 7 or 8: automatic rollback to the backup, XML restored,
   old service restarted and checked.
9. Final screen: build number, where the log is, and "run one Re-detect"
   (Options → Players → face icon → Re-detect with mediapipe).

**Acceptance for the whole plan:** the dress rehearsal performs exactly
this sequence on a build-918 replica in a path with spaces, twice — once
succeeding, once with a forced failure at each of steps 1, 3, 4, 5, 7
and 8 — and in every failing case the fake kiosk ends up serving build
918 with its original data and a byte-identical XML.

---

## 9. Implementation notes and follow-ups

### Where the plan changed while building it

- **Frozen prefix is 145 lines, not 144.** Build 918's `git pull` is line
  143; the frozen part runs through its `if errorlevel` and `popd`.
- **The harness admin shim must be an `.exe`.** A `net.cmd` shim ends the
  calling batch file (no `call`), which silently stopped the old updater.
  `tools/kiosk_harness/net_shim.dart` is compiled to `net.exe`.
- **Health uses the players list for before/after counts**, because the
  build-918 server has no counts route; `/api/v1/health` adds exact counts
  for builds from now on.
- **Rollback restores the service `<arguments>` too**, not just the exe:
  the build-918 server exits on unknown options such as `--sidecar-dir`.
  Each backup records the original arguments; an automatic rollback writes
  the original XML back byte for byte.
- **The impl does not run from a temp copy** (the plan's optional "second
  layer"): nothing in the update changes tracked files after the pull, so
  the checkout cannot change under it.
- **`install_service.bat` was rewritten** on the same module
  (`install_service_impl.ps1`) rather than patched, so install and update
  share the staged build, trial run, backup and health check.

### Follow-ups (not done here)

- **Analyzer deprecations that predate the upgrade:** 676
  `deprecated_member_use` infos in `lib/` and `test/` - `withOpacity` 640,
  `activeColor` 18, `MaterialState`/`MaterialStateProperty` 6, radio
  `groupValue`/`onChanged`/`value` 8, `dialogBackgroundColor` 1, `scale` 1 -
  plus `dart:html` imports. None block the build.
- **Two more unused packages:** `url_launcher` and `webview_flutter` have
  no imports in `lib/` (left from the same OAuth work as the removed
  `google_sign_in`). Only the two packages the user approved were removed.
- **`google_fonts` fetches fonts at runtime** (no bundled font files), so
  the kiosk needs internet at every app start. Bundling the fonts would
  remove that dependency.
- **Release-mode UI tests - found and fixed** (checked for P2-3): every
  game's `play_to_complete` test failed under `flutter drive --release`
  (and `--profile`), ~20 s in, with an empty failure message; build 918
  (e4fde55) failed the same way, debug mode passed. Cause: with no mocked
  text input, `tester.enterText` sends client id -1, which Flutter's
  `TextInput` accepts only inside an `assert` - so release builds dropped
  every typed player name and the Add Player dialog never closed. (The
  message was empty because `FlutterErrorDetails.toString()` is also built
  inside an `assert`.) Fix: `SettingsHelpers.ensureTextInputWorks()`
  registers the mock text input in non-debug builds, called from
  `resetServerState` and `UITestHelpers.addPlayer` (both mirrored copies);
  debug runs are unchanged. After the fix all 10 games pass
  play-to-complete in release mode. Still open: a `--release` option for
  the UI runner so this is exercised routinely, not by a one-off check.
  The release build was also loaded from the bundled server in Chrome at
  desktop size and four tablet sizes (1024x768, 768x1024, 1366x1024,
  1024x1366), home screen and a game setup screen.
- **Tablet layout (pre-existing, not caused by the upgrade):** at
  768x1024 portrait the game-setup "Available Players" column is so
  narrow that names wrap almost a letter per line and the header
  truncates to "A..."; at 768 and 1024 wide the home filter bar's last
  filter ("Solo / Team") is cut off at the right edge.
