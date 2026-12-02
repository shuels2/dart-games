import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../database/database_registry.dart';
import '../database/migration.dart';
import '../services/face_landmarks_service.dart';

/// GET /api/v1/health
///
/// Always: `status`, `timestamp`.
///
/// Also, for the kiosk updater's post-update check (see
/// docs/deployment/kiosk-upgrade-hardening-plan.md, P1-5):
///   `build`, `commit`  - stamped into the web root by the updater
///                        (`build_number.txt`, `commit.txt`), so the
///                        updater can tell the NEW build is being served;
///   `schemaVersion`, `supportedSchemaVersion`;
///   `playerCount`, `gameHistoryCount` - so it can tell the data survived.
///
/// `?sidecar=1` adds a `sidecar` block (Python / MediaPipe / script / model
/// found). It is opt-in because it starts Python and takes seconds.
class HealthRoutes {
  /// The served web build, or null when running API-only.
  final String? webRoot;

  /// Injected database for tests; production uses the registry.
  final sqlite3.Database? _testDb;

  HealthRoutes({this.webRoot, sqlite3.Database? testDb}) : _testDb = testDb;

  sqlite3.Database get _db => _testDb ?? DatabaseRegistry.current;

  Router get router {
    final router = Router();
    router.get('/', _health);
    return router;
  }

  Future<Response> _health(Request request) async {
    final body = <String, dynamic>{
      'status': 'ok',
      'timestamp': DateTime.now().toUtc().toIso8601String(),
      'build': _stamp('build_number.txt'),
      'commit': _stamp('commit.txt'),
      'supportedSchemaVersion': MigrationRunner.currentVersion,
      'schemaVersion': _scalar('SELECT version FROM schema_version;'),
      'playerCount': _scalar('SELECT COUNT(*) FROM players;'),
      'gameHistoryCount': _scalar('SELECT COUNT(*) FROM game_history;'),
    };
    if (request.url.queryParameters['sidecar'] == '1') {
      final d = await FaceLandmarksService.instance.diagnostics();
      body['sidecar'] = {
        'pythonFound': d['pythonFound'],
        'sidecarFound': d['sidecarFound'],
        'mediapipeOk': d['mediapipeOk'],
        'taskModelFound': d['taskModelFound'],
        'sidecarPath': d['sidecarPath'],
      };
    }
    return Response.ok(
      jsonEncode(body),
      headers: {
        'content-type': 'application/json',
        'cache-control': 'no-store',
      },
    );
  }

  /// First line of a stamp file in the web root, or null.
  String? _stamp(String name) {
    final root = webRoot;
    if (root == null) return null;
    final f = File(p.join(root, name));
    if (!f.existsSync()) return null;
    final lines = f.readAsLinesSync();
    return lines.isEmpty ? null : lines.first.trim();
  }

  int? _scalar(String sql) {
    try {
      final rows = _db.select(sql);
      if (rows.isEmpty) return null;
      final v = rows.first.values.first;
      return v is int ? v : int.tryParse('$v');
    } catch (_) {
      return null;
    }
  }
}
