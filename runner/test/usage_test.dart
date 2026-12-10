import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_runner/src/orchestrator/runner_orchestrator.dart';
import 'package:popoling_runner/src/process/posix_process_launcher.dart';
import 'package:popoling_runner/src/process/process_launcher.dart';
import 'package:popoling_runner/src/screens/usage_panel.dart';
import 'package:popoling_runner/src/usage/compose_usage.dart';
import 'package:popoling_runner/src/usage/usage_tracker.dart';

/// 사용량만 정해 둔 프로세스.
class _Proc implements RunningProcess {
  GroupUsage? now;

  @override
  Future<GroupUsage?> usage() async => now;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _web = ItemRef(projectId: 'p', serviceId: 'web');
const _api = ItemRef(projectId: 'p', serviceId: 'api');
const _db = ItemRef(projectId: 'p', serviceId: 'db');
const _webService = ProcessService(id: 'web', command: ['npm', 'start']);

void main() {
  group('ps 읽기', () {
    test('누적 CPU 시간 형식', () {
      expect(parsePsTime('0:01.50'), const Duration(milliseconds: 1500));
      expect(parsePsTime('1:02:03.00'), const Duration(hours: 1, minutes: 2, seconds: 3));
      expect(parsePsTime('2-01:00:00'), const Duration(days: 2, hours: 1));
      expect(parsePsTime('abc'), isNull);
    });

    test('그룹 줄만 더하고, 없으면 null', () {
      const out = ' 100  0:01.00  1024\n 100  0:00.50  2048\n 200  9:00.00  4096\n';
      expect(parsePsUsage(out, 100), (cpu: const Duration(milliseconds: 1500), memory: 3072 * 1024));
      expect(parsePsUsage(out, 300), isNull);
    });

    test('지금 테스트 프로세스의 그룹을 실제로 잰다', () async {
      final r = await Process.run('ps', ['-o', 'pgid=', '-p', '$pid']);
      final usage = await posixGroupUsage(int.parse((r.stdout as String).trim()));
      expect(usage!.memory, greaterThan(0));
      expect(await posixTotalMemory(), greaterThan(0));
    }, skip: Platform.isWindows);
  });

  group('docker stats 읽기', () {
    test('크기 단위', () {
      expect(parseDockerSize('1.5KiB'), 1536);
      expect(parseDockerSize('2MB'), 2000000);
      expect(parseDockerSize('0B'), 0);
      expect(parseDockerSize('?'), isNull);
    });

    test('서비스 이름별로 더하고 모르는 컨테이너는 뺀다', () {
      const out = 'a1\t50.00%\t100MiB / 2GiB\nb2\t25.00%\t50MiB / 2GiB\nzz\t99%\t1GiB / 2GiB\n';
      expect(parseDockerStats(out, {'a1': 'db', 'b2': 'db'}), {'db': (cpu: 0.75, memory: 150 * 1024 * 1024)});
    });
  });

  group('UsageTracker', () {
    late DateTime clock;
    late StreamController<RunEvent> events;
    late List<LiveProcess> live;
    late List<({ItemRef item, int pid})> outside;
    late Map<int, GroupUsage> outsideNow;
    late List<({ItemRef item, ComposeService service})> compose;
    late Map<String, ContainerUsage> containers;
    late UsageTracker tracker;

    setUp(() {
      clock = DateTime(2026, 12, 1, 10);
      events = StreamController<RunEvent>.broadcast();
      live = [];
      outside = [];
      outsideNow = {};
      compose = [];
      containers = {};
      tracker = UsageTracker(
        events: events.stream,
        processes: () => live,
        outside: () => outside,
        outsideUsage: (pid) async => outsideNow[pid],
        compose: () => compose,
        readCompose: (_) async => containers,
        totalMemory: () async => 16 * 1024 * 1024 * 1024,
        cores: 4,
        now: () => clock,
      );
    });
    tearDown(() {
      tracker.dispose();
      events.close();
    });

    test('누적 CPU 시간 차이를 지난 시간·코어 수로 나눠 컴퓨터 전체 중 몫을 낸다', () async {
      final web = _Proc()..now = (cpu: const Duration(seconds: 10), memory: 100);
      live.add((item: _web, service: _webService, process: web));
      await tracker.tick();
      expect(tracker.itemsOf('p')[_web.serviceId]!.cpu, 0, reason: '처음 잴 때는 비교할 값이 없다');

      clock = clock.add(const Duration(seconds: 2));
      web.now = (cpu: const Duration(seconds: 12), memory: 200); // 2초 동안 2초 = 코어 하나 꽉 = 4코어 중 25%
      await tracker.tick();
      expect(tracker.itemsOf('p')[_web.serviceId], (cpu: 0.25, memory: 200));
      expect(tracker.memoryTotal, 16 * 1024 * 1024 * 1024);
      expect(tracker.historyOf('p').last.cpu, 0.25);
    });

    test('터미널에서 켠 항목도 그 PID 그룹을 재고 터미널 표시를 단다', () async {
      outside.add((item: _web, pid: 42));
      outsideNow[42] = (cpu: const Duration(seconds: 10), memory: 300);
      await tracker.tick();
      clock = clock.add(const Duration(seconds: 2));
      outsideNow[42] = (cpu: const Duration(seconds: 12), memory: 300);
      await tracker.tick();
      expect(tracker.itemsOf('p')[_web.serviceId], (cpu: 0.25, memory: 300));
      expect(tracker.isOutside(_web), isTrue);

      outside.add((item: _api, pid: 42)); // 두 항목이 같은 PID 를 찾아도
      await tracker.tick();
      expect(tracker.itemsOf('p').keys, [_web.serviceId], reason: '한 번만 센다');
      outside.removeLast();

      outside.clear(); // 터미널에서 껐다
      await tracker.tick();
      expect(tracker.itemsOf('p'), isEmpty);
      expect(tracker.isOutside(_web), isFalse);
    });

    test('Compose 항목은 적은 서비스만, 파일 전체 항목은 나머지 컨테이너를 더한다', () async {
      compose.addAll([
        (item: _db, service: const ComposeService(id: 'db', file: 'compose.yml', services: ['db'])),
        (item: _api, service: const ComposeService(id: 'api', file: 'compose.yml')),
      ]);
      containers = {'db': (cpu: 0.4, memory: 10), 'api': (cpu: 0.8, memory: 20), 'worker': (cpu: 0.4, memory: 5)};
      await tracker.tick();
      expect(tracker.itemsOf('p')['db'], (cpu: 0.1, memory: 10));
      expect(tracker.itemsOf('p')['api']!.cpu, closeTo(0.3, 1e-9));
      expect(tracker.itemsOf('p')['api']!.memory, 25);
    });

    test('다 꺼지면 지금 사용량은 비고 흐름에 0 점 하나를 찍는다 (AT-34)', () async {
      live.add((item: _web, service: _webService, process: _Proc()..now = (cpu: Duration.zero, memory: 100)));
      await tracker.tick();
      live.clear();
      clock = clock.add(const Duration(seconds: 2));
      await tracker.tick();
      await tracker.tick();
      expect(tracker.itemsOf('p'), isEmpty);
      expect([for (final p in tracker.historyOf('p')) p.memory], [100, 0]);
    });

    test('30분이 지난 점은 지운다', () async {
      live.add((item: _web, service: _webService, process: _Proc()..now = (cpu: Duration.zero, memory: 1)));
      await tracker.tick();
      clock = clock.add(const Duration(minutes: 31));
      await tracker.tick();
      expect(tracker.historyOf('p'), hasLength(1));
    });

    testWidgets('패널: 전체 합계, 프로젝트별 묶음(지금 보는 프로젝트가 먼저)·항목별 많이 쓰는 순·원격은 재지 않아요', (tester) async {
      const other = ItemRef(projectId: 'q', serviceId: 'worker');
      final web = _Proc()..now = (cpu: Duration.zero, memory: 300 * 1024 * 1024);
      final api = _Proc()..now = (cpu: Duration.zero, memory: 100 * 1024 * 1024);
      final worker = _Proc()..now = (cpu: Duration.zero, memory: 100 * 1024 * 1024);
      live.addAll([
        (item: _web, service: _webService, process: web),
        (item: _api, service: _webService, process: api),
        (item: other, service: _webService, process: worker),
      ]);
      await tester.runAsync(tracker.tick);
      clock = clock.add(const Duration(seconds: 2));
      web.now = (cpu: const Duration(seconds: 1), memory: 300 * 1024 * 1024);
      api.now = (cpu: const Duration(seconds: 2), memory: 100 * 1024 * 1024);
      worker.now = (cpu: const Duration(seconds: 5), memory: 100 * 1024 * 1024); // 다른 프로젝트가 더 많이 써도 지금 보는 프로젝트가 위
      await tester.runAsync(tracker.tick);

      Project project(String id, String name, List<ServiceConfig> services) =>
          Project(id: id, name: name, folderPath: '/$id', registeredAt: DateTime(2026, 12, 1), config: ProjectConfig(services: services));
      final projects = FakeProjectRepository(projects: [
        project('p', '내 프로젝트', const [_webService, RemoteService(id: 'prod', ready: HttpReady(url: 'https://example.com'))]),
        project('q', '다른 프로젝트', const [ProcessService(id: 'worker', command: ['node', 'w.js'])]),
      ]);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: UsagePanel(usage: tracker, projects: projects, current: 'p'))));
      await tester.pumpAndSettle();
      expect(find.text('포폴링 사용량'), findsOneWidget);
      expect(find.text('CPU 100%', findRichText: true), findsOneWidget); // (1+2+5)초 / (2초 × 4코어)
      expect(find.text('메모리 500MB', findRichText: true), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('usage-project-p')), matching: find.text('지금 보는 프로젝트')), findsOneWidget);
      final mine = tester.getTopLeft(find.byKey(const ValueKey('usage-project-p'))).dy;
      final theirs = tester.getTopLeft(find.byKey(const ValueKey('usage-project-q'))).dy;
      expect(mine, lessThan(theirs));
      expect(find.text('prod는 원격이라 사용량을 재지 않아요.'), findsOneWidget);
      final names = tester.widgetList<Text>(find.textContaining(RegExp(r'^(web|api)$'))).map((t) => t.data).toList();
      expect(names, ['api', 'web']);
    });

    testWidgets('패널: 터미널에서 켠 항목에 터미널에서 켬을 붙인다', (tester) async {
      outside.add((item: _web, pid: 42));
      outsideNow[42] = (cpu: Duration.zero, memory: 100);
      await tester.runAsync(tracker.tick);
      final projects = FakeProjectRepository(projects: [
        Project(id: 'p', name: '내 프로젝트', folderPath: '/p', registeredAt: DateTime(2026, 12, 2), config: const ProjectConfig(services: [_webService])),
      ]);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: UsagePanel(usage: tracker, projects: projects, current: 'p'))));
      await tester.pumpAndSettle();
      expect(find.textContaining('터미널에서 켬', findRichText: true), findsOneWidget);
    });
  });
}
