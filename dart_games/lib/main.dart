import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'providers/dartboard_provider.dart';
import 'providers/player_provider.dart';
import 'providers/horse_race_provider.dart';
import 'providers/target_tag_provider.dart';
import 'providers/monster_mash_provider.dart';
import 'providers/reef_royale_provider.dart';
import 'providers/clockwork_quest_provider.dart';
import 'providers/lunar_lander_provider.dart';
import 'providers/pirates_grid_provider.dart';
import 'providers/gladiator_arena_provider.dart';
import 'providers/tiki_golf_provider.dart';
import 'providers/treasure_divide_provider.dart';
import 'services/api/api_client.dart';
import 'services/api/api_config.dart';
import 'services/app_settings.dart';
import 'services/save_game_service.dart';
import 'services/storage_service.dart';
import 'services/victory_music_service.dart';
import 'services/global_connection_announcer.dart';
import 'widgets/dartboard_paused_modal/dartboard_status_announcer.dart';
import 'widgets/virtual_keyboard/virtual_keyboard_scaffold.dart';
import 'screens/splash_screen.dart';
import 'screens/dartboard_setup_screen.dart';
import 'screens/home_screen.dart';
import 'screens/games/clockwork_quest/clockwork_quest_menu_screen.dart';
import 'screens/games/clockwork_quest/clockwork_quest_game_screen.dart';
import 'screens/games/clockwork_quest/clockwork_quest_results_screen.dart';
import 'screens/games/lunar_lander/lunar_lander_menu_screen.dart';
import 'screens/games/lunar_lander/lunar_lander_game_screen.dart';
import 'screens/games/lunar_lander/lunar_lander_results_screen.dart';
import 'screens/games/pirates_grid/pirates_grid_menu_screen.dart';
import 'screens/games/pirates_grid/pirates_grid_game_screen.dart';
import 'screens/games/pirates_grid/pirates_grid_results_screen.dart';
import 'screens/games/tiki_golf/tiki_golf_menu_screen.dart';
import 'screens/games/tiki_golf/tiki_golf_game_screen.dart';
import 'screens/games/tiki_golf/tiki_golf_results_screen.dart';
import 'screens/games/treasure_divide/treasure_divide_menu_screen.dart';
import 'screens/games/treasure_divide/treasure_divide_game_screen.dart';
import 'screens/games/treasure_divide/treasure_divide_results_screen.dart';

/// Global API client instance, shared across all services.
///
/// Tracked via [_previousApiClient] so that each [main] call can dispose
/// the old client before creating a fresh one.  On the web this calls
/// `XMLHttpRequest.abort()` on every pending request, preventing stale
/// POST/PUT calls from a prior integration-test run from completing and
/// writing data to the server after it has been reset.
ApiClient? _previousApiClient;
late ApiClient apiClient;

/// Overflow trap — captures every FlutterError routed through
/// [FlutterError.onError] while running under
/// `--dart-define=OVERFLOW_TRAP=true`. Tests can read
/// [overflowTrapMessages] at end-of-test and throw with the contents so
/// the per-test log's `failureDetails` field shows exactly which
/// widget failed (overflow, duplicate GlobalKey, layout assertion,
/// pump errors, etc.). Empty (and the trap does nothing) when the
/// flag is off, so production behavior is untouched.
///
/// Each entry is tagged with an exception category so a failing test
/// can be triaged without inspecting the browser console:
///   [overflow] — RenderFlex overflow / RenderBox not laid out
///   [key]     — duplicate GlobalKey / conflicting keys
///   [assert]  — generic assertion failure
///   [other]   — anything else
final List<String> overflowTrapMessages = <String>[];

/// Wraps whatever was previously set on [FlutterError.onError] so the
/// default handler still fires (framework console reporting, exception
/// queue etc.) and only ADDs the trap on top. Idempotent — safe to call
/// on hot restart.
void _installOverflowTrap() {
  const enabled = bool.fromEnvironment('OVERFLOW_TRAP', defaultValue: false);
  if (!enabled) return;
  final previousHandler = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    final msg = details.exceptionAsString();
    final ctx = details.context?.toDescription() ?? '';

    // Known-benign framework race: MaterialApp.builder recreates
    // VirtualKeyboardScaffold on every route change, and its
    // FocusManager / InputModeService listeners can invalidate a
    // MediaQuery dependency on an about-to-deactivate element. The
    // framework reports the internal invariant here BEFORE any user
    // code runs (so no try/catch can catch it), but the widget's own
    // build handles it via pass-through — see
    // virtual_keyboard_scaffold.dart. Silence both the trap and the
    // flutter_test aggregator for this specific shape only — every
    // other error class still surfaces normally.
    if (msg.contains("Looking up a deactivated widget's ancestor is unsafe") &&
        ctx.contains('VirtualKeyboardScaffold')) {
      return;
    }

    String tag;
    if (msg.contains('overflow') ||
        msg.contains('RenderFlex') ||
        msg.contains('RenderBox was not laid out')) {
      tag = 'overflow';
    } else if (msg.contains('GlobalKey') ||
        msg.contains('Multiple widgets used the same GlobalKey') ||
        msg.contains('Duplicate GlobalKey')) {
      tag = 'key';
    } else if (msg.contains('Failed assertion') || msg.contains('assert')) {
      tag = 'assert';
    } else {
      tag = 'other';
    }
    overflowTrapMessages.add(
      ctx.isEmpty ? '[$tag] $msg' : '[$tag] $msg [context: $ctx]',
    );
    previousHandler?.call(details);
  };
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _installOverflowTrap();

  // Dispose previous ApiClient to cancel any in-flight HTTP requests
  // from a prior integration-test run or hot restart.
  _previousApiClient?.dispose();

  // Initialize API client — port comes from --dart-define=SERVER_PORT (tests)
  // or falls back to 8080 (production).
  ApiConfig.configure(ApiConfig.baseUrl);
  apiClient = ApiClient();
  _previousApiClient = apiClient;

  // Initialize services with the API client
  AppSettings.initialize(apiClient);
  StorageService.initialize(apiClient);
  VictoryMusicService().initializeApi(apiClient);
  // Game screens construct SaveGameService() without arguments; point those
  // at the shared client rather than letting each mint its own.
  SaveGameService.defaultClient = apiClient;

  // Initialize the app-root pause/reconnect announcer. Owns its own
  // GameAnnouncementQueueService so the dartboard disconnect /
  // reconnect voice lines work from EVERY screen (home, game menus,
  // game screens, results) — not just from inside a game where the
  // per-game audio helper exists.
  await GlobalConnectionAnnouncer.instance.initialize();

  // Preload all Google Fonts used in the app to prevent FOUT (Flash of Unstyled Text)
  await _preloadFonts();

  // UniqueKey forces Flutter to create a fresh element tree (and fresh
  // providers) each time runApp() is called.  Without it, runApp() with a
  // const widget reuses the existing elements via canUpdate(), which leaks
  // in-memory provider state across integration-test runs.
  runApp(DartGamesApp(key: UniqueKey()));
}

Future<void> _preloadFonts() async {
  // Preload Nunito (main app font) with all weights
  GoogleFonts.nunito(fontWeight: FontWeight.w300);
  GoogleFonts.nunito(fontWeight: FontWeight.w400);
  GoogleFonts.nunito(fontWeight: FontWeight.w500);
  GoogleFonts.nunito(fontWeight: FontWeight.w600);
  GoogleFonts.nunito(fontWeight: FontWeight.w700);
  GoogleFonts.nunito(fontWeight: FontWeight.w900);

  // Preload Carnival Derby fonts
  GoogleFonts.rye(fontWeight: FontWeight.bold);
  GoogleFonts.bangers();
  GoogleFonts.luckiestGuy();
  GoogleFonts.montserrat(fontWeight: FontWeight.w300);
  GoogleFonts.montserrat(fontWeight: FontWeight.w500);
  GoogleFonts.montserrat(fontWeight: FontWeight.w900);

  // Preload Target Tag fonts
  GoogleFonts.fredoka(fontWeight: FontWeight.w400);
  GoogleFonts.fredoka(fontWeight: FontWeight.w500);
  GoogleFonts.fredoka(fontWeight: FontWeight.w700);

  // Preload Monster Mash fonts
  GoogleFonts.creepster();
  GoogleFonts.pirataOne();
  // Montserrat already loaded for Carnival Derby

  // Preload Clockwork Quest fonts
  GoogleFonts.cinzelDecorative(fontWeight: FontWeight.w400);
  GoogleFonts.cinzelDecorative(fontWeight: FontWeight.w700);
  GoogleFonts.lato(fontWeight: FontWeight.w400);
  GoogleFonts.lato(fontWeight: FontWeight.w600);
  GoogleFonts.lato(fontWeight: FontWeight.w700);

  // Preload Lunar Lander fonts
  GoogleFonts.orbitron(fontWeight: FontWeight.w400);
  GoogleFonts.orbitron(fontWeight: FontWeight.w700);
  GoogleFonts.exo2(fontWeight: FontWeight.w400);
  GoogleFonts.exo2(fontWeight: FontWeight.w600);
  GoogleFonts.exo2(fontWeight: FontWeight.w700);

  // Preload Pirate's Grid fonts (PirataOne already loaded for Monster Mash)
  GoogleFonts.lora(fontWeight: FontWeight.w400);
  GoogleFonts.lora(fontWeight: FontWeight.w600);
  GoogleFonts.lora(fontWeight: FontWeight.w700);

  // Preload Gladiator Arena fonts
  GoogleFonts.cinzel(fontWeight: FontWeight.w400);
  GoogleFonts.cinzel(fontWeight: FontWeight.w700);
  // Lato already loaded for Clockwork Quest

  // Preload Tiki Golf fonts
  GoogleFonts.boogaloo();
  // Nunito already loaded as the main app font

  // Preload Treasure Divide fonts (PirataOne already loaded for Monster Mash)
  GoogleFonts.merriweather(fontWeight: FontWeight.w400);
  GoogleFonts.merriweather(fontWeight: FontWeight.w600);
  GoogleFonts.merriweather(fontWeight: FontWeight.w700);

  // Only the app's base font blocks the first frame. The game display fonts
  // are requested above and awaited in the background: nothing on the home
  // screen needs them, and the splash gives them ~1s of head start before any
  // game screen can be reached. Awaiting every family here delayed first
  // paint by the slowest of them.
  await GoogleFonts.pendingFonts([GoogleFonts.nunito()]);

  unawaited(GoogleFonts.pendingFonts([
    GoogleFonts.rye(),
    GoogleFonts.bangers(),
    GoogleFonts.luckiestGuy(),
    GoogleFonts.montserrat(),
    GoogleFonts.fredoka(),
    GoogleFonts.creepster(),
    GoogleFonts.pirataOne(),
    GoogleFonts.cinzelDecorative(),
    GoogleFonts.lato(),
    GoogleFonts.orbitron(),
    GoogleFonts.exo2(),
    GoogleFonts.lora(),
    GoogleFonts.cinzel(),
    GoogleFonts.boogaloo(),
    GoogleFonts.merriweather(),
  ]));
}

class DartGamesApp extends StatelessWidget {
  const DartGamesApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) {
          final provider = DartboardProvider();
          provider.initialize(apiClient);
          return provider;
        }),
        ChangeNotifierProvider(create: (_) {
          final provider = PlayerProvider();
          provider.initialize(apiClient);
          return provider;
        }),
        ChangeNotifierProvider(create: (_) => HorseRaceProvider(apiClient: apiClient)),
        ChangeNotifierProvider(create: (_) => TargetTagProvider(apiClient: apiClient)),
        ChangeNotifierProvider(create: (_) => MonsterMashProvider(apiClient: apiClient)),
        ChangeNotifierProvider(create: (_) => ReefRoyaleProvider(apiClient: apiClient)),
        ChangeNotifierProvider(create: (_) => ClockworkQuestProvider(apiClient: apiClient)),
        ChangeNotifierProvider(create: (_) => LunarLanderProvider(apiClient: apiClient)),
        ChangeNotifierProvider(create: (_) => PiratesGridProvider(apiClient: apiClient)),
        ChangeNotifierProvider(create: (_) => GladiatorArenaProvider(apiClient: apiClient)),
        ChangeNotifierProvider(create: (_) => TikiGolfProvider()),
        ChangeNotifierProvider(create: (_) => TreasureDivideProvider()),
      ],
      // App-root dartboard pause/reconnect announcer. Wired here so the
      // voice line fires from EVERY screen (home, game menus, game
      // screens, results) — matching where DartboardPausedModal is
      // shown. The widget renders its child unchanged; it's purely a
      // side-effect listener on DartboardProvider status transitions.
      child: DartboardStatusAnnouncer(
        onPaused: GlobalConnectionAnnouncer.instance.announceGamePaused,
        onReconnected:
            GlobalConnectionAnnouncer.instance.announceConnectionRestored,
        child: MaterialApp(
        title: 'Dart Games',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFFFF6B35),
            primary: const Color(0xFFFF6B35), // Flame Orange
            secondary: const Color(0xFFF7931E), // Tangerine Orange
            tertiary: const Color(0xFF004E89), // Deep Ocean Blue
            brightness: Brightness.light,
          ),
          useMaterial3: true,
          textTheme: _nunitoTextTheme(ThemeData.light().textTheme).copyWith(
            // Hero Headers - Black (900), 32-40pt, negative letter spacing
            displayLarge: GoogleFonts.nunito(
              fontWeight: FontWeight.w900,
              fontSize: 40,
              letterSpacing: -0.02 * 40, // -0.02em
              height: 1.2,
            ),
            displayMedium: GoogleFonts.nunito(
              fontWeight: FontWeight.w900,
              fontSize: 36,
              letterSpacing: -0.02 * 36,
              height: 1.2,
            ),
            displaySmall: GoogleFonts.nunito(
              fontWeight: FontWeight.w900,
              fontSize: 32,
              letterSpacing: -0.02 * 32,
              height: 1.2,
            ),
            // Screen Titles - Bold (700), 24pt
            headlineLarge: GoogleFonts.nunito(
              fontWeight: FontWeight.w700,
              fontSize: 28,
              height: 1.3,
            ),
            headlineMedium: GoogleFonts.nunito(
              fontWeight: FontWeight.w700,
              fontSize: 24,
              height: 1.3,
            ),
            headlineSmall: GoogleFonts.nunito(
              fontWeight: FontWeight.w700,
              fontSize: 24,
              height: 1.3,
            ),
            // Live Scores - Semi-Bold (600), 28pt+, tabular nums
            titleLarge: GoogleFonts.nunito(
              fontWeight: FontWeight.w600,
              fontSize: 28,
              fontFeatures: const [FontFeature.tabularFigures()],
              height: 1.2,
            ),
            // Sub-headers - Medium (500), 18pt
            titleMedium: GoogleFonts.nunito(
              fontWeight: FontWeight.w500,
              fontSize: 18,
              height: 1.3,
            ),
            // Primary Actions - Bold (700), 18pt
            titleSmall: GoogleFonts.nunito(
              fontWeight: FontWeight.w700,
              fontSize: 18,
              height: 1.2,
            ),
            // Body/Rules - Regular (400), 16pt, line height 1.4x
            bodyLarge: GoogleFonts.nunito(
              fontWeight: FontWeight.w400,
              fontSize: 16,
              height: 1.4,
            ),
            // Body - Regular (400), 16pt, line height 1.4x
            bodyMedium: GoogleFonts.nunito(
              fontWeight: FontWeight.w400,
              fontSize: 16,
              height: 1.4,
            ),
            // Secondary Info - Regular (400), 14pt
            bodySmall: GoogleFonts.nunito(
              fontWeight: FontWeight.w400,
              fontSize: 14,
              height: 1.3,
            ),
            // Micro-Copy - Light (300), 12pt
            labelSmall: GoogleFonts.nunito(
              fontWeight: FontWeight.w300,
              fontSize: 12,
              height: 1.3,
            ),
            // Labels Medium - Medium (500), 14pt
            labelMedium: GoogleFonts.nunito(
              fontWeight: FontWeight.w500,
              fontSize: 14,
              height: 1.3,
            ),
            // Labels Large - Bold (700), 16pt for buttons
            labelLarge: GoogleFonts.nunito(
              fontWeight: FontWeight.w700,
              fontSize: 16,
              height: 1.2,
            ),
          ),
          elevatedButtonTheme: ElevatedButtonThemeData(
            style: ElevatedButton.styleFrom(
              elevation: 4,
              shadowColor: Colors.black45,
            ),
          ),
          cardTheme: CardThemeData(
            elevation: 4,
            shadowColor: Colors.black26,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        darkTheme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFFFF6B35),
            primary: const Color(0xFFFF8C5A), // Lighter Flame Orange for dark mode
            secondary: const Color(0xFFFFB347), // Lighter Tangerine Orange
            tertiary: const Color(0xFF4A90E2), // Lighter Ocean Blue
            brightness: Brightness.dark,
          ),
          useMaterial3: true,
          textTheme: _nunitoTextTheme(ThemeData.dark().textTheme).copyWith(
            // Hero Headers - Black (900), 32-40pt, negative letter spacing
            displayLarge: GoogleFonts.nunito(
              fontWeight: FontWeight.w900,
              fontSize: 40,
              letterSpacing: -0.02 * 40,
              height: 1.2,
            ),
            displayMedium: GoogleFonts.nunito(
              fontWeight: FontWeight.w900,
              fontSize: 36,
              letterSpacing: -0.02 * 36,
              height: 1.2,
            ),
            displaySmall: GoogleFonts.nunito(
              fontWeight: FontWeight.w900,
              fontSize: 32,
              letterSpacing: -0.02 * 32,
              height: 1.2,
            ),
            // Screen Titles - Bold (700), 24pt
            headlineLarge: GoogleFonts.nunito(
              fontWeight: FontWeight.w700,
              fontSize: 28,
              height: 1.3,
            ),
            headlineMedium: GoogleFonts.nunito(
              fontWeight: FontWeight.w700,
              fontSize: 24,
              height: 1.3,
            ),
            headlineSmall: GoogleFonts.nunito(
              fontWeight: FontWeight.w700,
              fontSize: 24,
              height: 1.3,
            ),
            // Live Scores - Semi-Bold (600), 28pt+, tabular nums
            titleLarge: GoogleFonts.nunito(
              fontWeight: FontWeight.w600,
              fontSize: 28,
              fontFeatures: const [FontFeature.tabularFigures()],
              height: 1.2,
            ),
            // Sub-headers - Medium (500), 18pt
            titleMedium: GoogleFonts.nunito(
              fontWeight: FontWeight.w500,
              fontSize: 18,
              height: 1.3,
            ),
            // Primary Actions - Bold (700), 18pt
            titleSmall: GoogleFonts.nunito(
              fontWeight: FontWeight.w700,
              fontSize: 18,
              height: 1.2,
            ),
            // Body/Rules - Regular (400), 16pt, line height 1.4x
            bodyLarge: GoogleFonts.nunito(
              fontWeight: FontWeight.w400,
              fontSize: 16,
              height: 1.4,
            ),
            // Body - Regular (400), 16pt, line height 1.4x
            bodyMedium: GoogleFonts.nunito(
              fontWeight: FontWeight.w400,
              fontSize: 16,
              height: 1.4,
            ),
            // Secondary Info - Regular (400), 14pt
            bodySmall: GoogleFonts.nunito(
              fontWeight: FontWeight.w400,
              fontSize: 14,
              height: 1.3,
            ),
            // Micro-Copy - Light (300), 12pt
            labelSmall: GoogleFonts.nunito(
              fontWeight: FontWeight.w300,
              fontSize: 12,
              height: 1.3,
            ),
            // Labels Medium - Medium (500), 14pt
            labelMedium: GoogleFonts.nunito(
              fontWeight: FontWeight.w500,
              fontSize: 14,
              height: 1.3,
            ),
            // Labels Large - Bold (700), 16pt for buttons
            labelLarge: GoogleFonts.nunito(
              fontWeight: FontWeight.w700,
              fontSize: 16,
              height: 1.2,
            ),
          ),
        ),
        themeMode: ThemeMode.light, // Default to light mode for carnival feel
        // On-screen keyboard: wraps the whole app tree so any TextField
        // gaining focus while the user is on a touchscreen (e.g. the
        // Windows all-in-one kiosk) auto-summons an in-app QWERTY. When
        // a physical keyboard + mouse are in use, the scaffold stays
        // invisible and out of the way.
        builder: (context, child) => VirtualKeyboardScaffold(
          child: child ?? const SizedBox.shrink(),
        ),
        initialRoute: '/',
        routes: {
          '/': (context) => const SplashScreen(),
          '/dartboard-setup': (context) => const DartboardSetupScreen(),
          '/home': (context) => const HomeScreen(),
          '/clockwork_quest_menu': (context) => const ClockworkQuestMenuScreen(),
          '/clockwork_quest_game': (context) => const ClockworkQuestGameScreen(),
          '/clockwork_quest_results': (context) => const ClockworkQuestResultsScreen(),
          '/lunar_lander_menu': (context) => const LunarLanderMenuScreen(),
          '/lunar_lander_game': (context) => const LunarLanderGameScreen(),
          '/lunar_lander_results': (context) => const LunarLanderResultsScreen(),
          '/pirates_grid_menu': (context) => const PiratesGridMenuScreen(),
          '/pirates_grid_game': (context) => const PiratesGridGameScreen(),
          '/pirates_grid_results': (context) => const PiratesGridResultsScreen(),
          '/tiki-golf-menu': (context) => const TikiGolfMenuScreen(),
          '/tiki-golf-game': (context) => const TikiGolfGameScreen(),
          '/tiki-golf-results': (context) => const TikiGolfResultsScreen(),
          '/treasure-divide': (context) => const TreasureDivideMenuScreen(),
          '/treasure-divide/game': (context) => const TreasureDivideGameScreen(),
          '/treasure-divide/results': (context) => const TreasureDivideResultsScreen(),
        },
      ),
      ),
    );
  }
}

/// Applies Nunito to every style of [base].
///
/// Mirrors `GoogleFonts.nunitoTextTheme()`, which since google_fonts 9 returns
/// the `TextTheme` from the standalone `material_ui` package — a different
/// type from Flutter's own `TextTheme` that `ThemeData` does not accept.
/// `TextStyle` is shared, so mapping each style keeps every weight loading.
TextTheme _nunitoTextTheme(TextTheme base) => TextTheme(
      displayLarge: GoogleFonts.nunito(textStyle: base.displayLarge),
      displayMedium: GoogleFonts.nunito(textStyle: base.displayMedium),
      displaySmall: GoogleFonts.nunito(textStyle: base.displaySmall),
      headlineLarge: GoogleFonts.nunito(textStyle: base.headlineLarge),
      headlineMedium: GoogleFonts.nunito(textStyle: base.headlineMedium),
      headlineSmall: GoogleFonts.nunito(textStyle: base.headlineSmall),
      titleLarge: GoogleFonts.nunito(textStyle: base.titleLarge),
      titleMedium: GoogleFonts.nunito(textStyle: base.titleMedium),
      titleSmall: GoogleFonts.nunito(textStyle: base.titleSmall),
      bodyLarge: GoogleFonts.nunito(textStyle: base.bodyLarge),
      bodyMedium: GoogleFonts.nunito(textStyle: base.bodyMedium),
      bodySmall: GoogleFonts.nunito(textStyle: base.bodySmall),
      labelLarge: GoogleFonts.nunito(textStyle: base.labelLarge),
      labelMedium: GoogleFonts.nunito(textStyle: base.labelMedium),
      labelSmall: GoogleFonts.nunito(textStyle: base.labelSmall),
    );
