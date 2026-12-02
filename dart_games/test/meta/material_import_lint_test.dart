// test/meta/material_import_lint_test.dart
//
// The app moved from `package:flutter/material.dart` (deprecated after
// Flutter 3.47) to the standalone `package:material_ui/material_ui.dart`.
// New code is mostly written by copying existing code or by following the
// docs and the game.build skill - so a stale import anywhere (a doc code
// sample, a skill phase, one test) would quietly reintroduce it into every
// new game. This lint fails on the old import in code, docs and both skill
// copies.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _old = 'package:flutter/material.dart';

void main() {
  test('no file imports package:flutter/material.dart', () {
    final roots = [
      'lib',
      'test',
      'integration_test',
      'test_driver',
      'docs',
      'skills',
      '.claude/skills',
    ];
    final hits = <String>[];
    for (final root in roots) {
      final dir = Directory(root);
      if (!dir.existsSync()) continue;
      for (final f in dir.listSync(recursive: true)) {
        if (f is! File) continue;
        final path = f.path.replaceAll(r'\', '/');
        if (!path.endsWith('.dart') && !path.endsWith('.md')) continue;
        // This file names the old import on purpose.
        if (path.endsWith('material_import_lint_test.dart')) continue;
        final lines = f.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          if (lines[i].contains("import '$_old'") ||
              lines[i].contains('import "$_old"')) {
            hits.add('$path:${i + 1}');
          }
        }
      }
    }
    expect(hits, isEmpty,
        reason: 'Use package:material_ui/material_ui.dart instead:\n'
            '${hits.join('\n')}');
  });
}
