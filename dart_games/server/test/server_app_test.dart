import 'dart:io';

import 'package:dart_games_server/database/database.dart';
import 'package:dart_games_server/database/database_registry.dart';
import 'package:dart_games_server/server_app.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// Tests for the assembled handler in lib/server_app.dart - the same one
/// bin/server.dart serves, so these cover what the kiosk actually exposes.
void main() {
  late Database defaultDb;
  late DatabaseRegistry registry;
  late Directory tempDir;

  setUp(() {
    defaultDb = Database(':memory:');
    tempDir = Directory.systemTemp.createTempSync('server_app_test_');
    registry = DatabaseRegistry(defaultDb, tempDir.path);
    DatabaseRegistry.initialize(registry);
  });

  tearDown(() {
    registry.closeAll();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<Response> post(Handler h, String path,
          [Map<String, String>? headers]) =>
      Future.value(h(Request('POST', Uri.parse('http://localhost$path'),
          headers: headers)));

  group('test routes (P0-1)', () {
    test('are NOT mounted by default - the kiosk configuration', () async {
      final h = buildServerHandler(ServerOptions(dataDir: tempDir.path));
      final r = await post(h, '/api/v1/test/reset');
      expect(r.statusCode, 404);
    });

    test('are not mounted by default when serving the web app either',
        () async {
      final web = Directory('${tempDir.path}/web')..createSync();
      File('${web.path}/index.html').writeAsStringSync('<html>flutter</html>');
      final h = buildServerHandler(
          ServerOptions(dataDir: tempDir.path, webRoot: web.path));
      final r = await post(h, '/api/v1/test/reset');
      expect(r.statusCode, 404);
    });

    test('--enable-test-routes mounts them; a session reset works', () async {
      final h = buildServerHandler(
          ServerOptions(dataDir: tempDir.path, enableTestRoutes: true));
      final r =
          await post(h, '/api/v1/test/reset', {'x-db-session': 'session-1'});
      expect(r.statusCode, 200);
    });

    test('--enable-test-routes alone still refuses the default database',
        () async {
      final h = buildServerHandler(
          ServerOptions(dataDir: tempDir.path, enableTestRoutes: true));
      final r = await post(h, '/api/v1/test/reset');
      expect(r.statusCode, 403);
    });

    test('--allow-default-db-reset permits a session-less reset', () async {
      final h = buildServerHandler(ServerOptions(
          dataDir: tempDir.path,
          enableTestRoutes: true,
          allowDefaultDbReset: true));
      final r = await post(h, '/api/v1/test/reset');
      expect(r.statusCode, 200);
    });
  });
}
