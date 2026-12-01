// test/meta/kiosk_scripts_lint_test.dart
//
// Guards for the kiosk deploy scripts (install / update / rollback). The
// kiosk is upgraded rarely, by someone who is not a developer, from a
// machine whose git settings nobody can check - so the rules that keep an
// upgrade safe have to be enforced here rather than remembered.
//
// See docs/deployment/kiosk-upgrade-hardening-plan.md (P0-3, P1-1, P1-4,
// P2-1, P2-4) for the reasoning behind each rule.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `git ls-files --eol` for the given pathspecs, or null when git is not
/// available (e.g. a source tarball) - the line-ending rules are then
/// unverifiable and the test is skipped rather than failed.
List<String>? _gitEol(List<String> pathspecs) {
  try {
    final r = Process.runSync('git', ['ls-files', '--eol', ...pathspecs]);
    if (r.exitCode != 0) return null;
    return (r.stdout as String)
        .split('\n')
        .map((l) => l.trimRight())
        .where((l) => l.isNotEmpty)
        .toList();
  } on ProcessException {
    return null;
  }
}

void main() {
  group('script line endings (P0-3)', () {
    final lines = _gitEol(['*.bat', '*.cmd', '*.ps1', '*.psm1', '*.sh']);

    test('every script has a pinned line ending, except update_service.bat',
        () {
      if (lines == null) {
        markTestSkipped('git not available');
        return;
      }
      expect(lines, isNotEmpty);
      final problems = <String>[];
      for (final line in lines) {
        // Format: i/<eol> w/<eol> attr/<attrs> \t<path>
        final tab = line.indexOf('\t');
        final path = line.substring(tab + 1);
        final attr = RegExp(r'attr/(\S*(?: \S+)*)\s*$')
            .firstMatch(line.substring(0, tab))
            ?.group(1)
            ?.trim();
        final index = line.split(RegExp(r'\s+')).first;
        final name = path.split('/').last;

        if (name == 'update_service.bat') {
          // The FROZEN bridge file must carry NO attributes, so git writes
          // it on the kiosk exactly as it did before the pull, whatever
          // core.autocrlf is set to. It must also be LF-only in the index
          // so git's text auto-detection treats old and new versions alike.
          if (attr != null && attr.isNotEmpty) {
            problems.add('$path: must have no attributes, has "$attr" '
                '(see the EXCEPTION block in .gitattributes)');
          }
          if (index != 'i/lf') {
            problems.add('$path: must be LF-only in the index, is $index');
          }
          continue;
        }
        final want = name.endsWith('.sh') ? 'text eol=lf' : 'text eol=crlf';
        if (attr != want) {
          problems.add('$path: attributes "$attr", expected "$want"');
        }
        if (index != 'i/lf') {
          problems.add('$path: index has $index line endings, expected '
              'i/lf (run `git add --renormalize .`)');
        }
      }
      expect(problems, isEmpty, reason: problems.join('\n'));
    });
  });

  group('update_service.bat bridge (P1-1)', () {
    // The kiosk's OLD update_service.bat (build 918, commit e4fde55) runs
    // `git pull`, which replaces the file; cmd.exe then keeps reading the
    // NEW file at the same byte offset. That only works while the new
    // file's first 145 lines are byte-identical to the old file's. This is
    // the git blob hash of those 145 lines with LF endings (as stored in
    // git), so it holds on any machine and any core.autocrlf.
    const frozenLines = 145;
    const frozenGitHash = '577f7ea8a2d24bbf3f769888a6fdc167d3d1ef2a';

    List<String> lfLines() => File('update_service.bat')
        .readAsStringSync()
        .replaceAll('\r\n', '\n')
        .split('\n');

    test('the FROZEN prefix is byte-identical to build 918', () {
      final prefix = '${lfLines().take(frozenLines).join('\n')}\n';
      final tmp = File(
          '${Directory.systemTemp.path}/frozen_prefix_${DateTime.now().microsecondsSinceEpoch}.bat')
        ..writeAsStringSync(prefix);
      try {
        final ProcessResult h;
        try {
          h = Process.runSync('git', ['hash-object', tmp.path]);
        } on ProcessException {
          markTestSkipped('git not available');
          return;
        }
        expect((h.stdout as String).trim(), frozenGitHash,
            reason: 'never edit update_service.bat above the FROZEN marker - '
                'a kiosk running the old updater would resume mid-line');
      } finally {
        tmp.deleteSync();
      }
    });

    test('the FROZEN marker follows the prefix', () {
      final lines = lfLines();
      expect(lines.length, greaterThan(frozenLines + 3));
      expect(lines[frozenLines - 3], startsWith('git pull --ff-only'),
          reason: 'line 143 is the git pull that replaces the file');
      expect(lines.skip(frozenLines).take(4).join('\n'), contains('FROZEN'));
    });

    test('nothing after the prefix uses goto or call :label', () {
      // Labels are what LF-only batch files break, and this part runs with
      // whatever line endings the kiosk's git produced. :hold itself is
      // defined here (the frozen part calls it) - that is allowed.
      final tail = lfLines().skip(frozenLines).where((l) {
        final t = l.trimLeft().toLowerCase();
        return !t.startsWith('rem') && !t.startsWith('::');
      });
      final bad = tail.where((l) {
        final t = l.toLowerCase();
        return RegExp(r'\bgoto\b').hasMatch(t) || t.contains('call :');
      }).toList();
      expect(bad, isEmpty, reason: bad.join('\n'));
    });
  });

  group('backups are never deleted by git (P2-1)', () {
    test('no script runs `git clean`', () {
      // backups\ and server\data\ are gitignored folders inside the repo;
      // `git clean -x` would delete the kiosk's data AND its backups.
      final hits = <String>[];
      for (final f in Directory('.').listSync(recursive: true)) {
        if (f is! File) continue;
        final path = f.path.replaceAll(r'\', '/');
        if (path.contains('/build/') ||
            path.contains('/.dart_tool/') ||
            path.contains('/node_modules/')) {
          continue;
        }
        if (!RegExp(r'\.(bat|cmd|ps1|psm1|sh)$').hasMatch(path)) continue;
        final text = f.readAsStringSync();
        for (final line in text.split('\n')) {
          final t = line.trimLeft().toLowerCase();
          if (t.startsWith('rem') || t.startsWith('#') || t.startsWith('::')) {
            continue;
          }
          if (RegExp(r'git(\.exe)?\s+(-c\s+\S+\s+)*clean\b').hasMatch(t)) {
            hits.add('$path: ${line.trim()}');
          }
        }
      }
      expect(hits, isEmpty, reason: hits.join('\n'));
    });
  });

  group('Flutter version has one source of truth (P1-4)', () {
    test(r'$Required in check_flutter_version.ps1 matches pubspec.yaml', () {
      final ps1 = File('check_flutter_version.ps1').readAsStringSync();
      final required =
          RegExp(r"\$Required\s*=\s*'([0-9.]+)'").firstMatch(ps1)?.group(1);
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final floor = RegExp(r'flutter:\s*"?>=([0-9.]+)"?')
          .firstMatch(pubspec)
          ?.group(1);
      expect(required, isNotNull, reason: r'no $Required in the .ps1');
      expect(floor, isNotNull,
          reason: 'pubspec.yaml environment: needs flutter: ">=x.y.z"');
      expect(required, equals(floor),
          reason: 'The kiosk installs exactly $required but pubspec.yaml '
              'asks for >=$floor. Change both together.');
    });
  });
}
