// Harness shim for `net session`: the kiosk scripts check for
// administrator rights with it, and the harness runs unelevated. Compiled
// to <cache>\shims\net.exe, which is put first on PATH ONLY for harness
// runs. It must be an .exe: a batch file run from a batch file without
// `call` ends the caller, so a net.cmd shim silently stopped the updater.
import 'dart:io';

void main(List<String> args) => exit(0);
