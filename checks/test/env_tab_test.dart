import 'dart:async';
import 'dart:io';


import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/screens/env_tab.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_checks/src/env/env_file.dart';
import 'package:popoling_checks/src/port_owner/docker_holder.dart';

const _id = 'my-team-project';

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

/// Docker 답을 [docker] 순서대로 준다(마지막 값은 계속). 도구는 모두 통과. [gate] 가 있으면 Docker 답을 붙잡는다.
class _SlowDocker implements EnvChecker {
  _SlowDocker(this.docker);
  List<EnvStatus> docker;
  Completer<void>? gate;
  final asked = <List<Requirement>>[];
  int get retries => asked.where((r) => r.length == 1 && r.single is DockerRequirement).length;

  @override
  Future<List<EnvCheckResult>> check(List<Requirement> requires) async {
    asked.add(requires);
    final status = docker.length > 1 ? docker.removeAt(0) : docker.single;
    final held = gate;
    if (held != null) await held.future;
    return [
      for (final r in requires)
        r is DockerRequirement
            ? EnvCheckResult(requirement: r, status: status, message: status == EnvStatus.passed ? null : '답이 없어요')
            : EnvCheckResult(requirement: r, status: EnvStatus.passed, foundVersion: '1.0.0'),
    ];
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

  testWidgets('포트·버전 확인 칸에는 제목만 두고 설명 문장은 달지 않는다', (tester) async {
    await pump(tester, tab());
    expect(find.text('포트'), findsWidgets);
    expect(find.text('버전 확인'), findsOneWidget);
    expect(find.text('시작하기 전에 비어 있는지 확인해요'), findsNothing);
    expect(find.text('필요한 도구 버전과 이 컴퓨터에 설치된 버전을 비교해요'), findsNothing);
  });

  testWidgets('버전을 안 적은 도구의 필요 버전은 "0 이상"으로 보여 준다', (tester) async {
    final p = await projects.getProject(_id);
    await projects.updateProject(p.copyWith(config: p.config!.copyWith(requires: [...p.config!.requires, const CliRequirement('git')])));
    await pump(tester, tab(env: FakeEnvChecker(installed: {'node': '22.3.0', 'java': '17.0.9', 'git': '2.40.0'})));
    expect(find.text('0 이상'), findsOneWidget);
    expect(find.text('설치돼 있으면 돼요'), findsNothing);
    expect(find.text('20 이상'), findsOneWidget, reason: '버전을 적은 도구는 그대로');
  });

  group('Docker 자동 재점검 (#273)', () {
    const auto = '켜지는 중일 수 있어요. 잠시 뒤 자동으로 다시 확인해요.';
    Future<void> wait(WidgetTester tester, [int times = 1]) async {
      for (var i = 0; i < times; i++) {
        await tester.pump(const Duration(seconds: 5));
        await tester.pump();
      }
    }

    testWidgets('확인하지 못하면 5초 뒤 Docker 만 다시 확인하고, 켜지면 멈춘다', (tester) async {
      // 켜지는 도중에는 '꺼짐'이 올 수 있어, 그래도 계속 확인한다
      final env = _SlowDocker([EnvStatus.checkFailed, EnvStatus.daemonNotRunning, EnvStatus.passed]);
      await pump(tester, tab(env: env));
      expect(find.text(auto), findsOneWidget);
      await wait(tester);
      expect(env.retries, 1);
      expect(find.text(auto), findsOneWidget);
      await wait(tester);
      expect(env.retries, 2);
      expect(find.text(auto), findsNothing);
      expect(find.text('3개 모두 맞아요'), findsOneWidget);
      await wait(tester, 3);
      expect(env.retries, 2);
    });

    testWidgets('6번까지만 확인하고 원래 안내로 돌아온다', (tester) async {
      final env = _SlowDocker([EnvStatus.checkFailed]);
      await pump(tester, tab(env: env));
      await wait(tester, 10);
      expect(env.retries, 6);
      expect(find.text(auto), findsNothing);
      expect(find.text('답이 없어요'), findsOneWidget);
    });

    testWidgets('처음부터 꺼져 있으면 자동으로 확인하지 않는다', (tester) async {
      final env = _SlowDocker([EnvStatus.daemonNotRunning]);
      await pump(tester, tab(env: env));
      await wait(tester, 3);
      expect(env.retries, 0);
    });

    testWidgets('자동 확인 중에 다시 점검하면 늦게 온 옛 답은 버린다', (tester) async {
      final env = _SlowDocker([EnvStatus.checkFailed]);
      await pump(tester, tab(env: env));
      final gate = env.gate = Completer<void>();
      await tester.pump(const Duration(seconds: 5)); // 자동 확인이 답을 기다리는 중
      env
        ..gate = null
        ..docker = [EnvStatus.passed];
      await tester.tap(find.text('환경 다시 점검'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      gate.complete();
      await tester.pump();
      expect(find.text('3개 모두 맞아요'), findsOneWidget);
      expect(find.text(auto), findsNothing);
    });

    Future<void> comeBack(WidgetTester tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
    }

    testWidgets('창으로 돌아오면 꺼져 있던 Docker 를 다시 확인한다', (tester) async {
      final env = _SlowDocker([EnvStatus.daemonNotRunning, EnvStatus.daemonNotRunning, EnvStatus.passed]);
      await pump(tester, tab(env: env));
      await comeBack(tester);
      expect(env.retries, 1);
      await wait(tester, 3);
      expect(env.retries, 1, reason: '여전히 꺼져 있으면 되풀이하지 않는다');
      await comeBack(tester);
      expect(env.retries, 2);
      expect(find.text('3개 모두 맞아요'), findsOneWidget);
      env.docker = [EnvStatus.daemonNotRunning];
      await comeBack(tester);
      expect(env.retries, 3, reason: '켜져 있다가 꺼진 것도 본다');
      expect(find.text('3개 모두 맞아요'), findsNothing);
    });

    testWidgets('돌아왔을 때 답이 없으면 자동 확인을 시작하고, 확인 중에 또 돌아와도 겹치지 않는다', (tester) async {
      final env = _SlowDocker([EnvStatus.daemonNotRunning, EnvStatus.checkFailed]);
      await pump(tester, tab(env: env));
      final gate = env.gate = Completer<void>();
      await comeBack(tester);
      await comeBack(tester);
      expect(env.retries, 1);
      env.gate = null;
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text(auto), findsOneWidget);
      await wait(tester);
      expect(env.retries, 2);
    });

    testWidgets('탭을 닫으면 더 확인하지 않는다', (tester) async {
      final env = _SlowDocker([EnvStatus.checkFailed]);
      await pump(tester, tab(env: env));
      await tester.pumpWidget(const SizedBox());
      await wait(tester, 3);
      expect(env.retries, 0);
    });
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

  testWidgets('외부 프로그램이 쓰면 이름만 보여 주고 버튼은 없다', (tester) async {
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5173, pid: 99, processName: 'java')])));
    expect(find.text('사용 중 1'), findsOneWidget);
    expect(find.text('java (PID 99)'), findsOneWidget);
    expect(find.textContaining('종료하고'), findsNothing);
    expect(find.textContaining('중지'), findsNothing);
    expect(find.textContaining('이동'), findsNothing);
  });

  testWidgets('외부 프로그램인데 PID 를 모르면 버튼 없이 이름만', (tester) async {
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5173, processName: 'java')])));
    expect(find.textContaining('종료하고'), findsNothing);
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

  testWidgets('맨 위에는 점검 시각만 보인다(설명 문장은 뺐다)', (tester) async {
    await pump(tester, tab());
    expect(find.textContaining(RegExp(r'^\d\d:\d\d에 점검$')), findsOneWidget);
    expect(find.textContaining('도구와 포트를 확인하고'), findsNothing);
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

  testWidgets('[환경 다시 점검]: requires 가 비어 있으면 실행 항목에서 채우고, 적혀 있으면 그대로 둔다', (tester) async {
    final p = await projects.getProject(_id);
    final written = p.config!.requires;
    await pump(tester, tab());
    await tester.tap(find.text('환경 다시 점검'));
    await tester.pump(const Duration(seconds: 1));
    expect((await projects.getProject(_id)).config!.requires.map((r) => r.toMap()), written.map((r) => r.toMap()), reason: '적혀 있으면 그대로');

    await projects.updateProject(p.copyWith(config: p.config!.copyWith(requires: const [])));
    ScaffoldMessenger.of(tester.element(find.text('환경 다시 점검'))).clearSnackBars(); // 앞 알림이 먼저 보이지 않게
    await tester.pump();
    await tester.tap(find.text('환경 다시 점검'));
    await tester.pump(const Duration(seconds: 1));
    expect((await projects.getProject(_id)).config!.requires, isNotEmpty, reason: '비어 있으면 채움');
    expect(find.textContaining('popoling.yaml 의 requires 에 채웠어요'), findsOneWidget, reason: '채웠으면 알린다');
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
    expect(find.textContaining('종료하고'), findsNothing);
    expect(find.byTooltip('포폴링이 띄우지 않은 프로그램이 쓰고 있고, 포폴링이 대신 끌 수 없어요. 그 프로그램(Docker라면 그 컨테이너)을 직접 끄거나 포트를 바꿔 주세요.'), findsOneWidget);
  });

  testWidgets('Docker 항목: 내 컨테이너가 쓰면 Docker 로 적지 않고 문제로 세지 않는다(#237)', (tester) async {
    projects = composeOnly();
    const db = ItemRef(projectId: _id, serviceId: 'db');
    await pump(
      tester,
      tab(
        ports: FakePortProbe(inUse: [const PortInUse(5432, processName: 'com.docker.backend.exe')]),
        runtime: FakeRuntimeQuery(owned: [(port: 5432, pid: null, item: db)]),
      ),
    );
    expect(find.text('Docker Desktop'), findsNothing);
    expect(find.text('모두 비어 있어요'), findsOneWidget);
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
    expect(find.textContaining('종료하고'), findsNothing);
  });

  testWidgets('밖의 Docker 는 컨테이너 이름을 보여 주고, 같은 compose 파일로 켠 것은 정상으로 센다(#265)', (tester) async {
    final folder = Directory.systemTemp.createTempSync('popoling_env_outside_');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = '${folder.path}${Platform.pathSeparator}docker-compose.yml';
    File(file).writeAsStringSync('services: {}');
    projects = FakeProjectRepository(projects: [
      Project(
          id: _id,
          name: _id,
          folderPath: folder.path,
          registeredAt: DateTime(2026, 12, 7),
          config: const ProjectConfig(services: [ComposeService(id: 'db', file: './docker-compose.yml', services: ['db'], ports: [5432])])),
    ]);
    final ports = FakePortProbe(inUse: [const PortInUse(5432, processName: 'com.docker.backend.exe')]);
    for (final (files, label, where) in [
      ([file], '정상', 'Docker Desktop · shop-db-1 · 포폴링 밖에서 켜 둠 · 포폴링으로 켜려면 먼저 꺼 주세요'),
      (['$file.other'], '사용 중', 'Docker Desktop · shop-db-1'),
    ]) {
      Future<DockerHolder?> docker(int port) async => (name: 'shop-db-1', composeProject: 'shop', service: 'db', composeFiles: files);
      await pump(tester, EnvTab(key: UniqueKey(), projectId: _id, projects: projects, env: _PathChecker(), ports: ports,
          runtime: FakeRuntimeQuery(), runner: FakeOrchestrator(projects), envFiles: const _NoEnvFiles(), docker: docker));
      expect(find.text(label), findsOneWidget);
      expect(find.text(where), findsOneWidget);
      final count = await tester.runAsync(() => envProblemCount(
          projectId: _id, projects: projects, env: _PathChecker(), ports: ports, runtime: FakeRuntimeQuery(), envFiles: const _NoEnvFiles(), docker: docker).first);
      expect(count, label == '정상' ? 0 : 1);
    }
  });

  testWidgets('Docker 항목이 켜져 있어도 포트를 밖의 Docker 가 쓰면 Docker 로 적고 [중지]는 없다(#237)', (tester) async {
    projects = composeOnly();
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5432, processName: 'com.docker.backend.exe')]), runner: _Starting(projects)));
    expect(find.text('Docker Desktop'), findsOneWidget);
    expect(find.text('중지'), findsNothing);
  });

  testWidgets('프로세스 항목이 켜져 있으면 Docker 가 듣는 포트여도 Docker 로 적지 않는다(docker 명령으로 띄운 내 항목)', (tester) async {
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5173, processName: 'com.docker.backend.exe')]), runner: _Starting(projects)));
    expect(find.text('Docker Desktop'), findsNothing);
  });

  testWidgets('wslrelay 만 들으면 Docker 라고 하지 않고 WSL 로 적는다(WSL 안에서 켠 서버일 수 있다)', (tester) async {
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5173, processName: 'wslrelay.exe')])));
    expect(find.text('WSL'), findsOneWidget);
    expect(find.text('포폴링 밖에서 켬'), findsOneWidget);
    expect(find.text('Docker Desktop'), findsNothing);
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
