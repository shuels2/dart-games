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
