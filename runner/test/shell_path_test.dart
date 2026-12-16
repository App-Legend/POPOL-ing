@TestOn('!windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_runner/src/process/posix_process_launcher.dart';
import 'package:popoling_runner/src/process/process_launcher.dart';

import 'support/relay_binary.dart';

void main() {
  late String relay;
  setUpAll(() async => relay = await relayBinary());
  test('실행기는 받아온 PATH 로 명령을 찾고, 항목에 적은 PATH 가 있으면 그걸 쓴다', () async {
    final dir = Directory.systemTemp.createTempSync('popoling_bin_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tool = File('${dir.path}/popoling-hello')..writeAsStringSync('#!/bin/sh\necho hello from tool\n');
    Process.runSync('chmod', ['+x', tool.path]);

    final launcher = PosixProcessLauncher(relay: relay, searchPath: () async => '${dir.path}:/usr/bin:/bin');
    final log = LogTarget(File('${dir.path}/s.log'));
    final found = await launcher.start(['popoling-hello'], workingDirectory: dir.path, log: log);
    expect((await found.output.toList()).map((l) => l.text), ['hello from tool']);

    final overridden =
        await launcher.start(['popoling-hello'], workingDirectory: dir.path, environment: {'PATH': '/usr/bin:/bin'}, log: log);
    await overridden.output.drain<void>();
    expect(await overridden.exitCode, 127);
  });
}
