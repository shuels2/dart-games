// Stand-in for WinSW (dart-games-service.exe) used by the kiosk harness.
//
// Behaves like WinSW in the ways the kiosk scripts depend on:
//   start  - reads dart-games-service.xml from ITS OWN folder on every
//            start (as WinSW does - that is what makes rewriting
//            <executable> enough), and launches <executable> with
//            <arguments> in <workingdirectory>.
//   stop   - stops the process tree it started.
//   status - prints Started/Stopped.
// The XML is read as latin1: install writes it in the ANSI code page and
// a password may contain non-ASCII bytes.
//
// Build: dart compile exe fake_winsw.dart -o fake_winsw.exe
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final dir = File(Platform.resolvedExecutable).parent.path;
  final pidFile = File('$dir${Platform.pathSeparator}fake_service.pid');
  final verb = args.isEmpty ? '' : args.first;

  switch (verb) {
    case 'stop':
      if (pidFile.existsSync()) {
        final pid = pidFile.readAsStringSync().trim();
        await Process.run('taskkill', ['/PID', pid, '/T', '/F']);
        pidFile.deleteSync();
        stdout.writeln('fake-winsw: stopped pid $pid');
      } else {
        stdout.writeln('fake-winsw: not running');
      }
      return;
    case 'status':
      stdout.writeln(pidFile.existsSync() ? 'Started' : 'Stopped');
      return;
    case 'start':
      if (pidFile.existsSync()) {
        stdout.writeln('fake-winsw: already running');
        return;
      }
      final xml = File('$dir${Platform.pathSeparator}dart-games-service.xml')
          .readAsStringSync(encoding: latin1);
      String tag(String t) =>
          _unescape(RegExp('<$t>([^<]*)</$t>').firstMatch(xml)!.group(1)!);
      final exe = tag('executable');
      final argv = RegExp(r'"([^"]*)"|(\S+)')
          .allMatches(tag('arguments'))
          .map((m) => m.group(1) ?? m.group(2)!)
          .toList();
      if (!File(exe).existsSync()) {
        stderr.writeln('fake-winsw: executable not found: $exe');
        exit(1);
      }
      final p = await Process.start(exe, argv,
          workingDirectory: tag('workingdirectory'),
          mode: ProcessStartMode.detached);
      pidFile.writeAsStringSync('${p.pid}');
      stdout.writeln('fake-winsw: started $exe');
      return;
    case 'install':
    case 'uninstall':
      stdout.writeln('fake-winsw: $verb (no-op)');
      return;
    default:
      stderr.writeln('fake-winsw: unknown verb "$verb"');
      exit(1);
  }
}

String _unescape(String s) => s
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&');
