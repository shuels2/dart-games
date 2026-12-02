import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf_io.dart' as shelf_io;

import 'package:dart_games_server/database/database.dart';
import 'package:dart_games_server/database/database_info.dart';
import 'package:dart_games_server/database/migration.dart';
import 'package:dart_games_server/services/face_landmarks_service.dart';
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
    )
    ..addOption(
      'sidecar-dir',
      help: 'Folder holding mediapipe_sidecar.py and face_landmarker.task. '
          'Checked first; the kiosk service passes server/python.',
    )
    ..addOption(
      'print-db-info',
      valueHelp: 'db-file',
      help: 'Print JSON facts about a database file (schema version, '
          'integrity, row counts) and exit. Opens it read-only and runs no '
          'migration. Used by the kiosk backup and rollback scripts.',
    );

  final ArgResults results;
  try {
    results = parser.parse(args);
  } on FormatException catch (e) {
    stderr.writeln('ERROR: ${e.message}');
    stderr.writeln(parser.usage);
    exit(64);
  }

  final infoPath = results['print-db-info'] as String?;
  if (infoPath != null) {
    final info = readDatabaseInfo(infoPath);
    print(const JsonEncoder.withIndent('  ').convert(info));
    exit(info.containsKey('error') ? 2 : 0);
  }

  final port = int.parse(results['port'] as String);
  final dataDir = results['data-dir'] as String;
  final dbPath = (results['db-path'] as String?) ?? '$dataDir/dart_games.db';
  final webRoot = results['web-root'] as String?;

  // Ensure data directories exist.
  Directory(dataDir).createSync(recursive: true);
  Directory('$dataDir/music').createSync(recursive: true);
  Directory('$dataDir/photos').createSync(recursive: true);

  final sidecarDir = results['sidecar-dir'] as String?;
  if (sidecarDir != null) {
    FaceLandmarksService.instance.configureSidecarDir(p.absolute(sidecarDir));
    print('Face-landmarks sidecar folder: ${p.absolute(sidecarDir)}');
  }

  // Initialize database and registry.
  final Database database;
  try {
    database = Database(dbPath);
  } on SchemaTooNewException catch (e) {
    // Exit non-zero so the kiosk service shows as failed and the updater's
    // health check rolls back, instead of running an old program on data
    // it does not understand.
    stderr.writeln('');
    stderr.writeln('*** REFUSING TO START ***');
    stderr.writeln(e.toString());
    exit(3);
  }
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
