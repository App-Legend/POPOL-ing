// ignore_for_file: avoid_print

@TestOn('!windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_runner/src/log/log_store.dart';
import 'package:popoling_runner/src/orchestrator/runner_orchestrator.dart';
import 'package:popoling_runner/src/process/posix_process_launcher.dart';
import 'package:popoling_runner/src/runtime/runtime_store.dart';
import 'package:popoling_runner/src/usage/usage_tracker.dart';

import 'support/relay_binary.dart';

// #47: 실제 프로세스 항목 20개를 한꺼번에 켜고(합쳐 초당 약 1,000줄 로그) 걸리는 시간을 print 로 남긴다.
void main() {
  test('항목 20개 전체 실행·사용량 재기·전체 종료 시간', () async {
    final relay = await relayBinary();
    final tmp = Directory.systemTemp.createTempSync('perf_items').resolveSymbolicLinksSync();
    addTearDown(() => Directory(tmp).deleteSync(recursive: true));
    // 항목마다 준비 신호 한 줄 뒤 0.1초에 5줄씩(초당 50줄) 낸다 → 20개 합쳐 초당 1,000줄.
    const script = 'echo ready; while true; do for i in 1 2 3 4 5; do echo "tick \$i xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"; done; sleep 0.1; done';
    final project = Project(
      id: 'perf',
      name: 'perf',
      folderPath: tmp,
      registeredAt: DateTime(2026, 12, 2),
      config: ProjectConfig(services: [
        for (var i = 0; i < 20; i++)
          ProcessService(id: 's$i', command: ['sh', '-c', script], ready: const LogReady(pattern: 'ready', timeout: Duration(seconds: 20))),
      ]),
    );
    final repo = FakeProjectRepository(projects: [project]);
    final launcher = FakeItemLauncher(repo);
    final ports = FakePortProbe();
    final http = FakeHttpProbe();
    final runtime = FakeRuntimeQuery();
    final o = RunnerOrchestrator(
      projects: () => repo,
      launcher: () => launcher,
      ports: () => ports,
      http: () => http,
      runtime: () => runtime,
      processes: PosixProcessLauncher(relay: relay, searchPath: () async => '/usr/bin:/bin'),
      logs: LogStore(() async => Directory('$tmp/logs')..createSync()),
      store: RuntimeStore(() async => File('$tmp/runtime.json')),
    );
    addTearDown(() => o.stopEverything());

    final usage = UsageTracker(
      events: o.events,
      processes: () => o.liveProcesses,
      compose: () => const [],
      readCompose: (_) async => {},
      totalMemory: () async => 16 * 1024 * 1024 * 1024,
    );
    addTearDown(usage.dispose);

    final sw = Stopwatch()..start();
    final summary = await o.runAll('perf');
    sw.stop();
    final ok = summary.items.where((r) => r.outcome == ItemOutcome.ok).length;
    print('[perf] 항목 20개 전체 실행: ${sw.elapsedMilliseconds}ms, 실행 중 $ok개');

    // 로그가 쏟아지는 동안 앱 쪽(출력을 받아 처리하는 쪽)이 쓰는 CPU: 5초 동안의 CPU 시간 차이
    Future<double> cpuSeconds() async {
      final r = await Process.run('ps', ['-o', 'time=', '-p', '$pid']);
      final t = (r.stdout as String).trim().split(':'); // 분:초.소수
      return int.parse(t[0]) * 60 + double.parse(t[1]);
    }
    final c0 = await cpuSeconds();
    await Future<void>.delayed(const Duration(seconds: 5));
    final c1 = await cpuSeconds();
    print('[perf] 출력 받기만(로그 화면 없음) 5초간 CPU: ${((c1 - c0) / 5 * 100).toStringAsFixed(1)}% (코어 하나 기준)');

    // 로그가 쏟아지는 동안 사용량 재기(2초 주기의 한 번)
    await Future<void>.delayed(const Duration(seconds: 2));
    final ticks = <int>[];
    for (var k = 0; k < 5; k++) {
      final t = Stopwatch()..start();
      await usage.tick();
      t.stop();
      ticks.add(t.elapsedMilliseconds);
    }
    print('[perf] 사용량 한 번 재기(프로세스 20개): ${ticks.join('ms, ')}ms');

    // 로그 파일이 실제로 초당 약 1,000줄 쌓이는지
    final logs = LogStore(() async => Directory('$tmp/logs'));
    final before = [for (var i = 0; i < 20; i++) (await logs.tail(ItemRef(projectId: 'perf', serviceId: 's$i'), lines: 100000)).length].reduce((a, b) => a + b);
    await Future<void>.delayed(const Duration(seconds: 2));
    final after = [for (var i = 0; i < 20; i++) (await logs.tail(ItemRef(projectId: 'perf', serviceId: 's$i'), lines: 100000)).length].reduce((a, b) => a + b);
    print('[perf] 2초 동안 늘어난 로그: ${after - before}줄 (초당 ${(after - before) ~/ 2}줄)');

    final sw2 = Stopwatch()..start();
    final stopped = await o.stopAll('perf');
    sw2.stop();
    print('[perf] 전체 종료: ${sw2.elapsedMilliseconds}ms, 결과 ${stopped.items.length}개');
    expect(ok, 20);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
