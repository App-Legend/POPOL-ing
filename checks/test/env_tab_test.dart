import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/screens/env_tab.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';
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

/// 멈추기가 [gate] 가 풀릴 때까지 끝나지 않는다(진행 중 글자 확인용).
class _SlowStop extends FakeOrchestrator {
  _SlowStop(super.projects);
  final gate = Completer<void>();
  @override
  Future<ItemResult> stop(ItemRef item) async {
    await gate.future;
    return super.stop(item);
  }
}

/// 시작이 [gate] 가 풀릴 때까지 끝나지 않는다.
class _SlowStart extends FakeOrchestrator {
  _SlowStart(super.projects);
  final gate = Completer<void>();
  @override
  Future<ItemResult> start(ItemRef item) async {
    await gate.future;
    return super.start(item);
  }
}

/// 항목이 시작 중인데 아직 포트를 잡지 않은 상태.
class _Starting extends FakeOrchestrator {
  _Starting(super.projects);
  @override
  ItemState stateOf(ItemRef item) => ItemState.starting;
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

/// 알림을 테스트가 직접 보낸다.
class _ManualEvents extends FakeOrchestrator {
  _ManualEvents(super.projects);
  final manual = StreamController<RunEvent>.broadcast();
  @override
  Stream<RunEvent> get events => manual.stream;
  void changed() => manual.add(const ItemStateChanged(ItemRef(projectId: _id, serviceId: 'web'), ItemState.ready));
}

/// 물어본 순간의 답을 [gate] 가 풀린 뒤에 돌려주는 느린 포트 확인.
class _SlowPorts extends FakePortProbe {
  PortUsage? web;
  Completer<void>? gate;
  @override
  Future<PortUsage> whoUses(int port) async {
    final answer = port == 5173 && web != null ? web! : PortFree(port);
    if (port == 5173) await gate?.future; // web 포트 확인만 느리게
    return answer;
  }
}

/// 달라진 것을 테스트가 바꾼다.
class _Changes implements EnvDiff {
  List<EnvChange> now = const [EnvChange(name: 'node', before: '20.11.1', after: '22.3.0')];
  @override
  Future<List<EnvChange>?> sinceLastSuccess(String projectId) async => now;
}

/// 몇 번 점검했는지 센다. 실제로는 점검 한 번이 도구마다 명령을 띄운다.
class _CountingChecker extends _PathChecker {
  var calls = 0;
  @override
  Future<List<EnvCheckResult>> check(List<Requirement> requires) {
    calls++;
    return super.check(requires);
  }
}

void main() {
  late FakeProjectRepository projects;
  setUp(() => projects = FakeProjectRepository.withSamples());

  EnvTab tab({EnvChecker? env, PortProbe? ports, RuntimeQuery? runtime, EnvDiff? diff, Orchestrator? runner, Stream<String>? recorded}) => EnvTab(
        projectId: _id,
        projects: projects,
        env: env ?? FakeEnvChecker(installed: {'node': '22.3.0', 'java': '17.0.9'}),
        ports: ports ?? FakePortProbe(),
        runtime: runtime ?? FakeRuntimeQuery(),
        diff: diff,
        recorded: recorded ?? const Stream.empty(),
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

  testWidgets('외부 프로그램: [중지]·[이동] 대신 [종료하고 시작](v1.6)', (tester) async {
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5173, pid: 99, processName: 'java')])));
    expect(find.text('사용 중 1'), findsOneWidget);
    expect(find.text('java (PID 99)'), findsOneWidget);
    expect(find.text('PC 프로그램'), findsOneWidget, reason: '이름 아래에 어떤 것인지 작게');
    expect(find.text('종료하고 시작'), findsOneWidget);
    expect(find.textContaining('중지'), findsNothing);
    expect(find.textContaining('이동'), findsNothing);
  });

  testWidgets('이 항목이 켜져 있으면 주인을 몰라도 [종료하고 시작] 대신 [중지](내 프로그램을 끄지 않게)', (tester) async {
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5173, pid: 99, processName: 'node')]), runner: _Starting(projects)));
    expect(find.textContaining('종료하고'), findsNothing);
    expect(find.text('중지'), findsNWidgets(2));
  });

  testWidgets('외부 프로그램인데 PID 를 모르면 버튼 없이 이름만', (tester) async {
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5173, processName: 'java')])));
    expect(find.textContaining('종료하고'), findsNothing);
  });

  testWidgets('[종료하고 시작] → 확인 창 [취소]면 끄지도 시작하지도 않는다', (tester) async {
    final ports = FakePortProbe(inUse: [const PortInUse(5173, pid: 99, processName: 'java')]);
    final runner = _RecordingRunner(projects);
    await pump(tester, tab(ports: ports, runner: runner));
    await tester.tap(find.text('종료하고 시작'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(ports.ended, isEmpty);
    expect(runner.started, isEmpty);
  });

  testWidgets('[종료하고 시작] → [종료]면 그 프로그램을 끄고 이 항목을 시작한다', (tester) async {
    final ports = FakePortProbe(inUse: [const PortInUse(5173, pid: 99, processName: 'java')]);
    final runner = _RecordingRunner(projects);
    await pump(tester, tab(ports: ports, runner: runner));
    await tester.tap(find.text('종료하고 시작'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('종료'));
    await tester.pumpAndSettle();
    expect(ports.ended, [(99, false)]);
    expect(runner.started, [const ItemRef(projectId: _id, serviceId: 'web')]);
    expect(find.text('java (PID 99)을(를) 종료하고 web을(를) 시작했어요'), findsOneWidget);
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
    expect(find.text('이동'), findsOneWidget);
    expect(find.text('중지하고 시작'), findsOneWidget);
    expect(find.textContaining('내 다른 프로젝트'), findsOneWidget);
    await tester.tap(find.text('중지하고 시작'));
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
    await tester.tap(find.text('중지하고 시작'));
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
    expect(find.text('중지'), findsOneWidget, reason: '항목 이름은 같은 줄에 있어 버튼은 짧게');
    final starts = find.text('시작');
    expect(starts, findsWidgets);
    await tester.tap(find.text('중지'));
    await tester.pumpAndSettle();
    expect(runner.stopped, [myWeb]);
    await tester.tap(starts.first);
    await tester.pumpAndSettle();
    expect(runner.started, isNotEmpty);
  });

  testWidgets('no history', (tester) async {
    await pump(tester, tab(diff: FakeEnvDiff(projects)));
    expect(find.textContaining('달라진 것 '), findsNothing);
    expect(find.text('마지막 성공 환경과 비교하지 못했어요'), findsNothing);
  });

  testWidgets('diff rows', (tester) async {
    await pump(tester, tab(diff: FakeEnvDiff(projects, changes: {_id: [const EnvChange(name: 'node', before: '20.11.1', after: '22.3.0')]})));
    expect(find.text('달라진 것 1'), findsOneWidget);
    await tester.tap(find.text('자세히 확인하기'));
    await tester.pumpAndSettle();
    expect(find.text('20.11.1'), findsOneWidget, reason: '마지막 성공 때 칸');
  });

  testWidgets('버전 표: 결과가 설치 위치 앞, 필요 버전은 읽기 쉬운 말로', (tester) async {
    await pump(tester, tab(env: _PathChecker()));
    final result = tester.getTopLeft(find.text('결과')).dx;
    final path = tester.getTopLeft(find.text('설치 위치')).dx;
    expect(result, lessThan(path));
    expect(find.text('켜짐'), findsOneWidget, reason: 'Docker 필요 조건');
    expect(find.textContaining(' 이상'), findsWidgets, reason: '>=20 → 20 이상');
    expect(find.textContaining('>='), findsNothing);
  });

  testWidgets('맨 위 안내에 점검 시각', (tester) async {
    await pump(tester, tab());
    expect(find.textContaining(RegExp(r'비교했어요 · \d\d:\d\d에 점검')), findsOneWidget);
  });

  testWidgets('[환경 다시 점검]: 점검 중… 글자를 보여 주고, 끝나면 알린다', (tester) async {
    await pump(tester, tab());
    await tester.tap(find.text('환경 다시 점검'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('점검 중…'), findsOneWidget, reason: '빨리 끝나도 잠깐은 보인다');
    expect(find.byType(LinearProgressIndicator), findsNothing, reason: '진행 막대 없이 글자만');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.text('환경 다시 점검'), findsOneWidget);
    expect(find.text('환경을 다시 점검했어요'), findsOneWidget);
  });

  testWidgets('[중지]: 누른 동안 "중지 중…", 끝나면 결과 알림', (tester) async {
    final runner = _SlowStop(projects);
    const myWeb = ItemRef(projectId: _id, serviceId: 'web');
    await pump(
      tester,
      tab(
        ports: FakePortProbe(inUse: [const PortInUse(5173, pid: 10, processName: 'node')]),
        runtime: FakeRuntimeQuery(owned: [(port: 5173, pid: 10, item: myWeb)]),
        runner: runner,
      ),
    );
    await tester.tap(find.text('중지'));
    await tester.pump();
    expect(find.text('중지 중…'), findsOneWidget);
    expect(find.byType(RunnerLoader), findsOneWidget, reason: '버튼 안에 달리는 캐릭터');
    runner.gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('web을(를) 중지했어요'), findsOneWidget);
  });

  testWidgets('켜져 있는데 포트가 아직 비어 있으면 버튼이 사라지지 않고 [중지]', (tester) async {
    await pump(tester, tab(runner: _Starting(projects)));
    expect(find.text('중지'), findsNWidgets(2));
    expect(find.text('시작'), findsNothing);
  });

  testWidgets('항목 상태가 바뀌면 포트 표를 다시 그린다(앱을 켠 뒤 실행 기록을 되찾을 때 등)', (tester) async {
    final runner = FakeOrchestrator(projects);
    await pump(tester, tab(runner: runner));
    expect(find.text('시작'), findsNWidgets(2));
    await runner.start(const ItemRef(projectId: _id, serviceId: 'web'));
    await tester.pumpAndSettle();
    expect(find.text('중지'), findsOneWidget);
  });

  testWidgets('포트를 확인하는 중에 온 알림은 버리지 않고 끝난 뒤 다시 확인한다(#218)', (tester) async {
    final runner = _ManualEvents(projects);
    final ports = _SlowPorts();
    await pump(tester, tab(runner: runner, ports: ports));

    ports.gate = Completer<void>();
    runner.changed(); // 대기 중: 아직 비어 있을 때 확인을 시작한다
    await tester.pump();
    ports.web = const PortInUse(5173, pid: 10, processName: 'node');
    runner.changed(); // 준비됨: 앞 확인이 끝나기 전에 온다
    await tester.pump();
    final first = ports.gate!;
    ports.gate = null;
    first.complete();
    await tester.pumpAndSettle();

    expect(find.text('node (PID 10)'), findsOneWidget);
  });

  testWidgets('성공 환경이 저장되면 "달라진 것"을 다시 비교한다(#218)', (tester) async {
    final diff = _Changes();
    final recorded = StreamController<String>.broadcast();
    await pump(tester, tab(diff: diff, recorded: recorded.stream));
    expect(find.text('달라진 것 1'), findsOneWidget);

    diff.now = const [];
    recorded.add('shop-clone'); // 다른 프로젝트 기록은 상관없다
    await tester.pumpAndSettle();
    expect(find.text('달라진 것 1'), findsOneWidget);

    recorded.add(_id);
    await tester.pumpAndSettle();
    expect(find.text('달라진 것 1'), findsNothing);
  });

  test('탭 숫자는 환경 점검 탭을 열지 않아도 실행 알림·성공 기록에 따라 바뀐다(#218)', () async {
    final runner = _ManualEvents(projects);
    final ports = _SlowPorts();
    final diff = _Changes();
    final recorded = StreamController<String>.broadcast();
    final counts = StreamIterator(envProblemCount(
      projectId: _id,
      projects: projects,
      env: _PathChecker(),
      ports: ports,
      runtime: FakeRuntimeQuery(),
      diff: diff,
      envFiles: const _NoEnvFiles(),
      events: runner.events,
      recorded: recorded.stream,
    ));
    Future<int> next() async {
      expect(await counts.moveNext(), isTrue);
      return counts.current;
    }

    expect(await next(), 1, reason: '달라진 것 1');
    ports.web = const PortInUse(5173, pid: 10, processName: 'node');
    runner.changed();
    expect(await next(), 2, reason: '외부 프로그램이 쓰는 포트가 늘었다');
    diff.now = const [];
    recorded.add(_id);
    expect(await next(), 1);
    await counts.cancel();
  });

  test('환경 점검 탭이 숫자를 보낸 뒤의 알림에는 도구를 다시 점검하지 않는다(#218)', () async {
    final runner = _ManualEvents(projects);
    final env = _CountingChecker();
    final updates = StreamController<EnvProblems>.broadcast();
    final counts = StreamIterator(envProblemCount(
      projectId: _id,
      projects: projects,
      env: env,
      ports: FakePortProbe(),
      runtime: FakeRuntimeQuery(),
      envFiles: const _NoEnvFiles(),
      events: runner.events,
      updates: updates.stream,
    ));
    Future<int> next() async {
      expect(await counts.moveNext(), isTrue);
      return counts.current;
    }

    expect(await next(), 0);
    updates.add((setup: 2, busy: 0, changes: 1));
    expect(await next(), 3);
    runner.changed();
    expect(await next(), 3, reason: '탭이 알려 준 도구·.env·달라진 것은 그대로 쓰고 포트만 다시 센다');
    expect(env.calls, 1);
    await counts.cancel();
  });

  /// 포트를 적은 Docker 항목만 있는 프로젝트(#237). 포트를 안 적은 항목은 줄이 없다.
  FakeProjectRepository composeOnly() => FakeProjectRepository(projects: [
        Project(
          id: _id,
          name: _id,
          folderPath: '/projects/$_id',
          registeredAt: DateTime(2026, 12, 1),
          config: const ProjectConfig(services: [
            ComposeService(id: 'backend', file: './docker-compose.yml', services: ['backend']),
            ComposeService(id: 'db', file: './docker-compose.yml', services: ['db'], ports: [5432]),
          ]),
        ),
      ]);

  testWidgets('Docker 항목의 포트도 표에 나오고, 밖에서 Docker 가 쓰면 종료 버튼 없이 사용 중(#237)', (tester) async {
    projects = composeOnly();
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5432, processName: 'com.docker.backend.exe')])));
    expect(find.text('5432'), findsOneWidget);
    expect(find.text('db'), findsOneWidget);
    expect(find.text('backend'), findsNothing);
    expect(find.text('사용 중 1'), findsOneWidget);
    expect(find.text('Docker'), findsOneWidget);
    expect(find.text('Docker Desktop'), findsOneWidget);
    expect(find.text('직접 꺼 주세요'), findsOneWidget);
    expect(find.textContaining('종료하고'), findsNothing);
    expect(find.byTooltip('포폴링이 띄우지 않은 프로그램이 쓰고 있고, 포폴링이 대신 끌 수 없어요. 그 프로그램(Docker라면 그 컨테이너)을 직접 끄거나 포트를 바꿔 주세요.'), findsOneWidget);
  });

  testWidgets('Docker 항목: 내 컨테이너가 쓰면 [중지], 비었으면 [시작](#237)', (tester) async {
    projects = composeOnly();
    const db = ItemRef(projectId: _id, serviceId: 'db');
    await pump(
      tester,
      tab(
        ports: FakePortProbe(inUse: [const PortInUse(5432, processName: 'com.docker.backend.exe')]),
        runtime: FakeRuntimeQuery(owned: [(port: 5432, pid: null, item: db)]),
      ),
    );
    expect(find.text('중지'), findsOneWidget);
    expect(find.text('모두 비어 있어요'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, tab());
    expect(find.text('시작'), findsOneWidget);
  });

  test('탭 숫자에 Docker 항목 포트도 센다(#237)', () async {
    Future<int> count(PortProbe ports) => envProblemCount(
        projectId: _id, projects: composeOnly(), env: _PathChecker(), ports: ports, runtime: FakeRuntimeQuery(), envFiles: const _NoEnvFiles()).first;
    expect(await count(FakePortProbe()), 0);
    expect(await count(FakePortProbe(inUse: [const PortInUse(5432, processName: 'com.docker.backend.exe')])), 1);
  });

  testWidgets('Docker 와 PC 의 postgres 가 같이 들으면 둘 다 적고 직접 끄라고 안내(#237)', (tester) async {
    projects = composeOnly();
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5432, processName: 'com.docker.backend.exe, postgres.exe')])));
    for (final text in ['Docker', 'Docker Desktop', 'postgres.exe', 'PC 프로그램']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('직접 꺼 주세요'), findsOneWidget);
    expect(find.textContaining('종료하고'), findsNothing);
  });

  testWidgets('Docker 항목이 켜져 있어도 포트를 밖의 Docker 가 쓰면 [중지]를 두지 않는다(#237)', (tester) async {
    projects = composeOnly();
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5432, processName: 'com.docker.backend.exe')]), runner: _Starting(projects)));
    expect(find.text('중지'), findsNothing);
    expect(find.text('직접 꺼 주세요'), findsOneWidget);
  });

  testWidgets('프로세스 항목이 켜져 있으면 Docker 가 듣는 포트여도 [중지](docker 명령으로 띄운 내 항목)', (tester) async {
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5173, processName: 'com.docker.backend.exe')]), runner: _Starting(projects)));
    expect(find.text('중지'), findsWidgets);
    expect(find.text('직접 꺼 주세요'), findsNothing);
    expect(find.text('Docker Desktop'), findsNothing);
  });

  testWidgets('좁은 창에서 긴 이름의 항목을 시작하는 동안 글자가 넘치지 않는다(#237)', (tester) async {
    projects = FakeProjectRepository(projects: [
      Project(
        id: _id,
        name: _id,
        folderPath: '/projects/$_id',
        registeredAt: DateTime(2026, 12, 1),
        config: const ProjectConfig(services: [ComposeService(id: 'postgres_db', file: './docker-compose.yml', ports: [5432])]),
      ),
    ]);
    final runner = _SlowStart(projects);
    await pump(tester, tab(runner: runner));
    tester.view.physicalSize = const Size(760, 1600);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('시작 중…'), findsOneWidget);
    runner.gate.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('wslrelay 만 들으면 Docker 라고 하지 않고 WSL 로 적는다(WSL 안에서 켠 서버일 수 있다)', (tester) async {
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5173, processName: 'wslrelay.exe')])));
    expect(find.text('WSL'), findsOneWidget);
    expect(find.text('포폴링 밖에서 켬'), findsOneWidget);
    expect(find.text('Docker Desktop'), findsNothing);
    expect(find.text('직접 꺼 주세요'), findsOneWidget);
  });

  testWidgets('port probe throws shows unknown, not free', (tester) async {
    await pump(tester, tab(ports: _BrokenPorts()));
    expect(find.text('비어 있음'), findsNothing);
    expect(find.text('확인하지 못함'), findsWidgets);
    expect(find.text('모두 비어 있어요'), findsNothing);
  });

  testWidgets('diff throws shows could not check', (tester) async {
    await pump(tester, tab(diff: _BrokenDiff()));
    expect(find.text('마지막 성공 환경과 비교하지 못했어요'), findsOneWidget);
  });

  testWidgets('checker throws', (tester) async {
    await pump(tester, tab(env: _BrokenChecker()));
    expect(find.text('도구를 확인하지 못했어요'), findsOneWidget);
    expect(find.text('모두 비어 있어요'), findsOneWidget); // 포트 칸은 그대로
    expect(tester.takeException(), isNull);
  });
}
