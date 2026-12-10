// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_runner/src/log/log_line.dart';
import 'package:popoling_runner/src/log/log_store.dart';
import 'package:popoling_runner/src/screens/item_log_view.dart';
import 'package:popoling_runner_relay/relay_request.dart';

import 'support/relay_binary.dart';

// #47 성능 기준(기획서 §11): 항목 20개·로그 초당 1,000줄에서 UI가 멈추지 않는다.
// 숫자는 `print` 로 남긴다: `flutter test test/perf_test.dart -r expanded`
const _item = ItemRef(projectId: 'p', serviceId: 's');

String _line(int i) => '2026-12-02T10:00:00.000 out | line $i ${'x' * 60}';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('perf_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('중계: 로그 줄을 파일에 쓰고 앱에 넘기는 속도(초당 줄 수)', () async {
    const n = 100000;
    final relay = await relayBinary();
    final logFile = File('${tmp.path}/p/s.log');
    final sw = Stopwatch()..start();
    final p = await Process.start(relay, [], workingDirectory: tmp.path);
    p.stdin.writeln(RelayRequest(command: ['sh', '-c', 'seq 1 $n'], logFile: logFile.path, secrets: ['hunter2']).encode());
    await p.stdin.close();
    final lines = await p.stdout.transform(utf8.decoder).transform(const LineSplitter()).length;
    final code = await p.exitCode;
    sw.stop();
    print('[perf] 중계 $n줄: ${sw.elapsedMilliseconds}ms → 초당 ${(n * 1000 / sw.elapsedMilliseconds).round()}줄');
    expect(code, 0);
    expect(lines, n);
  }, skip: Platform.isWindows ? 'sh 가 없다' : false);

  test('로그 읽기: 끝 5,000줄을 읽고 나누는 데 걸리는 시간(화면은 1초마다 한다)', () async {
    final file = File('${tmp.path}/p/s.log')..createSync(recursive: true);
    file.writeAsStringSync([for (var i = 0; i < 20000; i++) _line(i)].join('\n'));
    final logs = LogStore(() async => tmp);
    final times = <int>[];
    for (var k = 0; k < 10; k++) {
      final sw = Stopwatch()..start();
      final raw = await logs.tail(_item);
      final parsed = [for (final l in raw) parseLogLine(l)];
      sw.stop();
      expect(parsed.length, 5000);
      times.add(sw.elapsedMicroseconds);
    }
    times.sort();
    print('[perf] tail+parse 5000줄: 중앙값 ${times[5] / 1000}ms, 최대 ${times.last / 1000}ms');
  });

  testWidgets('로그 화면: 5,000줄을 그리고, 초당 1,000줄이 늘 때 한 번 다시 그리는 시간', (tester) async {
    final projects = FakeProjectRepository.withSamples();
    final logs = LogStore(() async => tmp);
    final svc = (await tester.runAsync(() => projects.getProject('my-team-project')))!.config!.services.first;
    final item = ItemRef(projectId: 'my-team-project', serviceId: svc.id);
    final f = await tester.runAsync(() async {
      final f = await logs.fileOf(item);
      await f.parent.create(recursive: true);
      await f.writeAsString([for (var i = 0; i < 5000; i++) _line(i)].join('\n'));
      return f;
    });
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final sw = Stopwatch();
    await tester.runAsync(() async {
      sw.start();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ItemLogView(item: item, service: svc, runner: FakeOrchestrator(projects), logs: logs, launcher: FakeItemLauncher(projects))),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    sw.stop();
    print('[perf] 로그 화면 첫 표시(5000줄): ${sw.elapsedMilliseconds}ms');

    // 1초 동안 1,000줄이 쌓인 뒤 화면이 다음 읽기에서 다시 그리는 시간.
    await tester.runAsync(() async => f!.writeAsString('\n${[for (var i = 5000; i < 6000; i++) _line(i)].join('\n')}', mode: FileMode.append));
    final times = <int>[];
    for (var k = 0; k < 3; k++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1100)));
      final s = Stopwatch()..start();
      await tester.pump();
      s.stop();
      times.add(s.elapsedMilliseconds);
    }
    print('[perf] 1초마다 다시 그리기(pump): ${times.join('ms, ')}ms');
    await tester.pumpWidget(const SizedBox());
  });
}
