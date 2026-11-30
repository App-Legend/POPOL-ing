import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/screens/env_tab.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_checks/src/env/env_file.dart';

const _id = 'my-team-project';
const _shopWeb = ItemRef(projectId: 'shop-clone', serviceId: 'web');

class _RecordingRunner extends FakeOrchestrator {
  _RecordingRunner(super.projects);
  final stopped = <ItemRef>[];
  final started = <ItemRef>[];
  @override
  Future<ItemResult> stop(ItemRef item) {
    stopped.add(item);
    return super.stop(item);
  }

  @override
  Future<ItemResult> start(ItemRef item) {
    started.add(item);
    return super.start(item);
  }
}

class _BrokenPorts implements PortProbe {
  @override
  Future<PortUsage> whoUses(int port) async => throw StateError('boom');
  @override
  Future<ProbeResult> connect(int port, {String? host, Duration timeout = const Duration(seconds: 1)}) async => throw StateError('boom');
  @override
  Future<PortUsage> endProcess(PortInUse usage, {bool force = false}) async => throw StateError('boom');
}

class _BrokenDiff implements EnvDiff {
  @override
  Future<List<EnvChange>?> sinceLastSuccess(String projectId) async => throw StateError('boom');
}

class _PathChecker implements EnvChecker {
  @override
  Future<List<EnvCheckResult>> check(List<Requirement> requires) async => [
        for (final r in requires)
          EnvCheckResult(requirement: r, status: EnvStatus.passed, foundVersion: '1.0.0', installPath: r is CliRequirement ? '/opt/bin/${r.cli}' : null),
      ];
}

class _BrokenChecker implements EnvChecker {
  @override
  Future<List<EnvCheckResult>> check(List<Requirement> requires) async => throw StateError('boom');
}

/// 파일을 실제로 읽지 않는 .env 확인(위젯 테스트용).
class _NoEnvFiles extends EnvFileOps {
  const _NoEnvFiles();
  @override
  Future<List<EnvFileStatus>> statuses(String folder, List<ServiceConfig> services) async => const [];
}

void main() {
  late FakeProjectRepository projects;
  setUp(() => projects = FakeProjectRepository.withSamples());

  EnvTab tab({EnvChecker? env, PortProbe? ports, RuntimeQuery? runtime, EnvDiff? diff, Orchestrator? runner}) => EnvTab(
        projectId: _id,
        projects: projects,
        env: env ?? FakeEnvChecker(installed: {'node': '22.3.0', 'java': '17.0.9'}),
        ports: ports ?? FakePortProbe(),
        runtime: runtime ?? FakeRuntimeQuery(),
        diff: diff,
        runner: runner ?? FakeOrchestrator(projects),
        envFiles: const _NoEnvFiles(),
      );

  Future<void> pump(WidgetTester tester, Widget w) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: w))));
    await tester.pumpAndSettle();
  }

  testWidgets('all versions ok', (tester) async {
    await pump(tester, tab());
    expect(find.text('3개 모두 맞아요'), findsOneWidget);
    expect(find.text('22.3.0'), findsOneWidget);
  });

  testWidgets('설치 위치 칸', (tester) async {
    await pump(tester, tab(env: _PathChecker()));
    expect(find.text('설치 위치'), findsOneWidget);
    expect(find.text('/opt/bin/node'), findsOneWidget);
  });

  testWidgets('version mismatch shows label and badge', (tester) async {
    final env = FakeEnvChecker(installed: {'node': '18.0.0', 'java': '17.0.9'});
    await pump(tester, tab(env: env));
    expect(find.text('맞지 않음 1'), findsOneWidget);
    expect(find.text('버전이 맞지 않아요'), findsOneWidget);
    final count = await envProblemCount(projectId: _id, projects: projects, env: env, ports: FakePortProbe(), runtime: FakeRuntimeQuery(), envFiles: const _NoEnvFiles()).first;
    expect(count, greaterThanOrEqualTo(1));
  });

  testWidgets('external port no stop button', (tester) async {
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5173, pid: 99, processName: 'java')])));
    expect(find.text('사용 중 1'), findsOneWidget);
    expect(find.text('java (PID 99)'), findsOneWidget);
    expect(find.textContaining('중지'), findsNothing, reason: '외부 프로그램은 경고만');
    expect(find.textContaining('이동'), findsNothing);
  });

  testWidgets('my other project: 이동·중지하고 시작, 취소하면 아무것도 안 한다', (tester) async {
    final runner = _RecordingRunner(projects);
    await pump(
      tester,
      tab(
        ports: FakePortProbe(inUse: [const PortInUse(5173, pid: 4321, processName: 'node')]),
        runtime: FakeRuntimeQuery(owned: [(port: 5173, pid: 4321, item: _shopWeb)]),
        runner: runner,
      ),
    );
    expect(find.text('shop-clone으로 이동'), findsOneWidget);
    expect(find.text('shop-clone / web 중지하고 web 시작'), findsOneWidget);
    expect(find.textContaining('내 다른 프로젝트'), findsOneWidget);
    await tester.tap(find.text('shop-clone / web 중지하고 web 시작'));
    await tester.pumpAndSettle();
    expect(find.text('중지하고 web 시작'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(runner.stopped, isEmpty, reason: '취소하면 멈추지 않는다');
    expect(runner.started, isEmpty);
  });

  testWidgets('AT-17: 확인하면 다른 프로젝트 항목을 멈추고 이 프로젝트 항목을 시작한다', (tester) async {
    final runner = _RecordingRunner(projects);
    await pump(
      tester,
      tab(
        ports: FakePortProbe(inUse: [const PortInUse(5173, pid: 4321, processName: 'node')]),
        runtime: FakeRuntimeQuery(owned: [(port: 5173, pid: 4321, item: _shopWeb)]),
        runner: runner,
      ),
    );
    await tester.tap(find.text('shop-clone / web 중지하고 web 시작'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('중지하고 web 시작'));
    await tester.pumpAndSettle();
    expect(runner.stopped, [_shopWeb]);
    expect(runner.started, [const ItemRef(projectId: _id, serviceId: 'web')]);
  });

  testWidgets('비어 있는 포트의 꺼진 내 항목은 [시작], 내 항목이 쓰면 [중지]', (tester) async {
    final runner = _RecordingRunner(projects);
    const myWeb = ItemRef(projectId: _id, serviceId: 'web');
    await pump(
      tester,
      tab(
        ports: FakePortProbe(inUse: [const PortInUse(5173, pid: 10, processName: 'node')]),
        runtime: FakeRuntimeQuery(owned: [(port: 5173, pid: 10, item: myWeb)]),
        runner: runner,
      ),
    );
    expect(find.text('중지'), findsOneWidget);
    expect(find.text('시작'), findsWidgets);
    await tester.tap(find.text('중지'));
    await tester.pumpAndSettle();
    expect(runner.stopped, [myWeb]);
    await tester.tap(find.text('시작').first);
    await tester.pumpAndSettle();
    expect(runner.started, isNotEmpty);
  });

  testWidgets('no history', (tester) async {
    await pump(tester, tab(diff: FakeEnvDiff(projects)));
    expect(find.text('아직 성공한 실행 기록이 없어요.'), findsOneWidget);
  });

  testWidgets('diff rows', (tester) async {
    await pump(tester, tab(diff: FakeEnvDiff(projects, changes: {_id: [const EnvChange(name: 'node', before: '20.11.1', after: '22.3.0')]})));
    expect(find.text('1가지'), findsOneWidget);
    expect(find.text('20.11.1 → 22.3.0'), findsOneWidget);
  });

  testWidgets('port probe throws shows unknown, not free', (tester) async {
    await pump(tester, tab(ports: _BrokenPorts()));
    expect(find.text('비어 있음'), findsNothing);
    expect(find.text('확인하지 못함'), findsWidgets);
    expect(find.text('모두 비어 있어요'), findsNothing);
  });

  testWidgets('diff throws shows could not check', (tester) async {
    await pump(tester, tab(diff: _BrokenDiff()));
    expect(find.text('아직 성공한 실행 기록이 없어요.'), findsNothing);
    expect(find.text('마지막 성공 환경과 비교하지 못했어요'), findsOneWidget);
  });

  testWidgets('checker throws', (tester) async {
    await pump(tester, tab(env: _BrokenChecker()));
    expect(find.text('도구를 확인하지 못했어요'), findsOneWidget);
    expect(find.text('모두 비어 있어요'), findsOneWidget); // 포트 칸은 그대로
    expect(tester.takeException(), isNull);
  });
}
