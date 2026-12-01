import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf_io.dart' as shelf_io;

import 'package:dart_games_server/database/database.dart';
import 'package:dart_games_server/database/database_registry.dart';
import 'package:dart_games_server/server_app.dart';

void main(List<String> args) async {
  final parser = ArgParser()
    ..addOption('port', abbr: 'p', defaultsTo: '8080')
    ..addOption('data-dir', abbr: 'd', defaultsTo: 'data')
    ..addOption('db-path')
    ..addOption(
      'web-root',
      help: 'Serve the Flutter web build from this directory '
          '(e.g. ../build/web). Omit to run API-only.',
    )
    ..addFlag(
      'enable-test-routes',
      negatable: false,
      help: 'Mount /api/v1/test (wipes data). UI test runners ONLY - never '
          'on the kiosk.',
    )
    ..addFlag(
      'allow-default-db-reset',
      negatable: false,
      help: 'Let /api/v1/test/reset wipe the default database (requests '
          'without X-DB-Session). Needs --enable-test-routes.',
    );

  final results = parser.parse(args);
  final port = int.parse(results['port'] as String);
  final dataDir = results['data-dir'] as String;
  final dbPath = (results['db-path'] as String?) ?? '$dataDir/dart_games.db';
  final webRoot = results['web-root'] as String?;

  // Ensure data directories exist.
  Directory(dataDir).createSync(recursive: true);
  Directory('$dataDir/music').createSync(recursive: true);
  Directory('$dataDir/photos').createSync(recursive: true);

  // Initialize database and registry.
  final database = Database(dbPath);
  final registry = DatabaseRegistry(database, dataDir);
  DatabaseRegistry.initialize(registry);
  print('Database initialized at $dbPath');

  if (webRoot != null) {
    final absWebRoot = p.absolute(webRoot);
    if (!Directory(absWebRoot).existsSync()) {
      print('ERROR: --web-root directory does not exist: $absWebRoot');
      exit(1);
    }
    final indexPath = p.join(absWebRoot, 'index.html');
    if (!File(indexPath).existsSync()) {
      print('ERROR: --web-root has no index.html: $indexPath');
      exit(1);
    }
    print('Serving Flutter web build from $absWebRoot');
  }

  final enableTestRoutes = results['enable-test-routes'] as bool;
  if (enableTestRoutes) {
    print('WARNING: test routes are ON (/api/v1/test/reset can wipe data). '
        'Never pass --enable-test-routes outside the UI test runners.');
  }

  final handler = buildServerHandler(ServerOptions(
    dataDir: dataDir,
    webRoot: webRoot,
    enableTestRoutes: enableTestRoutes,
    allowDefaultDbReset: results['allow-default-db-reset'] as bool,
  ));

  // Start server.
  final server = await shelf_io.serve(handler, InternetAddress.anyIPv4, port);
  print('Server running on http://${server.address.host}:${server.port}');

  // Handle shutdown.
  ProcessSignal.sigint.watch().listen((_) {
    print('\nShutting down...');
    registry.closeAll();
    server.close();
    exit(0);
  });
}
