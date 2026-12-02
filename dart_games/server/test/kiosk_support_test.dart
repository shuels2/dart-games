// Server features the kiosk update scripts rely on. See
// docs/deployment/kiosk-upgrade-hardening-plan.md: P1-5 (health), P1-6
// (downgrade guard, --print-db-info), P1-7 (--sidecar-dir), P1-8 (cache
// headers).
import 'dart:convert';
import 'dart:io';

import 'package:dart_games_server/database/database.dart';
import 'package:dart_games_server/database/database_info.dart';
import 'package:dart_games_server/database/database_registry.dart';
import 'package:dart_games_server/database/migration.dart';
import 'package:dart_games_server/routes/health_routes.dart';
import 'package:dart_games_server/server_app.dart';
import 'package:dart_games_server/services/face_landmarks_service.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;
import 'package:test/test.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('kiosk_support_'));
  tearDown(() {
    FaceLandmarksService.instance.resetForTesting();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  /// A real on-disk database at the current schema with [players] players
  /// and one history row each.
  String makeDb({int players = 2}) {
    final path = p.join(tmp.path, 'dart_games.db');
    final db = Database(path);
    for (var i = 0; i < players; i++) {
      db.rawDb.execute(
        "INSERT INTO players (id, name, created_at) VALUES (?, ?, ?);",
        ['p$i', 'Player $i', '2026-12-01T00:00:00.000'],
      );
      db.rawDb.execute(
        'INSERT INTO game_history (id, player_id, game_name, timestamp, '
        'duration_ms) VALUES (?, ?, ?, ?, ?);',
        ['h$i', 'p$i', 'Target Tag', '2026-12-01T00:00:00.000', 1000],
      );
    }
    db.close();
    return path;
  }

  void setStoredVersion(String path, int version) {
    final raw = sqlite3.sqlite3.open(path);
    raw.execute('UPDATE schema_version SET version = ?;', [version]);
    raw.close();
  }

  group('downgrade guard (P1-6)', () {
    test('a database from a newer build is refused, not opened', () {
      final path = makeDb();
      setStoredVersion(path, MigrationRunner.currentVersion + 1);
      expect(() => Database(path), throwsA(isA<SchemaTooNewException>()));
    });

    test('the refusal message tells the operator what to do', () {
      final e = SchemaTooNewException(9, 5);
      expect(e.toString(), contains('restore data'));
      expect(e.toString(), contains('9'));
    });

    test('the current version still opens normally', () {
      final path = makeDb();
      expect(() => Database(path).close(), returnsNormally);
    });
  });

  group('readDatabaseInfo / --print-db-info (P1-6)', () {
    test('reports schema, integrity and counts', () {
      final info = readDatabaseInfo(makeDb(players: 3));
      expect(info['error'], isNull);
      expect(info['schemaVersion'], MigrationRunner.currentVersion);
      expect(info['supportedSchemaVersion'], MigrationRunner.currentVersion);
      expect(info['integrity'], 'ok');
      expect(info['playerCount'], 3);
      expect(info['gameHistoryCount'], 3);
    });

    test('reads a newer-schema database without migrating or throwing', () {
      final path = makeDb();
      setStoredVersion(path, 99);
      final info = readDatabaseInfo(path);
      expect(info['error'], isNull);
      expect(info['schemaVersion'], 99);
      // Read-only: still 99 afterwards.
      expect(readDatabaseInfo(path)['schemaVersion'], 99);
    });

    test('a missing file is reported, not thrown', () {
      final info = readDatabaseInfo(p.join(tmp.path, 'nope.db'));
      expect(info['exists'], isFalse);
      expect(info['error'], isNotNull);
    });

    test('a file that is not a database is reported, not thrown', () {
      final f = File(p.join(tmp.path, 'junk.db'))
        ..writeAsStringSync('not sqlite');
      final info = readDatabaseInfo(f.path);
      expect(info['error'], isNotNull);
    });
  });

  group('GET /api/v1/health (P1-5)', () {
    late Database db;
    setUp(() => db = Database(':memory:'));
    tearDown(() => db.close());

    Future<Map<String, dynamic>> health(HealthRoutes routes,
        [String query = '']) async {
      final r = await routes.router
          .call(Request('GET', Uri.parse('http://localhost/$query')));
      expect(r.statusCode, 200);
      expect(r.headers['cache-control'], 'no-store');
      return jsonDecode(await r.readAsString()) as Map<String, dynamic>;
    }

    test('keeps status and timestamp (the app already reads them)', () async {
      final body = await health(HealthRoutes(testDb: db.rawDb));
      expect(body['status'], 'ok');
      expect(body['timestamp'], isA<String>());
    });

    test('reports the build and commit stamped into the web root', () async {
      final web = Directory(p.join(tmp.path, 'web'))..createSync();
      File(p.join(web.path, 'build_number.txt')).writeAsStringSync('931\r\n');
      File(p.join(web.path, 'commit.txt')).writeAsStringSync('abc1234\n');
      final body =
          await health(HealthRoutes(webRoot: web.path, testDb: db.rawDb));
      expect(body['build'], '931');
      expect(body['commit'], 'abc1234');
    });

    test('build and commit are null when not stamped or API-only', () async {
      final body = await health(HealthRoutes(testDb: db.rawDb));
      expect(body['build'], isNull);
      expect(body['commit'], isNull);
    });

    test('reports schema version and row counts', () async {
      db.rawDb.execute(
        "INSERT INTO players (id, name, created_at) VALUES ('a','A','x');",
      );
      final body = await health(HealthRoutes(testDb: db.rawDb));
      expect(body['schemaVersion'], MigrationRunner.currentVersion);
      expect(body['playerCount'], 1);
      expect(body['gameHistoryCount'], 0);
    });

    test('the slow sidecar check only runs when asked', () async {
      final body = await health(HealthRoutes(testDb: db.rawDb));
      expect(body.containsKey('sidecar'), isFalse);
    });
  });

  group('--sidecar-dir (P1-7)', () {
    test('an explicit folder is used before any other location', () async {
      final dir = Directory(p.join(tmp.path, 'side car'))..createSync();
      File(p.join(dir.path, 'mediapipe_sidecar.py')).writeAsStringSync('#');
      File(p.join(dir.path, 'face_landmarker.task')).writeAsStringSync('x');
      FaceLandmarksService.instance.configureSidecarDir(dir.path);
      final d = await FaceLandmarksService.instance.diagnostics();
      expect(d['sidecarFound'], isTrue);
      expect(d['sidecarPath'], p.join(dir.path, 'mediapipe_sidecar.py'));
      expect(d['taskModelFound'], isTrue);
      expect(d['sidecarDirOverride'], dir.path);
    });

    test('a folder without the script falls back instead of failing', () async {
      final empty = Directory(p.join(tmp.path, 'empty'))..createSync();
      FaceLandmarksService.instance.configureSidecarDir(empty.path);
      final d = await FaceLandmarksService.instance.diagnostics();
      expect(d['sidecarPath'],
          isNot(p.join(empty.path, 'mediapipe_sidecar.py')));
    });
  });

  group('cache headers for the web app (P1-8)', () {
    late DatabaseRegistry registry;
    late Handler handler;

    setUp(() {
      registry = DatabaseRegistry(Database(':memory:'), tmp.path);
      DatabaseRegistry.initialize(registry);
      final web = Directory(p.join(tmp.path, 'web'))..createSync();
      for (final f in [
        'index.html',
        'main.dart.js',
        'flutter_bootstrap.js',
        'main.dart.js_1.part.js',
        'version.json',
        'build_number.txt',
        'flutter_service_worker.js',
      ]) {
        File(p.join(web.path, f)).writeAsStringSync('flutter $f');
      }
      Directory(p.join(web.path, 'assets')).createSync();
      File(p.join(web.path, 'assets', 'logo.png')).writeAsBytesSync([1, 2]);
      handler = buildServerHandler(
          ServerOptions(dataDir: tmp.path, webRoot: web.path));
    });
    tearDown(() => registry.closeAll());

    Future<String?> cacheOf(String path) async {
      final r =
          await handler(Request('GET', Uri.parse('http://localhost/$path')));
      expect(r.statusCode, 200, reason: path);
      return r.headers['cache-control'];
    }

    test('index.html is never stored', () async {
      expect(await cacheOf(''), 'no-store, must-revalidate');
      expect(await cacheOf('index.html'), 'no-store, must-revalidate');
    });

    test('the SPA fallback (client-side route) is not cached', () async {
      expect(await cacheOf('some/route'), 'no-cache');
    });

    test('app code that keeps its name across builds is revalidated',
        () async {
      for (final f in [
        'main.dart.js',
        'flutter_bootstrap.js',
        'main.dart.js_1.part.js',
        'version.json',
        'build_number.txt',
      ]) {
        expect(await cacheOf(f), 'no-cache', reason: f);
      }
    });

    test('the service worker is never stored', () async {
      expect(
          await cacheOf('flutter_service_worker.js'), 'no-store, must-revalidate');
    });

    test('images get the five-minute cache of web/.htaccess', () async {
      expect(await cacheOf('assets/logo.png'),
          'public, max-age=300, must-revalidate');
    });

    test('API responses are not given static cache headers', () async {
      final r = await handler(
          Request('GET', Uri.parse('http://localhost/api/v1/settings')));
      expect(r.headers['cache-control'], isNot(contains('max-age=300')));
    });
  });
}
