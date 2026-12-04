# UI Automation Testing

## Overview

820 UI automation tests (+ 98 Treasure Divide) validate end-to-end user flows in Chrome browser.

**Run with:** `flutter drive` with chromedriver
**Sequential time:** ~988+ minutes (~16h 28m) — `run_ui_tests.bat`, interactive Chrome sessions visible
**Parallel time:** ~356+ minutes (~5h 56m) — `run_ui_tests_parallel.bat`, fully headless (no visible Chrome)
**OPTIONAL:** Ask user before running

## Test Suite

### Target Tag (69 tests, ~101 minutes)
1. Menu and Mechanics: 24 tests
2. Gameplay: 13 tests
3. Add Player: 6 tests
4. Results Screen: 6 tests
5. Visual Validation: 4 tests
6. Save & Resume: 16 tests

### Carnival Derby (40 tests, ~56 minutes)
1. Complete UI test coverage: 24 tests
2. Save & Resume: 16 tests

### Monster Mash (67 tests, ~93 minutes)
1. Add Player: 6 tests
2. Menu and Settings: 8 tests
3. Gameplay: 20 tests
4. Edit Score: 5 tests
5. Results Screen: 6 tests
6. Visual Validation: 6 tests
7. Save & Resume: 16 tests

### Reef Royale (83 tests, ~114 minutes)
1. Add Player: 6 tests
2. Menu and Settings: 10 tests
3. Gameplay: 30 tests
4. Edit Score: 6 tests
5. Results Screen: 6 tests
6. Visual Validation: 7 tests
7. Showcase: 1 test
8. Screenshot: 1 test
9. Save & Resume: 16 tests

### Clockwork Quest (107 tests, ~143 minutes)
1. Add Player: 10 tests
2. Menu and Settings: 20 tests
3. Gameplay: 38 tests
4. Edit Score: 11 tests
5. Results Screen: 11 tests
6. Save & Resume: 16 tests
7. Screenshot: 1 test

### Lunar Lander (46 tests, ~61 minutes)
1. Add Player: 3 tests
2. Edit Score: 4 tests
3. Gameplay: 10 tests
4. Menu and Settings: 5 tests
5. Navigation: 4 tests
6. Play to Complete: 5 tests
7. Results Screen: 8 tests
8. Save & Resume: 6 tests
9. Visual Validation: 1 test (11 screenshots)

### Pirate's Grid (63 tests, ~82 minutes)
1. Add Player: 6 tests
2. Edit Score: 5 tests
3. Gameplay: 14 tests
4. Menu and Settings: 7 tests
5. Navigation: 4 tests
6. Pause Modal: 3 tests
7. Play to Complete: 6 tests
8. Results Screen: 7 tests
9. Save & Resume: 6 tests
10. Visual Validation: 5 tests (1 screenshot test + 4 programmatic)

### Gladiator Arena (99 tests, ~131 minutes)
1. Add Player: 6 tests
2. Edit Score: 7 tests
3. Gameplay: 19 tests
4. Menu and Settings: 8 tests
5. Navigation: 4 tests
6. Pause Modal: 20 tests
7. Play to Complete: 5 tests
8. Results Screen: 7 tests
9. Save & Resume: 16 tests
10. Visual Validation: 7 tests (1 screenshot test + 6 programmatic)

### Tiki Golf (110 files)
1. Visual Validation: 1 file (27 screenshot captures covering menu, game, results across Solo/Team variants + mulligan state + Max Darts variants)
2. Menu and Settings: 11 files
3. Add Player: 6 files
4. Navigation: 4 files (mandatory pack — menu back, game back settings persist, change settings back to home, change settings preserves settings)
5. Gameplay: 13 files
6. Pause Modal: 3 files (20 testWidgets total)
7. Results Screen: 5 files
8. Save & Resume: 16 files (1 testWidget each — includes holeTargets + holeImagePaths preservation)
9. Edit Score: 5 files
10. Play to Complete: 5 files
11. Randomization: 4 files (Tiki Golf-specific — hole targets unique, targets vary between games, images shuffled, hole name follows image)
12. Team Setup: 10 files (Tiki Golf-specific — Solo/Team caps, random distribution table including N=8 and N=12 special cases, manual assignment, team crests)
13. Team Mode Gameplay: 10 files (Tiki Golf-specific — grouped turn order, best-ball scoring, team panel display, per-player mulligan in team mode)

### Treasure Divide (98 testWidgets across 83 files, ~145 minutes)
1. Add Player: 3 files
2. Edit Score: 5 files
3. Gameplay: 12 files
4. Menu and Settings: 11 files
5. Navigation: 4 files (mandatory pack — menu back, game back settings persist, change settings back to home, change settings preserves settings)
6. Pause Modal: 3 files (20 testWidgets total: 7 + 8 + 5)
7. Play to Complete: 5 files (TreasureDivideStrategy — sentinel target mapping for Any Double/Triple/Bull)
8. Results Screen: 7 files (5 base results + solo_tie + team_tie — tiebreaker display validation)
9. Save & Resume: 16 files (1 testWidget each — includes targetSequence, playerPirateThemes, teamAssignments preservation)
10. Team Setup: 7 files (4 base + solo_to_team + team_to_solo + team_random_no_ui — randomDistribution N=3..10 table, Solo Crew 6-dart badge)
11. Team Mode Gameplay: 4 files (3 base + team_results_all_winning_players — crew SUM aggregation, crew wipeout halving, active panel 6-dart indicator slots)
12. Visual Validation: 6 files (4 programmatic + 2 screenshot files — 22 total captures; split across menu/game and results files to fit 600s parallel budget)

**Known infrastructure flake:** `save_resume/resumed_state_correct_test.dart` — test assertions all pass ("All tests passed!" in log) but `flutter drive` crashes during chromedriver teardown with `SocketException: errno = 1225`. Both retry attempts hit the same deterministic teardown crash. Effective pass rate: 45/46. This is a `flutter drive` infrastructure bug, not a Lunar Lander code defect.

## Mandatory Results Screen Coverage

Every game's Results Screen UI tests MUST include these three tests. They catch bugs that unit tests cannot, because unit tests call functions directly without validating whether the results screen actually calls them.

### 1. Exit Button Navigation (`*_back_to_home_test.dart` or similar)
- Complete a game → click the exit/leave button
- Assert **at least three** game card keys are visible (e.g. `getCarnivalDerbyCard()`, `getTargetTagCard()`, `getMonsterMashCard()`)
- A single-card assertion is a false positive: `pushNamedAndRemoveUntil('/')` also satisfies it in the test environment but routes to the dartboard registration page in real use
- Implementation must use `Navigator.popUntil(context, (route) => route.isFirst)`, not `pushNamedAndRemoveUntil('/')`

### 2. Player Stats Updated (`winner_stats_updated_test.dart`)
- Complete a game → land on results screen → pump extra time for async calls
- Read `PlayerProvider` via `ProviderHelpers.findPlayerByName`
- Assert winner: `gamesPlayed == 1`, `gamesWon == 1`, `gameHistory.first.gameName == '<GameName>'`
- Assert each loser: `gamesPlayed == 1`, `gamesWon == 0`
- If `_updatePlayerStats()` is missing from results screen `initState`, stats stay at 0 and this test fails

### 3. Victory Music Triggered (`winner_stats_updated_test.dart` — same file as #2)
- `resetServerState()` resets `VictoryMusicService._initialized` to `false`
- After results screen loads, assert `VictoryMusicService().isInitialized == true`
- Proves `_playVictoryMusic()` called `getRandomMusicSource()` → `initialize()`
- If `_playVictoryMusic()` is missing from results screen `initState`, `isInitialized` stays `false`

See `integration_test/clockwork_quest/results/winner_stats_updated_test.dart` for the reference implementation of tests 2 and 3.

## ChromeDriver Version Sync

ChromeDriver must match the installed Chrome major version. The `update_chromedriver.bat` script handles this automatically:

```bash
# Check and update ChromeDriver if needed
./update_chromedriver.bat

# Force re-download even if versions match
./update_chromedriver.bat --force
```

**This runs automatically** at the start of `run_ui_tests.bat` and `run_ui_tests_stub.bat` — no manual intervention needed. If Chrome updates and the ChromeDriver version no longer matches, the script downloads the correct version before tests begin.

## Running UI Automation Tests

### Step 1: Start Backend Server

**CRITICAL:** The backend server must be running BEFORE tests. All providers read from the API. (When running via `run_ui_tests.bat`, the server is started automatically per game category.)

```bash
cd server
dart run bin/server.dart --enable-test-routes --data-dir ../ui_test_data
```

`--enable-test-routes` is required: it mounts `/api/v1/test/reset`, which
`resetServerState()` calls at the start of every UI test. Without it the
server answers 404 and every test fails in setup. (The runners pass it
themselves; the kiosk service never does.)

Leave this terminal running.

### Step 2: Start ChromeDriver

**CRITICAL:** ChromeDriver must be running BEFORE tests. (When running via `run_ui_tests.bat`, ChromeDriver is started automatically per game category.)

```bash
cd chromedriver/chromedriver-win64
./chromedriver.exe --port=4444
```

Leave this terminal running.

### Step 3: Run Tests

```bash
# All tests
./run_ui_tests.bat

# Specific game
./run_ui_tests.bat target_tag
./run_ui_tests.bat carnival
./run_ui_tests.bat monster_mash
./run_ui_tests.bat clockwork_quest

# Specific test file
flutter drive --driver=test_driver/integration_test.dart \
  --target=integration_test/target_tag/target_tag_menu_and_mechanics_test.dart \
  -d chrome
```

### Step 5: Stop ChromeDriver and Server

```bash
taskkill /F /IM chromedriver.exe
# Stop the server with Ctrl+C in its terminal, or:
taskkill /F /FI "WINDOWTITLE eq dart*server*" 2>nul
```

## Test Drivers

There are TWO test drivers — using the wrong one is a common mistake:

### Standard Driver (for UI automation tests)
**File:** `test_driver/integration_test.dart`

```dart
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver();
```

Use with: `flutter drive --driver=test_driver/integration_test.dart`

### Screenshot Driver (for screenshot/visual validation tests)
**File:** `test_driver/screenshot_test.dart`

```dart
import 'dart:io';
import 'package:integration_test/integration_test_driver_extended.dart' as driver;

Future<void> main() async {
  final dir = Directory('temp_screenshots');
  if (!dir.existsSync()) dir.createSync(recursive: true);

  await driver.integrationDriver(
    onScreenshot: (String screenshotName, List<int> screenshotBytes,
        [Map<String, Object?>? args]) async {
      final File image = File('temp_screenshots/$screenshotName.png');
      image.writeAsBytesSync(screenshotBytes);
      return true;
    },
  );
}
```

Use with: `flutter drive --driver=test_driver/screenshot_test.dart`

**CRITICAL:** Any test that calls `binding.takeScreenshot()` MUST use the screenshot driver. Using `integration_test.dart` instead will cause the test to hang on the first `takeScreenshot()` call because the standard driver has no `onScreenshot` callback.

### How to Tell Which Driver to Use

| Test calls `takeScreenshot()`? | Driver to use |
|-------------------------------|---------------|
| No | `test_driver/integration_test.dart` |
| Yes | `test_driver/screenshot_test.dart` |

### Screenshot Test File Structure — ONE `testWidgets`, Helper Bodies Fully Inlined

**Three patterns every working game's screenshot test follows:**

1. A screenshot test file contains exactly **one** `testWidgets` block, with all screenshot captures inside it.
2. Helpers are **defined inline** in the screenshot test file. No `import '_helpers.dart' as h;` (or any sibling file).
3. Helper *bodies* are also inlined — no imports of `shared/dart_throw_helpers.dart` or `shared/game_setup_helpers.dart`. Talk directly to `package:dart_games/services/mock_scolia_api_service.dart` and to the per-test `SettingsHelpers` / `UITestHelpers` / `PumpSequences` / `ProviderHelpers` shared files.

**Why are these "patterns" and not "rules"?** They were originally documented as preventing a `SocketException` at `WebDriver.quit` (a "cache hazard" / "DWDS disconnect" claim). That attribution was based on the Tiki Golf screenshot test failure — but we later applied all three structural fixes to Tiki Golf and the failure persisted unchanged. The actual cause turned out to be the 600s runtime-budget rule (next section), not any of these three patterns. So we don't have an isolated test case proving any pattern, on its own, causes that SocketException.

That said, the patterns are still worth following:

- `integration_test_driver_extended` genuinely uses a request/response loop and is documented as expecting one test per file. Multiple `testWidgets` in a screenshot test under `-d web-server` is at minimum protocol-fragile.
- Every working game's screenshot test follows all three. Diverging from a known-working shape with no upside isn't worth it.

**Diagnostic ordering when a screenshot test fails with `SocketException` at `WebDriver.quit` and no test prints in the log:**

1. **Check `DURATION=` in `integration_test_output/parallel/<game>_results.txt` first.** If it's near 600s, the cause is total runtime — see next section. (This is the Tiki Golf case.)
2. Only if duration is well under 600s: look at the three patterns above, and check whether `test_driver/integration_test.dart` (basic driver, no `onScreenshot`) is accidentally being used instead of `test_driver/screenshot_test.dart`.

**Pattern (use this template):**

```dart
// Imports: package + shared/ ONLY. NO `import '_helpers.dart' as h;`
import '../../shared/ui_test_helpers.dart';
import '../../shared/game_setup_helpers.dart';
import '../../shared/dart_throw_helpers.dart';
// ... other shared/ imports as needed ...

// Inline test-local helpers here (not in a sibling file):
Future<void> _screenshot(IntegrationTestWidgetsFlutterBinding binding,
    WidgetTester tester, String name) async { /* ... */ }
Future<void> _throwDartViaMock(WidgetTester tester, int n, {String multiplier = 'single'}) =>
    DartThrowHelpers.throwDartViaMock(tester, n, multiplier: multiplier);
// ... etc

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final config = GameUIConfig.<game>();

  group('<Game> - Screenshot Capture', () {
    setUp(() async {
      await UITestHelpers.resetServerState();
    });

    // Single continuous flow capturing all spec §12C visual states.
    testWidgets('Full screenshot flow', (WidgetTester tester) async {
      // === PART 1: MENU SCREEN STATES ===
      await UITestHelpers.navigateToGameMenu(tester, config);
      await _screenshot(binding, tester, '01_menu_...');
      // ... more captures ...

      // === PART 2: GAME SCREEN STATES ===
      // For scenarios needing different players/settings, call
      // `await UITestHelpers.resetServerState();` between parts to
      // avoid "player already exists" errors.
      await UITestHelpers.resetServerState();
      await GameSetupHelpers.setupAndStart<Game>(tester, config, playerNames: [...]);
      await _screenshot(binding, tester, '05_game_...');
      // ... more captures ...

      // ... etc — concatenate every part inside this one testWidgets
    });
  });
}
```

**Reference implementations:** `integration_test/gladiator_arena/visual_validation/gladiator_arena_screenshot_test.dart`, `integration_test/pirates_grid/visual_validation/pirates_grid_screenshot_test.dart`, `integration_test/tiki_golf/visual_validation/tiki_golf_screenshot_test.dart` — all use ONE `testWidgets`, inline helpers, no sibling-file imports.

### Screenshot Test File Runtime Budget — keep each file under 600s (10 min)

The parallel UI worker (`run_ui_tests_parallel_worker.bat`, line 253) polls each test's log every 3 seconds for one of `'All tests passed' | 'Some tests failed' | 'Application finished' | 'Failed to compile application'`, for **up to 600 seconds**. If the test is still executing at 600s, the worker kills Chrome — the framework never gets to emit "All tests passed", so the log shows only "Debug service listening" followed by a `SocketException` at `WebDriver.quit` (which is just teardown failing against a dead Chrome session). The on-disk signature is **identical** to the multi-`testWidgets` / helper-import failure modes documented above.

**Diagnostic check.** If a screenshot test fails with that SocketException signature, look at the worker's `DURATION=` field in `integration_test_output/parallel/<game>_results.txt`. If it's near 600s, total runtime is the root cause — not a structural bug in the test. Don't go down the deep-research path of bisecting `testWidgets` blocks and helper imports until you've ruled out the timeout.

**Fix.** Split the screenshot test across multiple files. Both files must contain `"screenshot"` in their filename (the worker auto-routes `findstr /i "screenshot"` matches to `test_driver/screenshot_test.dart`). Each file then runs as its own `flutter drive` invocation with its own fresh 600s budget. Same inline-helper rules apply to every file.

**Suggested split for a 9-hole / round-based game with 10+ scenarios:**
```
<game>_screenshot_test.dart         — menu states + early/mid gameplay
<game>_screenshot_results_test.dart — endgame + results screens (the heaviest scenarios)
```

The full-game-completion scenarios (rapid 9-hole loops, full match plays) are usually the slowest captures and the natural cut point.

**Past failure (Tiki Golf):** the full screenshot test was 698 lines / 28 captures including 2 full 9-hole rapid-completion loops. Total runtime ~12 minutes — well over the 600s budget. The test was failing identically to a structural bug for three rounds of fixes (consolidating `testWidgets`, removing `_helpers.dart`, inlining helper bodies) before we realized the timeout was the actual cause. Fix: split into `tiki_golf_screenshot_test.dart` (PARTS 1-5, ~7 min) + `tiki_golf_screenshot_results_test.dart` (PARTS 6-10, ~5 min). Both passed under their own 600s budgets.

## Running UI Tests in Parallel

The parallel runner executes all 5 game categories simultaneously, reducing wall-clock time from ~507 minutes to ~143 minutes (~3.5x speedup). Each game gets its own ChromeDriver and backend server instance. All Chrome sessions run **fully headless** — no interactive browser windows are launched.

### Quick Start

```bash
# Run all tests in parallel (~143 minutes, fully headless)
./run_ui_tests_parallel.bat

# Run specific game(s)
./run_ui_tests_parallel.bat target_tag
./run_ui_tests_parallel.bat target_tag monster_mash

# Filter by test type across all games
./run_ui_tests_parallel.bat save_resume

# Game + subfolder filter
./run_ui_tests_parallel.bat reef_royale/gameplay

# Against a release (or profile) build instead of debug
./run_ui_tests_parallel.bat --release --max-workers=3
./run_ui_tests_parallel.bat --release target_tag
```

### Release and Profile Builds

`--release` / `--profile` (either runner, anywhere in the arguments, not a
filter) adds that flag to every `flutter drive` call; the default stays
debug. Use it before a kiosk release — the kiosk serves a release build,
and debug-only behaviour hides release-only failures.

That is not hypothetical: until the shared helpers called
`SettingsHelpers.ensureTextInputWorks()`, every test that typed text failed
in release mode. `tester.enterText` without a mocked text input sends
client id -1, which Flutter accepts only inside an `assert`, so release
builds dropped the text silently (and the failure message was empty,
because `FlutterErrorDetails.toString()` is assert-only too). Any new helper
that types text must call `ensureTextInputWorks()` first, or go through
`UITestHelpers.addPlayer` / `resetServerState`, which already do.

Release compiles are slower than debug; the 600 s per-file budget still
applies.

### Port Assignments

Ports are auto-assigned by position in the `GAMES` list in `run_ui_tests_parallel.bat` (Server = 9000+N, ChromeDriver = 4443+N). The list includes per-game directories AND non-game test categories (`home_screen`, `pause_modal`) — every top-level subdirectory under `integration_test/` that holds tests gets its own worker, port, and isolated server.

| Test Category | Server Port | ChromeDriver Port |
|------|------------|-------------------|
| target_tag | 9001 | 4444 |
| carnival_derby | 9002 | 4445 |
| monster_mash | 9003 | 4446 |
| reef_royale | 9004 | 4447 |
| clockwork_quest | 9005 | 4448 |
| lunar_lander | 9006 | 4449 |
| pirates_grid | 9007 | 4450 |
| gladiator_arena | 9008 | 4451 |
| tiki_golf | 9009 | 4452 |
| home_screen | 9010 | 4453 |
| pause_modal | 9011 | 4454 |
| treasure_divide | 9012 | 4455 |

Directories the runners intentionally skip: `_smoke/` (manual self-tests for the failure-screenshot helper, run via direct `flutter drive` invocation) and `shared/` (helper files, no tests).

### Infrastructure Isolation

- Each game runs in its own worker process with a dedicated ChromeDriver and backend server
- PID-scoped Chrome killing ensures one worker's cleanup doesn't affect others
- Per-session database isolation (`X-DB-Session`) prevents cross-test data pollution
- Workers handle their own retry logic (restart ChromeDriver/server on infrastructure failures)

### Output

Results are saved to `integration_test_output/parallel/`:
- Per-test log files: `<test_name>.log`
- Per-game result summaries: `<game>_results.txt`
- Combined summary: `summary.txt`

### System Requirements

- 16GB+ RAM recommended for all games simultaneously
- Use filters to run fewer games if resources are limited

### When to Use Parallel vs Sequential

| Scenario | Runner |
|----------|--------|
| Full test suite run | `run_ui_tests_parallel.bat` |
| Debugging a single test | `run_ui_tests.bat <test>` |
| CI/CD pipeline | `run_ui_tests_parallel.bat` |
| Investigating flaky test | `run_ui_tests.bat <test>` |

### Stub Testing

Test the parallel orchestration without real infrastructure:

```bash
# All games (simulated)
./run_ui_tests_parallel_stub.bat

# With filters
./run_ui_tests_parallel_stub.bat target_tag

# Simulate failures
set STUB_FAIL=1
./run_ui_tests_parallel_stub.bat
```

### Adding a New Game to Parallel Tests

When adding a new game to Dart Games, include it in the parallel test runner:

1. Add the game name to the `GAMES` variable in `run_ui_tests_parallel.bat` (near the top of the file)
2. Ensure `integration_test/<game_name>/` exists with `*_test.dart` files
3. Update the port assignments table above with the next sequential ports

Ports are auto-assigned by position: Server = 9000+N, ChromeDriver = 4443+N. The help text and cleanup routines are fully dynamic — no other script changes needed.

## Critical Rule: Continuous Animations

**NEVER use `pumpAndSettle()` in integration tests.**

The splash screen has a `CircularProgressIndicator` (continuous animation) that prevents settling. Game screens also have pulse animations. Always use explicit `pump()` sequences instead.

See [Continuous Animations](continuous-animations.md) for details.

## Frame Pumping Patterns

### After Navigation
```dart
await tester.tap(find.text('Screen'));
await tester.pump(); // Process tap
await tester.pump(const Duration(seconds: 1)); // Navigation
await tester.pump(); // Process navigation
await tester.pump(const Duration(seconds: 5)); // Async loading
await tester.pump(); // Process data
```

### After Async Operations
```dart
await tester.pump(const Duration(seconds: 5)); // Wait for async
await tester.pump(); // Process data
await tester.pump(); // Rebuild
await tester.pump(); // Layout
await tester.pump(); // Paint
```

## Widget Finder Best Practices

### Use Widget Keys
```dart
// CORRECT
final button = find.byKey(YourGameKeys.startButton);

// AVOID
final button = find.text('Start Game');
```

### Scrollable Content
```dart
await tester.ensureVisible(find.byKey(someKey));
await tester.pump();
await tester.tap(find.byKey(someKey));
```

## Running Screenshot Tests

Screenshot tests use `binding.takeScreenshot()` to capture game states for visual validation. Follow these steps exactly:

### Step 1: Start ChromeDriver Fresh

```bash
# Kill any existing chromedriver (ONLY chromedriver, never kill all chrome.exe)
taskkill /F /IM chromedriver.exe

# Wait a few seconds, then start fresh
cd chromedriver/chromedriver-win64
./chromedriver.exe --port=4444
```

**CRITICAL:** Only kill `chromedriver.exe`. NEVER kill all `chrome.exe` processes — this kills the user's browser sessions and can leave Chrome in a crash recovery state that causes `AppConnectionException` on subsequent test runs.

### Step 2: Run With Screenshot Driver

```bash
# CORRECT — uses screenshot driver
flutter drive --driver=test_driver/screenshot_test.dart \
  --target=integration_test/<game>_screenshot_test.dart \
  -d chrome

# WRONG — standard driver has no onScreenshot callback, test will HANG
flutter drive --driver=test_driver/integration_test.dart \
  --target=integration_test/<game>_screenshot_test.dart \
  -d chrome
```

**Do NOT use `--no-headless`** — follow the same pattern as `run_ui_tests.bat`.

### Step 3: Evaluate Screenshots

Screenshots are saved to `temp_screenshots/`. Read each one and evaluate against the spec's visual checklist.

### Troubleshooting Screenshot Tests

| Symptom | Cause | Fix |
|---------|-------|-----|
| Test hangs on `takeScreenshot()` | Wrong driver (`integration_test.dart`) | Use `screenshot_test.dart` driver |
| Test hangs on "App launched, pumping..." | `pumpAndSettle()` after `app.main()` | Use manual `pump()` sequences |
| `AppConnectionException` | Chrome in crash recovery state | Open Chrome manually, dismiss recovery dialog, close Chrome, retry |
| `AppConnectionException` (persistent) | Stale chromedriver | Kill chromedriver, wait 3s, restart, wait 5s, then run test |
| Chrome launches then closes | ChromeDriver/Chrome version mismatch or stale session | Restart chromedriver fresh before each test run |

## Common Issues

### ChromeDriver Not Running
**Error:** "Unable to start a WebDriver session"
**Solution:** Start chromedriver on port 4444

### AppConnectionException
**Error:** `Instance of 'AppConnectionException'` during "Waiting for connection"
**Causes and solutions:**
1. **Chrome crash recovery dialog** — Open Chrome manually, dismiss the "Restore pages?" dialog, close Chrome, then retry the test
2. **Stale chromedriver** — Kill chromedriver, wait 3 seconds, restart it, wait 5 seconds, then run the test
3. **Previous test didn't clean up** — Kill only `chromedriver.exe` (NOT all Chrome processes), restart it

### Test Hangs
**Cause:** Using `pumpAndSettle()` on screen with continuous animations (including splash screen)
**Solution:** Use explicit `pump()` sequences — see [Continuous Animations](continuous-animations.md)

### Widget Not Found
**Cause:** Not pumping enough frames after async operations
**Solution:** Add more `pump()` calls after async waits

### Phantom Behavior (Duplicate Saves, Duplicate Data, Unexplained Test Pollution)

**First thing to check:** Flutter bug [#67090](https://github.com/flutter/flutter/issues/67090) causes `flutter drive -d chrome` to spawn **two browser instances** in headless mode. Both execute the test code and hit the same server. Chrome's `--headless=new` mode makes the two instances indistinguishable at the client level.

**Symptoms:**
- Duplicate game saves appearing in the database
- Player data created twice
- Tests failing due to unexpected extra records
- Flaky assertions on record counts or list lengths
- "Phantom" players or games that no test explicitly created

**Current mitigation:** Per-session database isolation (`X-DB-Session` header). Each browser instance generates a unique session ID in `resetServerState()`, and the server's `DatabaseRegistry` routes each session to its own isolated SQLite database. This prevents the duplicate browser from interfering with test data.

**If phantom behavior returns:**
1. Verify `resetServerState()` is called at the start of every `testWidgets` block
2. Check that `ApiConfig.dbSession` is being set (inspect the `X-DB-Session` header in server logs)
3. Confirm the server's `dbSessionMiddleware` is active and routing to session databases
4. Check server logs for requests without `X-DB-Session` — these hit the default database and could be from the phantom browser instance
5. As a last resort, check if Flutter has changed headless Chrome launch behavior in the current Flutter version

**History:** This bug was the root cause of extensive debugging during the server-side updates branch. Initial investigation incorrectly suspected test cleanup issues, leading to per-test-file server isolation. The actual fix was per-session database isolation, which allowed safely sharing one server per game category.

## Shared Test Helpers

UI automation tests use shared helpers from `integration_test/shared/` to avoid code duplication across games. Each game's `_helpers.dart` files delegate to these shared static methods rather than duplicating function bodies.

Key shared helpers:
- **`DartThrowHelpers`** — All dart simulation (throw, miss, bullseye, remove darts)
- **`GameSetupHelpers`** — Per-game setup with settings configuration
- **`SaveResumeHelpers`** — Save/resume test patterns and `GameSaveConfig` factories
- **`UITestHelpers`** — Navigation and player management
- **`PumpSequences`** — Standardized frame pumping patterns

When adding a new game, extend the shared helpers and create game-specific `_helpers.dart` files using the delegate pattern. See [Shared Helpers Reference](shared-helpers-reference.md) for templates and the full helper list.

## Font Measurement Tests (Utility, NOT part of the standard suite)

Two visual-ribbon integration tests live at the TOP level of
`integration_test/` (NOT inside a per-game folder — the runner
`run_ui_tests.bat` does NOT auto-discover them). They compare every
game's title fonts against **Target Tag as the visual baseline** and
report pixel-precise cap-height diffs.

- **`integration_test/appbar_title_measurement_test.dart`** — 3-column
  ribbon (current fs / recommended fs / baseline-aligned red-on-white
  overlay) sized for the **56 px AppBar** strip. Target = LuckiestGuy
  @ `fontSize: 36`. Applies to the three per-game screen files
  (`<game>_menu_screen.dart` / `<game>_game_screen.dart` /
  `<game>_results_screen.dart`).

- **`integration_test/home_screen_font_measurement_test.dart`** — same
  layout sized for the **44 px home-card label** strip
  (`SizedBox(height: 44)` in `home_screen.dart`). Target = LuckiestGuy
  @ `fontSize: 22`. Applies to a single per-game `+N` offset in the
  ternary inside `_buildGameCard(...)` in `lib/screens/home_screen.dart`.

**Run manually** (start chromedriver first; the tests are NOT in the
standard runner):

```bash
./chromedriver/chromedriver-win64/chromedriver.exe --port=4444 &
flutter drive --driver=test_driver/screenshot_test.dart \
  --target=integration_test/appbar_title_measurement_test.dart \
  -d chrome --web-browser-flag=--start-maximized \
  --browser-dimension=1920x1080
# ... then repeat for home_screen_font_measurement_test.dart
```

Screenshots land in `temp_screenshots/appbar_title_ribbon.png` and
`temp_screenshots/home_screen_font_ribbon.png`.

Use these when adding a new game (see the "Optional post-build font
audit" section in the game.build skill for the full workflow — add
the new game's `_Entry(...)` to both test files, run each, apply the
winning `fontSize` values, iterate until cap heights are within
±2 px of Target Tag's baseline in the pixel-precise Python analysis).

## Related Documentation

- [Test Overview](test-overview.md)
- [Continuous Animations](continuous-animations.md)
- [Shared Helpers Reference](shared-helpers-reference.md)
- [Build Process](../deployment/build-process.md)
