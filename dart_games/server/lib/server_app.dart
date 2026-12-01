import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:shelf_static/shelf_static.dart';

import 'database/database_registry.dart';
import 'middleware/cors_middleware.dart';
import 'middleware/logging_middleware.dart';
import 'routes/dartboard_routes.dart';
import 'routes/failed_stats_routes.dart';
import 'routes/health_routes.dart';
import 'routes/player_routes.dart';
import 'routes/saved_game_routes.dart';
import 'routes/settings_routes.dart';
import 'routes/test_routes.dart';
import 'routes/victory_music_routes.dart';

/// Everything that decides how the HTTP handler is put together.
///
/// Kept separate from `bin/server.dart` (argument parsing, database setup,
/// binding the socket) so the assembled handler can be exercised in tests.
class ServerOptions {
  /// Folder holding photos and music (and, by default, the database).
  final String dataDir;

  /// Flutter web build to serve at `/`, or null for API-only.
  final String? webRoot;

  /// Mount `/api/v1/test` (the data-wiping reset route). OFF by default:
  /// only the UI test runners pass `--enable-test-routes`. The kiosk must
  /// never expose it - see docs/deployment/kiosk-upgrade-hardening-plan.md
  /// (P0-1).
  final bool enableTestRoutes;

  /// Even with test routes on, `/reset` refuses to wipe the DEFAULT
  /// database (a request without `X-DB-Session`) unless this is set too.
  final bool allowDefaultDbReset;

  const ServerOptions({
    required this.dataDir,
    this.webRoot,
    this.enableTestRoutes = false,
    this.allowDefaultDbReset = false,
  });
}

/// Builds the complete request handler: API routes, optional static web
/// app with SPA fallback, and middleware.
///
/// The caller must have initialised [DatabaseRegistry] first.
Handler buildServerHandler(ServerOptions options) {
  final dataDir = options.dataDir;
  final app = Router();

  app.mount(
    '/api/v1/health',
    HealthRoutes(
      webRoot: options.webRoot == null ? null : p.absolute(options.webRoot!),
    ).router.call,
  );
  app.mount('/api/v1/settings', SettingsRoutes().router.call);
  app.mount('/api/v1/dartboard', DartboardRoutes().router.call);
  app.mount('/api/v1/players', PlayerRoutes(dataDir).router.call);
  app.mount('/api/v1/games', SavedGameRoutes().router.call);
  app.mount('/api/v1/music', VictoryMusicRoutes(dataDir).router.call);
  app.mount('/api/v1/stats', FailedStatsRoutes().router.call);
  if (options.enableTestRoutes) {
    app.mount(
      '/api/v1/test',
      TestRoutes(dataDir, null, options.allowDefaultDbReset).router.call,
    );
  }

  Handler rootHandler;
  final webRoot = options.webRoot;
  if (webRoot != null) {
    rootHandler = _withWebApp(app, p.absolute(webRoot));
  } else {
    rootHandler = app.call;
  }

  return const Pipeline()
      .addMiddleware(loggingMiddleware())
      .addMiddleware(corsMiddleware())
      .addMiddleware(dbSessionMiddleware())
      .addHandler(rootHandler);
}

/// Layers the static web app and an SPA fallback under the API router so
/// Flutter web's client-side routing works (unknown paths -> index.html).
Handler _withWebApp(Router app, String absWebRoot) {
  final staticHandler = withCacheHeaders(createStaticHandler(
    absWebRoot,
    defaultDocument: 'index.html',
  ));
  final indexBytes = File(p.join(absWebRoot, 'index.html')).readAsBytesSync();

  Response spaFallback(Request req) {
    // Only rewrite to index.html for likely client-side route requests;
    // a missing /assets/foo.png should still 404 so the browser shows
    // the real error instead of getting HTML.
    if (req.method != 'GET') {
      return Response.notFound('Not found');
    }
    final segments = req.url.pathSegments;
    // NEVER rewrite API paths. A missing setting (`GET /api/v1/settings/
    // voice_enabled` when the row doesn't exist) is a real 404 the
    // router intentionally returns, and clients rely on that status to
    // treat "no value stored" as null. If we fall through to
    // index.html here, `api_client.dart:getSetting` gets 200 with an
    // HTML body, `jsonDecode` throws, and the queue's `loadSettings`
    // try/catch swallows the error before it applies ANY subsequent
    // voice preference — so on every restart the app defaults to
    // browser TTS + OS-default voice (German on a de-DE Windows
    // kiosk) even though `voice_engine`, `system_voice`, etc. are
    // persisted correctly server-side.
    if (segments.isNotEmpty && segments.first == 'api') {
      return Response.notFound('Not found');
    }
    if (segments.isNotEmpty && segments.last.contains('.')) {
      return Response.notFound('Not found');
    }
    return Response.ok(
      indexBytes,
      headers: {
        'content-type': 'text/html; charset=utf-8',
        'cache-control': 'no-cache',
      },
    );
  }

  return Cascade()
      .add(app.call)
      .add(staticHandler)
      .add(spaFallback)
      .handler;
}

/// Files whose NAME stays the same while their CONTENT changes with every
/// build. A browser that caches them keeps running the old app after an
/// update (the reason the updater used to say "press Ctrl+F5"), so they
/// are served `no-cache`: the browser revalidates each time and gets a
/// cheap 304 when nothing changed. Mirrors and tightens web/.htaccess
/// (the Apache deploy) - see docs/deployment/kiosk-upgrade-hardening-plan.md
/// (P1-8).
const _revalidateExtensions = {'.html', '.js', '.mjs', '.wasm', '.json', '.txt'};

/// Cache-Control for everything else (images, fonts, audio): five minutes,
/// the same as web/.htaccess.
const _shortCache = 'public, max-age=300, must-revalidate';

/// Adds Cache-Control to successful static responses.
Handler withCacheHeaders(Handler inner) {
  return (Request request) async {
    final response = await inner(request);
    if (response.statusCode != 200 && response.statusCode != 304) {
      return response;
    }
    final segments = request.url.pathSegments;
    final name = segments.isEmpty || segments.last.isEmpty
        ? 'index.html'
        : segments.last.toLowerCase();
    final ext = p.extension(name);
    final value = (name == 'index.html' || name == 'flutter_service_worker.js')
        ? 'no-store, must-revalidate'
        : _revalidateExtensions.contains(ext)
            ? 'no-cache'
            : _shortCache;
    return response.change(headers: {'cache-control': value});
  };
}
