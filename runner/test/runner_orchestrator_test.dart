@TestOn('!windows')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/testing.dart';
import 'package:popoling_runner_relay/log_file.dart';
import 'package:popoling_runner/src/git/git_adapter.dart';
import 'package:popoling_runner/src/log/log_store.dart';
import 'package:popoling_runner/src/orchestrator/runner_orchestrator.dart';
import 'package:popoling_runner/src/process/flutter_devices.dart';
import 'package:popoling_runner/src/process/posix_process_launcher.dart';
import 'package:popoling_runner/src/process/process_launcher.dart';
import 'package:popoling_runner/src/runtime/runtime_store.dart';

import 'support/relay_binary.dart';

const _s5 = Duration(seconds: 5);
const _ms300 = Duration(milliseconds: 300);

/// 명령줄이 정확히 [command] 인 프로세스 수.
Future<int> count(String command) async {
  final r = await Process.run('ps', ['-A', '-o', 'command=']);
  return (r.stdout as String).split('\n').where((l) => l.trim() == command).length;
}

/// [logs] 에 [text] 가 든 줄이 남을 때까지 기다린다(최대 10초).
Future<void> logged(LogStore logs, ItemRef item, String text) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!(await logs.tail(item)).any((l) => l.contains(text))) {
    if (DateTime.now().isAfter(deadline)) fail('로그에 "$text" 가 나오지 않았어요');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// [go] 파일이 생길 때까지 기다렸다가 [then] 을 하는 셸 명령. 시간 대신 테스트가 순서를 정한다.
List<String> afterFile(File go, String then) => ['sh', '-c', 'while [ ! -f ${go.path} ]; do sleep 0.05; done; $then'];

/// whoUses 가 불릴 때의 항목 상태를 적어 둔다.
class _RecordingPortProbe extends FakePortProbe {
  _RecordingPortProbe(this.state);

  final ItemState Function() state;
  final seen = <ItemState>[];

  @override
  Future<PortUsage> whoUses(int port) async {
    seen.add(state());
    return super.whoUses(port);
  }
}

/// [whoUses] 가 아직 없는 OS(checks 의 SystemPortProbe 와 같다).
class _NoWhoUsesPortProbe extends FakePortProbe {
  @override
  Future<PortUsage> whoUses(int port) async => throw UnimplementedError();
}

/// 멈추기가 예상 못 한 예외를 던진다.
class _BrokenStopLauncher extends FakeItemLauncher {
  _BrokenStopLauncher(super.projects);

  @override
  Future<void> stop(String projectId, ServiceConfig service) async => throw StateError('docker 응답 없음');
}

/// `up -d` 가 늦게 끝난다. 시작·멈춤이 끝난 순서를 적어 둔다.
class _SlowStartLauncher extends FakeItemLauncher {
  _SlowStartLauncher(super.projects);

  final calls = <String>[];

  @override
  Future<LaunchStatus> start(String projectId, ServiceConfig service) async {
    await Future<void>.delayed(_ms300);
    calls.add('start');
    return super.start(projectId, service);
  }

  @override
  Future<void> stop(String projectId, ServiceConfig service) async {
    calls.add('stop');
    return super.stop(projectId, service);
  }
}

/// `depends_on` 처럼, api 를 켜면 같은 compose 파일의 db 도 함께 켠다.
class _DependsOnLauncher extends FakeItemLauncher {
  _DependsOnLauncher(super.projects, this.db) : super(needsBuild: {'api'});

  final ComposeService db;

  @override
  Future<LaunchStatus> start(String projectId, ServiceConfig service) async {
    if (service.id == 'api') await super.start(projectId, db);
    return super.start(projectId, service);
  }
}

/// 테스트마다 새 프로젝트 폴더. 테스트가 끝나면 지운다.
String tempProject() {
  final dir = Directory.systemTemp.createTempSync('popoling_project_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir.resolveSymbolicLinksSync();
}

/// db(Compose) → api(프로세스) → web(프로세스), 그리고 원격 storage.
Project demo(String folder, {String api = 'echo "Started api"; exec sleep 30', List<ProcessService> extra = const []}) =>
    Project(
      id: 'demo',
      name: 'demo',
      folderPath: folder,
      registeredAt: DateTime(2026, 11, 17),
      config: ProjectConfig(services: [
        const ComposeService(id: 'db', file: './docker-compose.yml', ready: ComposeHealthyReady(timeout: _s5)),
        ProcessService(id: 'api', command: ['sh', '-c', api], dependsOn: const ['db'], ready: const LogReady(pattern: 'Started', timeout: _s5)),
        const ProcessService(
            id: 'web', command: ['sh', '-c', 'echo ready; exec sleep 30'], dependsOn: ['api'], ready: LogReady(pattern: 'ready', timeout: _s5)),
        const RemoteService(id: 'storage', ready: HttpReady(url: 'https://storage.example/health')),
        ...extra,
      ]),
    );

/// 테스트마다 새 로그 폴더. 테스트가 끝나면 지운다.
LogStore tempLogs() {
  final dir = Directory.systemTemp.createTempSync('popoling_logs_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return LogStore(() async => dir);
}

/// 테스트마다 새 실행 기록 파일. 테스트가 끝나면 지운다.
RuntimeStore tempStore() {
  final dir = Directory.systemTemp.createTempSync('popoling_runtime_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return RuntimeStore(() async => File('${dir.path}/runtime.json'));
}

RunnerOrchestrator orchestrator(Project project,
    {PortProbe? ports,
    ItemLauncher Function(ProjectRepository)? launcher,
    LogStore? logs,
    RuntimeStore? store,
    RuntimeQuery? runtime,
    ProcessLauncher? processes,
    GitAdapter? git,
    FakeProjectRepository? repo,
    EnvChecker? env,
    FlutterDevices? mobile,
    Duration outsideEndWait = const Duration(seconds: 5),
    Duration composeCheckInterval = const Duration(seconds: 5)}) {
  final repo0 = repo ?? FakeProjectRepository(projects: [project]);
  final launcher0 = launcher?.call(repo0) ?? FakeItemLauncher(repo0, reachable: {'storage'});
  final ports0 = ports ?? FakePortProbe();
  final http = FakeHttpProbe();
  final runtime0 = runtime ?? FakeRuntimeQuery();
  return RunnerOrchestrator(
    projects: () => repo0,
    launcher: () => launcher0,
    ports: () => ports0,
    http: () => http,
    runtime: () => runtime0,
    processes: processes ?? PosixProcessLauncher(relay: relay, searchPath: () async => '/usr/bin:/bin'),
    logs: logs ?? tempLogs(),
    store: store ?? tempStore(),
    git: git,
    env: env == null ? null : () => env,
    outsideEndWait: outsideEndWait,
    mobile: mobile,
    composeCheckInterval: composeCheckInterval,
  );
}

/// 테스트용 중계 실행 파일. [main] 의 setUpAll 에서 채운다.
late String relay;

void main() {
  setUpAll(() async => relay = await relayBinary());
  group('약속 테스트', () {
    orchestratorContract(() async {
      final folder = tempProject();
      final project = demo(folder);
      return OrchestratorFixture(
        orchestrator: orchestrator(project),
        failingOrchestrator: orchestrator(demo(folder, api: 'echo boom >&2; exit 1')),
        projectId: project.id,
        services: project.config!.services,
        failingServiceId: 'api',
      );
    });
  });

  test('실행 중에 전체 실행을 또 누르면 같은 실행의 결과를 함께 기다린다', () async {
    final o = orchestrator(demo(tempProject()));
    addTearDown(() => o.stopAll('demo'));
    final first = o.runAll('demo');
    final second = o.runAll('demo');
    expect(await second, same(await first));
    expect(await o.runAll('demo'), isNot(same(await first)), reason: '끝난 뒤에는 새로 실행한다');
  });

  test('전체 실행 중에 전체 종료하면 아직 띄우지 않은 항목은 띄우지 않는다', () async {
    final o = orchestrator(Project(
      id: 'demo',
      name: 'demo',
      folderPath: tempProject(),
      registeredAt: DateTime(2026, 11, 17),
      config: const ProjectConfig(services: [
        ProcessService(id: 'a', command: ['sleep', '37'], ready: LogReady(pattern: 'never', timeout: _s5)),
        ProcessService(id: 'b', command: ['sleep', '38']),
      ]),
    ));
    addTearDown(() => o.stopAll('demo'));
    final running = o.runAll('demo');
    await Future<void>.delayed(_ms300);
    await o.stopAll('demo');
    final summary = await running;

    expect(summary.items.firstWhere((r) => r.item.serviceId == 'b').outcome, ItemOutcome.skipped);
    expect(o.stateOf(const ItemRef(projectId: 'demo', serviceId: 'b')), ItemState.stopped, reason: '대기 중으로 남지 않는다');
    expect(await count('sleep 37'), 0);
    expect(await count('sleep 38'), 0);
  });

  test('전체 실행은 차례를 기다리는 항목을 대기 중으로, 앞 항목이 실패하면 건너뜀으로 알린다', () async {
    final o = orchestrator(demo(tempProject(), api: 'echo boom >&2; exit 1'));
    addTearDown(() => o.stopAll('demo'));
    const web = ItemRef(projectId: 'demo', serviceId: 'web');
    final events = <ItemStateChanged>[];
    final sub = o.events.listen((e) => e is ItemStateChanged && e.item == web ? events.add(e) : null);
    await o.runAll('demo');
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(events.map((e) => e.state), [ItemState.waiting, ItemState.skipped]);
    expect(events.first.reason, 'api 준비를 기다리는 중');
    final api = o.causeOf(const ItemRef(projectId: 'demo', serviceId: 'api'));
    expect(api, isA<CommandFailed>().having((c) => c.exitCode, 'exitCode', 1));
    expect(api!.evidence, contains('boom'), reason: '근거 로그 줄(종료 코드 줄은 빼고)');
    expect(api.evidence.any((l) => l.contains('exit')), isFalse);
  });

  test('근거는 첫 오류 줄부터 빈 줄 없이 6줄이고, 지난 실행의 오류는 넣지 않는다', () async {
    // 처음에는 Node 처럼 오류 뒤에 긴 스택을, 두 번째에는 오류 표시 없는 한 줄만 찍는다.
    final o = orchestrator(demo(tempProject(),
        api: 'if [ -f ran ]; then echo plain; exit 1; fi; touch ran; echo before; '
            'echo "Error: Cannot find module"; echo; for i in 1 2 3 4 5 6 7 8; do echo "  at \$i"; done; exit 1'));
    const api = ItemRef(projectId: 'demo', serviceId: 'api');

    await o.start(api);
    expect(o.causeOf(api)!.evidence, ['Error: Cannot find module', '  at 1', '  at 2', '  at 3', '  at 4', '  at 5']);

    await o.start(api);
    expect(o.causeOf(api)!.evidence, ['plain']);
  });

  test('Compose 를 띄우는 중에 멈추면 up 이 늦게 끝나도 다시 내린다', () async {
    late _SlowStartLauncher launcher;
    final o = orchestrator(demo(tempProject()), launcher: (repo) => launcher = _SlowStartLauncher(repo));
    const db = ItemRef(projectId: 'demo', serviceId: 'db');
    final starting = o.start(db);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await o.stop(db);
    expect((await starting).reason, contains('멈췄어요'));
    expect(launcher.calls.last, 'stop');
  });

  test('전체 종료 직후 다시 전체 실행하면 이전 실행을 돌려주지 않고 새로 띄운다', () async {
    final o = orchestrator(Project(
      id: 'demo',
      name: 'demo',
      folderPath: tempProject(),
      registeredAt: DateTime(2026, 11, 17),
      config: const ProjectConfig(services: [
        ProcessService(
            id: 'a', command: ['sh', '-c', 'sleep 0.5; echo ok; exec sleep 41'], ready: LogReady(pattern: 'ok', timeout: _s5)),
      ]),
    ));
    addTearDown(() => o.stopAll('demo'));
    final first = o.runAll('demo');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await o.stopAll('demo');
    final second = o.runAll('demo');
    expect(second, isNot(same(first)));
    expect((await second).succeeded, isTrue);
    await first;
  });

  test('Compose 를 시작·멈춤·시작으로 빠르게 누르면 늦게 끝난 첫 시작이 새 컨테이너를 내리지 않는다', () async {
    late _SlowStartLauncher launcher;
    final o = orchestrator(demo(tempProject()), launcher: (repo) => launcher = _SlowStartLauncher(repo));
    const db = ItemRef(projectId: 'demo', serviceId: 'db');
    addTearDown(() => o.stop(db));
    final first = o.start(db);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await o.stop(db);
    final second = o.start(db);
    await first;
    expect((await second).outcome, ItemOutcome.ok);
    expect(launcher.calls, ['stop', 'start', 'start']);
  });

  test('앱을 다시 켠 뒤에도 전에 띄운 Compose 항목을 멈춘다', () async {
    final project = demo(tempProject());
    FakeItemLauncher? shared;
    ItemLauncher launcher(ProjectRepository repo) => shared ??= FakeItemLauncher(repo, reachable: {'storage'});
    const db = ItemRef(projectId: 'demo', serviceId: 'db');
    expect((await orchestrator(project, launcher: launcher).start(db)).outcome, ItemOutcome.ok);

    await orchestrator(project, launcher: launcher).stopAll('demo'); // 새로 켠 앱: 상태를 모른다
    final status = await shared!.status('demo', project.config!.services.first) as ComposeStatus;
    expect(status.containers, isEmpty);
  });

  test('연결됐던 원격 항목도 다시 시작하면 연결을 다시 확인한다', () async {
    late FakeItemLauncher launcher;
    final o = orchestrator(demo(tempProject()),
        launcher: (repo) => launcher = FakeItemLauncher(repo, reachable: {'storage'}));
    const storage = ItemRef(projectId: 'demo', serviceId: 'storage');
    expect((await o.start(storage)).outcome, ItemOutcome.ok);
    launcher.reachable.remove('storage');
    expect((await o.start(storage)).outcome, ItemOutcome.failed);
    expect(o.stateOf(storage), ItemState.disconnected);
  });

  test('띄운 뒤 설정에서 항목이 빠져도 멈출 수 있다', () async {
    late ProjectRepository repo;
    final project = demo(tempProject(), extra: [const ProcessService(id: 'x', command: ['sleep', '42'])]);
    final o = orchestrator(project, launcher: (r) => FakeItemLauncher(repo = r, reachable: {'storage'}));
    const x = ItemRef(projectId: 'demo', serviceId: 'x');
    expect((await o.start(x)).outcome, ItemOutcome.ok);

    await repo.updateProject(project.copyWith(config: const ProjectConfig(services: [])));
    expect((await o.stop(x)).outcome, ItemOutcome.ok);
    expect(await count('sleep 42'), 0);
  });

  test('포트 없는 항목이 같은 폴더에서 이미 돌고 있으면(터미널로 켬) 띄우지 않고 이미 켜져 있음으로 둔다', () async {
    final project = demo(tempProject(), extra: [const ProcessService(id: 'x', command: ['sleep', '43'])]);
    final o = orchestrator(project, processes: _AttachOnly(const Gone(), running: 777));
    const x = ItemRef(projectId: 'demo', serviceId: 'x');
    final r = await o.start(x);
    expect(r.outcome, ItemOutcome.ok, reason: '켜져 있는 건 맞으니 실패로 세지 않는다');
    expect(o.stateOf(x), ItemState.ready, reason: '홈 카드가 실행 중으로 세게');
    expect(o.externalPid(x), 777);
    expect((await o.stop(x)).outcome, ItemOutcome.skipped, reason: '포폴링이 띄운 게 아니라 끄지 않는다');
    expect(o.externalPid(x), 777);
    expect(await o.stillUp(), isEmpty, reason: '앱을 닫을 때 끌 목록에 넣지 않는다');
  });

  test('checkExternal: 화면을 열 때 터미널에서 켠 항목을 찾고, 꺼지면 중지로 돌린다', () async {
    final project = demo(tempProject(), extra: [const ProcessService(id: 'x', command: ['sleep', '44'])]);
    final launcher = _AttachOnly(const Gone(), running: 778);
    final o = orchestrator(project, processes: launcher);
    const x = ItemRef(projectId: 'demo', serviceId: 'x');
    await o.recheckOutside();
    expect(o.externalPid(x), 778);
    expect(o.outsideProcesses, contains((item: x, pid: 778)), reason: '사용량 패널이 이 PID 를 잰다');
    launcher.running = null;
    await o.checkExternal('demo');
    expect(o.stateOf(x), ItemState.stopped);
    expect(o.externalPid(x), isNull);
    expect(o.outsideProcesses, isEmpty);
  });

  test('checkExternal: 확인 중에 또 부르면 겹쳐 돌지 않고 끝난 뒤 한 번 더 본다(#268)', () async {
    final project = Project(
        id: 'demo',
        name: 'demo',
        folderPath: tempProject(),
        registeredAt: DateTime(2026, 12, 8),
        config: const ProjectConfig(services: [ProcessService(id: 'x', command: ['sleep', '46'])]));
    final launcher = _SlowFind();
    final o = orchestrator(project, processes: launcher);
    await Future.wait([o.checkExternal('demo'), o.checkExternal('demo'), o.checkExternal('demo')]);
    expect(launcher.calls, 2);
    expect(launcher.mostAtOnce, 1);
  });

  test('endOutside: 다시 찾아 PID 가 같을 때만 정상 종료 신호를 보내고, 꺼지면 중지로 둔다', () async {
    final project = demo(tempProject(), extra: [const ProcessService(id: 'x', command: ['sleep', '45'])]);
    final launcher = _AttachOnly(const Gone(), running: 779, endsOn: {false});
    final o = orchestrator(project, processes: launcher);
    const x = ItemRef(projectId: 'demo', serviceId: 'x');
    await o.recheckOutside();
    expect(await o.endOutside(x), OutsideEnd.ended);
    expect(launcher.signals, [(779, false)]);
    expect(o.stateOf(x), ItemState.stopped);
    expect(o.externalPid(x), isNull);
  });

  test('endOutside: 그사이 PID 가 바뀌었으면 신호를 보내지 않고, 정상 종료로 안 꺼지면 stillRunning 뒤 강제 종료', () async {
    final project = demo(tempProject(), extra: [const ProcessService(id: 'x', command: ['sleep', '46'])]);
    final launcher = _AttachOnly(const Gone(), running: 780, endsOn: {true});
    final o = orchestrator(project, processes: launcher, outsideEndWait: const Duration(milliseconds: 400));
    const x = ItemRef(projectId: 'demo', serviceId: 'x');
    await o.recheckOutside();
    launcher.running = 999; // PID 재사용: 같은 명령·폴더지만 다른 프로세스
    expect(await o.endOutside(x), OutsideEnd.changed);
    expect(launcher.signals, isEmpty, reason: '확인 창을 띄운 사이 바뀐 PID 에는 신호를 보내지 않는다');
    expect(o.externalPid(x), 999, reason: '다시 찾은 PID 로 화면을 고친다');

    expect(await o.endOutside(x), OutsideEnd.stillRunning);
    expect(o.externalPid(x), 999);
    expect(await o.endOutside(x, force: true), OutsideEnd.ended);
    expect(launcher.signals, [(999, false), (999, true)]);
  });

  test('containsSelf: 터미널에서 켠 항목이 이 포폴링을 켠 프로세스면 true, 아니거나 터미널 항목이 아니면 false', () async {
    final project = demo(tempProject(), extra: [const ProcessService(id: 'x', command: ['sleep', '48'])]);
    final launcher = _AttachOnly(const Gone(), running: 781);
    final o = orchestrator(project, processes: launcher);
    const x = ItemRef(projectId: 'demo', serviceId: 'x');
    expect(await o.containsSelf(x), isFalse, reason: '터미널에서 켠 항목이 아직 없다');
    await o.recheckOutside();
    expect(await o.containsSelf(x), isFalse);
    launcher.selfPids.add(781);
    expect(await o.containsSelf(x), isTrue);
  });

  test('endOutside: 터미널에서 켠 항목이 아니면 아무것도 하지 않는다', () async {
    final project = demo(tempProject(), extra: [const ProcessService(id: 'x', command: ['sleep', '47'])]);
    final launcher = _AttachOnly(const Gone());
    final o = orchestrator(project, processes: launcher);
    expect(await o.endOutside(const ItemRef(projectId: 'demo', serviceId: 'x')), OutsideEnd.changed);
    expect(launcher.signals, isEmpty);
  });

  group('목록에서 뺀 프로젝트 정리', () {
    const x = ItemRef(projectId: 'demo', serviceId: 'x');

    Project failing(String folder) => Project(
          id: 'demo',
          name: 'demo',
          folderPath: folder,
          registeredAt: DateTime(2026, 12, 3),
          config: ProjectConfig(services: [const ProcessService(id: 'x', command: ['no-such-tool-popoling'], ready: LogReady(pattern: 'x', timeout: _s5))]),
        );

    test('실패한 상태와 실행 기록을 비우고, 다시 등록하면 중지로 시작한다', () async {
      final store = tempStore();
      final logs = tempLogs();
      final o = orchestrator(failing(tempProject()), store: store, logs: logs);
      await o.runAll('demo');
      expect(o.stateOf(x), ItemState.startFailed);
      expect(await store.lastRun('demo'), isNotNull);
      final events = <RunEvent>[];
      final sub = o.events.listen(events.add);
      addTearDown(sub.cancel);

      await o.forgetProject('demo');

      expect(o.stateOf(x), ItemState.stopped);
      expect(o.causeOf(x), isNull);
      expect(await store.lastRun('demo'), isNull);
      expect(events.whereType<ItemStateChanged>().map((e) => e.state), contains(ItemState.stopped), reason: '열려 있는 화면도 바뀐다');
    });

    test('목록에서 빼면 알아서 비운다', () async {
      final repo = FakeProjectRepository(projects: [failing(tempProject())]);
      final store = tempStore();
      final o = orchestrator(failing(tempProject()), store: store, repo: repo);
      o.watchRemovedProjects();
      await o.runAll('demo');
      expect(o.stateOf(x), ItemState.startFailed);

      await repo.removeProject('demo');
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(o.stateOf(x), ItemState.stopped);
      expect(await store.lastRun('demo'), isNull);
    });

    test('떠 있는 항목이 있으면 비우지 않는다(전체 종료가 멈출 수 있어야 한다)', () async {
      final store = tempStore();
      final o = orchestrator(
          Project(
            id: 'demo',
            name: 'demo',
            folderPath: tempProject(),
            registeredAt: DateTime(2026, 12, 3),
            config: ProjectConfig(services: [const ProcessService(id: 'x', command: ['sleep', '45'])]),
          ),
          store: store);
      addTearDown(() => o.stopAll('demo'));
      await o.runAll('demo');
      expect(o.stateOf(x), ItemState.ready);

      await o.forgetProject('demo');

      expect(o.stateOf(x), ItemState.ready);
      expect(await store.lastRun('demo'), isNotNull);
    });
  });

  group('시작 취소·더 기다리기', () {
    /// a → b. b 는 a 가 준비돼야 시작한다.
    RunnerOrchestrator twoItems(ProcessService a, {String b = 'sleep 42', LogStore? logs}) {
      final o = orchestrator(logs: logs, Project(
        id: 'demo',
        name: 'demo',
        folderPath: tempProject(),
        registeredAt: DateTime(2026, 11, 28),
        config: ProjectConfig(services: [
          a,
          ProcessService(id: 'b', command: b.split(' '), dependsOn: const ['a']),
        ]),
      ));
      addTearDown(() => o.stopAll('demo'));
      return o;
    }

    const a = ItemRef(projectId: 'demo', serviceId: 'a');
    const b = ItemRef(projectId: 'demo', serviceId: 'b');
    const short = Duration(milliseconds: 300);
    const long = Duration(seconds: 2);

    test('전체 실행 중 시작 취소하면 남은 항목은 시작하지 않고 이미 시작한 항목도 멈춘다 (AT-27)', () async {
      final o = twoItems(const ProcessService(id: 'a', command: ['sleep', '41'], ready: LogReady(pattern: 'never', timeout: _s5)));
      final running = o.runAll('demo');
      await Future<void>.delayed(_ms300);
      await o.cancelRun('demo');
      final summary = await running.timeout(const Duration(seconds: 1));

      expect(summary.items.firstWhere((r) => r.item == b).outcome, ItemOutcome.skipped);
      expect(summary.items.firstWhere((r) => r.item == b).reason, contains('시작 취소'));
      expect(summary.items.map((r) => r.stoppedByUser), [true, true], reason: '내가 멈춘 것은 건너뜀이 아니라 중지(#274)');
      expect(o.stateOf(b), ItemState.stopped, reason: '대기 중으로 남지 않는다');
      expect(o.stateOf(a), ItemState.stopped, reason: '시작하던 항목도 멈춘다. 실패로 남지 않는다');
      expect(o.stateOf(a).isFailure, isFalse);
      expect(await count('sleep 41'), 0);
      expect(await count('sleep 42'), 0);
    });

    test('앞 항목을 직접 멈추면 뒤 항목은 실패가 아니라 중지 때문이라고 알린다(#274)', () async {
      final o = twoItems(const ProcessService(id: 'a', command: ['sleep', '41'], ready: LogReady(pattern: 'never', timeout: _s5)));
      final running = o.runAll('demo');
      await Future<void>.delayed(_ms300);
      await o.stop(a);
      final summary = await running.timeout(const Duration(seconds: 1));

      final first = summary.items.firstWhere((r) => r.item == a);
      expect(first.stoppedByUser, isTrue);
      expect(first.reason, '켜는 중에 중지를 눌러서 멈췄어요.');
      final next = summary.items.firstWhere((r) => r.item == b);
      expect(next.reason, 'a 항목을 중지해서 시작하지 않았어요.');
      expect(next.stoppedByUser, isFalse, reason: '직접 멈춘 항목이 아니라 건너뜀');
      expect(await o.lastRun('demo'), isNull, reason: '직접 멈춘 실행은 남기지 않는다');
    });

    test('켜는 중에 전체 종료를 누르면 누른 버튼 이름으로 알린다(#274)', () async {
      final o = twoItems(const ProcessService(id: 'a', command: ['sleep', '41'], ready: LogReady(pattern: 'never', timeout: _s5)));
      final running = o.runAll('demo');
      await Future<void>.delayed(_ms300);
      await o.stopAll('demo');
      final summary = await running.timeout(const Duration(seconds: 1));

      expect(summary.items.firstWhere((r) => r.item == a).reason, '켜는 중에 전체 종료를 눌러서 멈췄어요.');
      expect(summary.items.map((r) => r.stoppedByUser), [true, true]);
    });

    test('준비를 기다리는 중 전체 종료하면 시작하던 항목도 멈추고 남은 항목은 시작하지 않는다', () async {
      final o = twoItems(const ProcessService(id: 'a', command: ['sleep', '41'], ready: LogReady(pattern: 'never', timeout: _s5)));
      final running = o.runAll('demo');
      await Future<void>.delayed(_ms300);
      await o.stopAll('demo');
      final summary = await running.timeout(const Duration(seconds: 1));

      expect(summary.items.firstWhere((r) => r.item == b).reason, contains('전체 종료'));
      expect(summary.items.map((r) => r.stoppedByUser), [true, true]);
      expect(o.stateOf(a), ItemState.stopped);
      expect(o.stateOf(a).isFailure, isFalse);
      expect(o.liveProcesses, isEmpty);
    });

    test('시작 취소해도 전체 실행 전에 이미 떠 있던 항목은 그대로 둔다', () async {
      final o = twoItems(const ProcessService(id: 'a', command: ['sleep', '44'], ready: LogReady(pattern: 'never', timeout: _s5)));
      // a 를 먼저 띄워 둔다(준비 조건을 못 채워 running). 전체 실행은 a 를 새로 시작한 게 아니다.
      unawaited(o.start(a));
      await Future<void>.delayed(_ms300);
      expect(o.stateOf(a), ItemState.running);
      final running = o.runAll('demo');
      await Future<void>.delayed(_ms300);
      await o.cancelRun('demo');
      await running.timeout(const Duration(seconds: 1));
      expect(o.stateOf(a), ItemState.running);
      expect(await count('sleep 44'), 1);
    });

    test('시작 취소 직후 다시 전체 실행하면 새로 실행한다', () async {
      final o = twoItems(const ProcessService(id: 'a', command: ['sleep', '43'], ready: LogReady(pattern: 'never', timeout: _s5)));
      final first = o.runAll('demo');
      await Future<void>.delayed(_ms300);
      await o.cancelRun('demo');
      final second = o.runAll('demo');
      expect(second, isNot(same(first)));
      await first;
      await o.stopAll('demo');
      await second;
    });

    test('준비 시간 초과 뒤 더 기다리면 그사이 준비되고 건너뛴 항목을 이어서 시작한다 (AT-05)', () async {
      // 시간 대신 신호 파일로 순서를 정한다. 느린 CI 에서는 띄우는 데만 수백 ms 가 걸려 sleep 으로는 창을 놓친다.
      final go = File('${tempProject()}/go');
      final o = twoItems(ProcessService(id: 'a', command: afterFile(go, 'echo up; exec sleep 30'), ready: const LogReady(pattern: 'up', timeout: long)));
      await o.runAll('demo');
      expect(o.stateOf(a), ItemState.readyTimeout);
      expect(o.stateOf(b), ItemState.skipped);

      go.createSync();
      final r = await o.waitLonger(a);
      expect(r.outcome, ItemOutcome.ok, reason: r.reason);
      expect(o.stateOf(a), ItemState.ready);
      expect(o.stateOf(b), ItemState.ready);
    });

    test('준비 시간을 넘긴 뒤 누르기 전에 준비 로그가 나왔으면 바로 준비 완료', () async {
      final go = File('${tempProject()}/go');
      final logs = tempLogs();
      final o = twoItems(logs: logs, ProcessService(id: 'a', command: afterFile(go, 'echo up; exec sleep 30'), ready: const LogReady(pattern: 'up', timeout: short)));
      await o.runAll('demo');
      go.createSync();
      await logged(logs, a, 'up');
      expect(o.stateOf(a), ItemState.readyTimeout, reason: '사용자가 누르기 전에는 그대로');
      final r = await o.waitLonger(a).timeout(const Duration(milliseconds: 200));
      expect(r.outcome, ItemOutcome.ok);
      expect(o.stateOf(b), ItemState.ready);
    });

    test('근거 로그를 읽는 사이에 준비 로그가 나와도 놓치지 않는다', () async {
      final dir = Directory.systemTemp.createTempSync('popoling_logs_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final go = File('${tempProject()}/go');
      final o = twoItems(
          logs: _SlowTailLogs(() async => dir, go: go, item: a),
          ProcessService(id: 'a', command: afterFile(go, 'echo up; exec sleep 30'), ready: const LogReady(pattern: 'up', timeout: short)));
      await o.runAll('demo'); // 시간을 넘긴 뒤 근거를 읽는 동안 'up' 이 나온다
      expect(o.stateOf(a), ItemState.readyTimeout);
      final r = await o.waitLonger(a).timeout(const Duration(milliseconds: 200));
      expect(r.outcome, ItemOutcome.ok);
    });

    test('더 기다려도 준비되지 않으면 다시 준비 시간 초과이고 프로세스는 남는다', () async {
      final o = twoItems(const ProcessService(id: 'a', command: ['sleep', '44'], ready: LogReady(pattern: 'never', timeout: short)));
      await o.runAll('demo');
      final r = await o.waitLonger(a);
      expect(r.cause, isA<ReadyTimeout>());
      expect(o.stateOf(a), ItemState.readyTimeout);
      expect(o.stateOf(b), ItemState.skipped);
      expect(await count('sleep 44'), 1);
    });

    test('더 기다리는 중에 멈추면 중지로 끝나고 실패로 덮어쓰지 않는다', () async {
      final o = twoItems(const ProcessService(id: 'a', command: ['sleep', '45'], ready: LogReady(pattern: 'never', timeout: short)));
      await o.runAll('demo');
      final waiting = o.waitLonger(a);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(o.stateOf(a), ItemState.running);
      expect((await o.stop(a)).outcome, ItemOutcome.ok);
      await waiting;
      await Future<void>.delayed(_ms300);
      expect(o.stateOf(a), ItemState.stopped);
      expect(await count('sleep 45'), 0);
    });

    test('더 기다리는 중에 비정상 종료하면 멈춤', () async {
      final go = File('${tempProject()}/go');
      final o = twoItems(ProcessService(id: 'a', command: afterFile(go, 'exit 3'), ready: const LogReady(pattern: 'never', timeout: long)));
      await o.runAll('demo');
      final waiting = o.waitLonger(a);
      go.createSync(); // 더 기다리기를 누른 뒤에 끝나게
      final r = await waiting;
      expect(r.cause, isA<Crashed>().having((c) => c.exitCode, 'exitCode', 3));
      expect(o.stateOf(a), ItemState.crashed);
    });
  });

  test('Docker 가 꺼져 있으면 전체 실행은 아무 항목도 시작하지 않고, 켜면 다시 실행된다 (AT-08)', () async {
    final env = FakeEnvChecker(dockerRunning: false);
    final o = orchestrator(demo(tempProject()), env: env);
    addTearDown(() => o.stopAll('demo'));
    final s = await o.runAll('demo');
    String? why(RunSummary s, String id) => s.items.firstWhere((r) => r.item.serviceId == id).reason;
    expect(s.items.map((r) => r.outcome), everyElement(ItemOutcome.skipped));
    expect(why(s, 'db'), '시작할 수 없음 · Docker 데몬 미실행');
    expect(why(s, 'web'), 'db 항목을 먼저 시작해야 해요');
    for (final id in ['db', 'api', 'web', 'storage']) {
      expect(o.stateOf(ItemRef(projectId: 'demo', serviceId: id)), ItemState.stopped, reason: '$id 는 중지 그대로');
    }
    expect(o.dockerDown('demo'), isTrue);

    env.dockerRunning = true;
    expect((await o.start(const ItemRef(projectId: 'demo', serviceId: 'db'))).outcome, ItemOutcome.ok);
    expect(o.dockerDown('demo'), isFalse, reason: 'Docker 를 켜고 db 만 켜도 풀린다');
    expect((await o.runAll('demo')).succeeded, isTrue);
  });

  test('Docker 가 꺼져 있으면 항목별 시작도 시작 실패 없이 건너뛴다 (AT-08, #303)', () async {
    final env = FakeEnvChecker(dockerRunning: false);
    final o = orchestrator(demo(tempProject()), env: env);
    addTearDown(() => o.stopAll('demo'));
    const db = ItemRef(projectId: 'demo', serviceId: 'db');
    final r = await o.start(db);
    expect(r.outcome, ItemOutcome.skipped);
    expect(r.reason, '시작할 수 없음 · Docker 데몬 미실행');
    expect(o.stateOf(db), ItemState.stopped, reason: '시작 실패가 아니라 중지 그대로');
    expect(await o.dockerOff(), isTrue);
    env.dockerRunning = true;
    expect((await o.start(db)).outcome, ItemOutcome.ok);
    expect(await o.dockerOff(), isFalse);
  });

  test('앱을 다시 켜도 마지막 전체 실행이 Docker 꺼짐으로 막혔으면 그대로 알린다 (AT-08)', () async {
    final store = tempStore();
    final project = demo(tempProject());
    final before = orchestrator(project, env: FakeEnvChecker(dockerRunning: false), store: store);
    await before.runAll('demo');
    final after = orchestrator(project, store: store);
    expect(after.dockerDown('demo'), isFalse);
    final events = <RunEvent>[];
    after.events.listen(events.add);
    await after.recover();
    await Future<void>.delayed(Duration.zero);
    expect(after.dockerDown('demo'), isTrue);
    expect(events.whereType<ItemStateChanged>().where((e) => e.item.projectId == 'demo'), isNotEmpty, reason: '열린 화면이 다시 그리게 알린다');
  });

  group('Docker 항목 (#178)', () {
    const db = ComposeService(id: 'db', file: './docker-compose.yml', services: ['db']);
    const api = ComposeService(id: 'api', file: './docker-compose.yml', services: ['api'], dependsOn: ['db']);
    const dbRef = ItemRef(projectId: 'demo', serviceId: 'db');
    const apiRef = ItemRef(projectId: 'demo', serviceId: 'api');
    Project compose(String folder) => Project(
        id: 'demo', name: 'demo', folderPath: folder, registeredAt: DateTime(2026, 12, 2),
        config: const ProjectConfig(services: [db, api]));

    test('이미지를 새로 만들어야 하면 시작 중에 "이미지 만드는 중"을 알린다', () async {
      final o = orchestrator(compose(tempProject()), launcher: (r) => _DependsOnLauncher(r, db));
      final starting = <String?>[];
      final sub = o.events.listen((e) {
        if (e case ItemStateChanged(:final item, state: ItemState.starting, :final reason) when item == apiRef) starting.add(reason);
      });
      expect((await o.start(apiRef)).outcome, ItemOutcome.ok);
      await sub.cancel();
      expect(starting.last, contains('이미지 만드는 중'));
    });

    test('함께 켜진 같은 compose 파일의 항목은 실행 중을 거쳐 준비 완료가 되고, 끌 수 있다', () async {
      late _DependsOnLauncher launcher;
      final o = orchestrator(compose(tempProject()), launcher: (r) => launcher = _DependsOnLauncher(r, db));
      final dbEvents = <(ItemState, String?)>[];
      final ready = Completer<void>();
      final sub = o.events.listen((e) {
        if (e case ItemStateChanged(:final item, :final state, :final reason) when item == dbRef) {
          dbEvents.add((state, reason));
          if (state == ItemState.ready && !ready.isCompleted) ready.complete();
        }
      });
      await o.start(apiRef);
      await ready.future.timeout(_s5);
      await sub.cancel();
      expect(dbEvents.first, (ItemState.running, 'api 와 함께 켜졌어요'));
      expect((await o.stop(dbRef)).outcome, ItemOutcome.ok);
      expect(((await launcher.status('demo', db)) as ComposeStatus).containers, isEmpty);
    });

    test('[다시 빌드하고 시작]은 켜져 있어도 이미지를 다시 만들고 준비 완료가 된다', () async {
      late _DependsOnLauncher launcher;
      final o = orchestrator(compose(tempProject()), launcher: (r) => launcher = _DependsOnLauncher(r, db));
      await o.start(apiRef);
      launcher.needsBuildIds.add('api'); // 코드를 고쳐 다시 만들어야 한다
      expect((await o.rebuildAndStart(apiRef)).outcome, ItemOutcome.ok);
      expect(launcher.needsBuildIds, isEmpty, reason: 'rebuildAndStart 를 불렀다');
      expect(o.stateOf(apiRef), ItemState.ready);
    });
  });

  group('프로세스 항목', () {
    Future<(RunnerOrchestrator, ItemRef)> setUpItem(ProcessService service, {PortProbe? ports, RuntimeQuery? runtime}) async {
      final o = orchestrator(demo(tempProject(), extra: [service]), ports: ports, runtime: runtime);
      final item = ItemRef(projectId: 'demo', serviceId: service.id);
      addTearDown(() => o.stop(item));
      return (o, item);
    }

    test('쓸 포트를 다른 프로그램이 쓰고 있으면 시작하지 않고 포트 사용 중', () async {
      final (o, item) = await setUpItem(
        const ProcessService(id: 'x', command: ['sleep', '30'], ports: [8080]),
        ports: FakePortProbe(inUse: [const PortInUse(8080, pid: 99, processName: 'java')]),
      );
      final r = await o.start(item);
      expect(r.outcome, ItemOutcome.failed);
      expect(r.reason, allOf(contains('8080'), contains('java')));
      expect(o.stateOf(item), ItemState.portBusy);
    });

    test('쓸 포트를 내가 띄운 다른 프로젝트 항목이 쓰고 있으면 그 항목을 알린다 (AT-17)', () async {
      const owner = ItemRef(projectId: 'shop-clone', serviceId: 'web');
      final (o, item) = await setUpItem(
        const ProcessService(id: 'x', command: ['sleep', '30'], ports: [5173]),
        ports: FakePortProbe(inUse: [const PortInUse(5173, pid: 4321, processName: 'node')]),
        runtime: FakeRuntimeQuery(owned: [(port: 5173, pid: 4321, item: owner)]),
      );
      final r = await o.start(item);
      expect(r.outcome, ItemOutcome.failed);
      expect(r.reason, '포트 5173 를 shop-clone / web 항목이 쓰고 있어요.');
      expect(o.stateOf(item), ItemState.portBusy);
      expect(r.cause, isA<PortBusy>().having((c) => c.owner, 'owner', owner).having((c) => c.usage.port, 'port', 5173));
    });

    test('포트를 쓰는 프로그램을 아직 찾을 수 없는 OS 면 포트 확인을 건너뛰고 시작한다', () async {
      final (o, item) = await setUpItem(
        const ProcessService(id: 'x', command: ['sleep', '34'], ports: [8080]),
        ports: _NoWhoUsesPortProbe(),
      );
      expect((await o.start(item)).outcome, ItemOutcome.ok);
    });

    test('실행 중에 프로젝트를 목록에서 빼도 띄운 프로세스를 멈출 수 있다', () async {
      final o = orchestrator(demo(tempProject(), extra: [const ProcessService(id: 'x', command: ['sleep', '35'])]));
      const item = ItemRef(projectId: 'demo', serviceId: 'x');
      addTearDown(() => o.stop(item).catchError((_) => ItemResult(item: item, outcome: ItemOutcome.ok)));
      expect((await o.start(item)).outcome, ItemOutcome.ok);
      await (o.projects() as FakeProjectRepository).removeProject('demo');

      final summary = await o.stopAll('demo');
      expect(summary.items.single.outcome, ItemOutcome.ok);
      expect(await count('sleep 35'), 0);
      await expectLater(o.stopAll('demo'), throwsA(isA<ProjectNotFoundException>()), reason: '띄운 게 없으면 약속대로 예외');
    });

    test('작업 폴더가 프로젝트 폴더 밖이면 시작하지 않는다', () async {
      final (o, item) = await setUpItem(const ProcessService(id: 'x', command: ['sleep', '30'], cwd: '..'));
      final r = await o.start(item);
      expect(r.outcome, ItemOutcome.failed);
      expect(r.reason, contains('프로젝트 폴더 밖'));
    });

    test('.env 파일이 없으면 시작 실패 · .env 없음', () async {
      final (o, item) = await setUpItem(const ProcessService(id: 'x', command: ['sleep', '30'], envFile: 'api/.env'));
      final r = await o.start(item);
      expect(o.stateOf(item), ItemState.startFailed);
      expect(r.cause, isA<EnvFileMissing>().having((c) => c.path, 'path', 'api/.env'));
    });

    test('명령을 찾을 수 없으면 시작 실패 · 도구 없음', () async {
      final (o, item) = await setUpItem(
          const ProcessService(id: 'x', command: ['no-such-tool-popoling'], ready: LogReady(pattern: 'x', timeout: _s5)));
      final r = await o.start(item);
      expect(o.stateOf(item), ItemState.startFailed);
      expect(r.cause, isA<ToolMissing>().having((c) => c.tool, 'tool', 'no-such-tool-popoling'));
    });

    test('.env 값과 env 를 넘기고, env 가 .env 를 덮어쓴다', () async {
      final folder = tempProject();
      File('$folder/.env').writeAsStringSync('# 주석\nSECRET="from-file"\nMODE=file\n');
      final o = orchestrator(demo(folder, extra: [
        const ProcessService(
          id: 'x',
          command: ['sh', '-c', r'echo "$SECRET $MODE"; exec sleep 30'],
          envFile: '.env',
          env: {'MODE': 'yaml'},
          // 앱은 중계가 가린 줄을 받는다. SECRET 이 .env 값(from-file)이라 가려지고, MODE 는 env 가 덮어썼다.
          ready: LogReady(pattern: r'^\*\*\*\* yaml$', timeout: _s5),
        ),
      ]));
      const item = ItemRef(projectId: 'demo', serviceId: 'x');
      addTearDown(() => o.stop(item));
      expect((await o.start(item)).outcome, ItemOutcome.ok);
    });

    test('실행한 항목의 출력을 .env 값을 가려 로그 파일에 남긴다', () async {
      final folder = tempProject();
      File('$folder/.env').writeAsStringSync('SECRET=hunter2\n');
      final logs = tempLogs();
      final o = orchestrator(
          demo(folder, extra: [
            const ProcessService(
              id: 'x',
              command: ['sh', '-c', r'echo "pw=$SECRET"; echo oops >&2; echo Started; exec sleep 30'],
              envFile: '.env',
              ready: LogReady(pattern: 'Started', timeout: _s5),
            ),
          ]),
          logs: logs);
      const item = ItemRef(projectId: 'demo', serviceId: 'x');
      expect((await o.start(item)).outcome, ItemOutcome.ok);
      await o.stop(item);
      final file = await logs.fileOf(item);
      var text = '';
      for (var i = 0; i < 50 && !text.contains('out | Started'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        text = file.existsSync() ? file.readAsStringSync() : '';
      }
      expect(text, contains('out | pw=****'));
      expect(text, contains('err | oops'));
      expect(text, contains('out | Started'));
      expect(text, isNot(contains('hunter2')));
    });

    test('로그 폴더를 쓸 수 없어도 항목은 시작된다', () async {
      final blocker = File('${tempProject()}/not_a_dir')..writeAsStringSync('x');
      final o = orchestrator(
          demo(tempProject(), extra: [const ProcessService(id: 'x', command: ['sleep', '36'])]),
          logs: LogStore(() async => Directory(blocker.path)));
      const item = ItemRef(projectId: 'demo', serviceId: 'x');
      addTearDown(() => o.stop(item));
      expect((await o.start(item)).outcome, ItemOutcome.ok);
    });

    test('준비 완료 뒤 스스로 비정상 종료하면 실패와 종료 코드를 알린다', () async {
      final (o, item) = await setUpItem(
          const ProcessService(id: 'x', command: ['sh', '-c', 'echo ready; sleep 0.3; exit 2'], ready: LogReady(pattern: 'ready')));
      final failed = o.events.firstWhere((e) => e is ItemStateChanged && e.item == item && e.state == ItemState.crashed);
      expect((await o.start(item)).outcome, ItemOutcome.ok);
      final crashed = (await failed) as ItemStateChanged;
      expect(crashed.exitCode, 2);
      expect(crashed.cause, isA<Crashed>().having((c) => c.exitCode, 'exitCode', 2));
      expect(o.causeOf(item), same(crashed.cause));
    });

    test('준비 시간을 넘기면 실패지만 프로세스는 남겨 두고, 멈추면 그룹째 멈춘다', () async {
      final (o, item) = await setUpItem(const ProcessService(
          id: 'x', command: ['sh', '-c', 'sleep 30'], ready: LogReady(pattern: 'never', timeout: Duration(milliseconds: 300))));
      final r = await o.start(item);
      expect(r.outcome, ItemOutcome.failed);
      expect(r.reason, contains('준비 시간'));
      expect(o.stateOf(item), ItemState.readyTimeout);
      expect(r.cause, isA<ReadyTimeout>().having((c) => c.timeout, 'timeout', const Duration(milliseconds: 300)));

      final stopped = await o.stop(item);
      expect(stopped.outcome, ItemOutcome.ok);
      expect(o.stateOf(item), ItemState.stopped);
    });

    test('준비 시간 초과 뒤 스스로 비정상 종료하면 멈춤', () async {
      final (o, item) = await setUpItem(const ProcessService(
          id: 'x', command: ['sh', '-c', 'sleep 0.6; exit 3'], ready: LogReady(pattern: 'never', timeout: Duration(milliseconds: 300))));
      final crashed = o.events.firstWhere((e) => e is ItemStateChanged && e.item == item && e.state == ItemState.crashed);
      expect((await o.start(item)).cause, isA<ReadyTimeout>());
      final e = (await crashed.timeout(_s5)) as ItemStateChanged;
      expect(e.cause, isA<Crashed>().having((c) => c.exitCode, 'exitCode', 3));
      expect(o.stateOf(item), ItemState.crashed);
    });

    test('같은 항목을 동시에 두 번 시작해도 프로세스는 하나만 띄운다', () async {
      final (o, item) = await setUpItem(const ProcessService(
          id: 'x', command: ['sh', '-c', 'echo ready; exec sleep 31'], ports: [4321], ready: LogReady(pattern: 'ready', timeout: _s5)));
      final results = await Future.wait([o.start(item), o.start(item)]);
      expect(results.map((r) => r.outcome), [ItemOutcome.ok, ItemOutcome.ok], reason: '두 번째는 진행 중인 시작을 같이 기다린다');
      expect(await count('sleep 31'), 1);
      await o.stop(item);
      expect(await count('sleep 31'), 0);
    });

    test('준비 시간을 넘긴 실행을 다시 시작하면 이전 실행을 먼저 멈춘 뒤 포트를 확인한다', () async {
      const item = ItemRef(projectId: 'demo', serviceId: 'x');
      late RunnerOrchestrator o;
      final probe = _RecordingPortProbe(() => o.stateOf(item));
      o = orchestrator(
          demo(tempProject(), extra: [
            const ProcessService(id: 'x', command: ['sleep', '33'], ports: [3000], ready: LogReady(pattern: 'never', timeout: _ms300)),
          ]),
          ports: probe);
      addTearDown(() => o.stop(item));

      expect((await o.start(item)).outcome, ItemOutcome.failed);
      expect(await count('sleep 33'), 1, reason: '준비 시간을 넘겨도 자동으로 멈추지 않는다');
      expect((await o.start(item)).reason, contains('준비 시간'), reason: '포트 사용 중으로 막히지 않는다');
      expect(probe.seen, [ItemState.stopped, ItemState.stopped]);
      expect(await count('sleep 33'), 1, reason: '이전 실행은 멈추고 새로 하나만 남는다');
    });

    test('준비를 기다리는 중에 멈추면 멈춤으로 끝나고 실패로 덮어쓰지 않는다', () async {
      final (o, item) =
          await setUpItem(const ProcessService(id: 'x', command: ['sleep', '34'], ready: LogReady(pattern: 'never', timeout: _s5)));
      final states = <ItemState>[];
      o.events.listen((e) {
        if (e is ItemStateChanged && e.item == item) states.add(e.state);
      });

      final starting = o.start(item);
      await Future<void>.delayed(_ms300);
      expect((await o.stop(item)).outcome, ItemOutcome.ok);
      final r = await starting;
      await Future<void>.delayed(_ms300);

      expect(r.reason, contains('멈췄어요'));
      expect(o.stateOf(item), ItemState.stopped);
      expect(states, isNot(contains(ItemState.failed)));
      expect(await count('sleep 34'), 0);
    });

    test('준비 조건이 잘못돼 확인할 수 없으면 실패하고 띄운 프로세스를 남기지 않는다', () async {
      final (o, item) = await setUpItem(const ProcessService(id: 'x', command: ['sleep', '40'], ready: LogReady(pattern: '(')));
      final r = await o.start(item);
      expect(r.outcome, ItemOutcome.failed);
      expect(r.reason, contains('정규식'));
      expect(await count('sleep 40'), 0);
    });

    test('띄운 명령이 서버를 남기고 먼저 끝나도 포트가 열리면 준비 완료', () async {
      final ports = FakePortProbe();
      final (o, item) = await setUpItem(
          const ProcessService(
              id: 'x',
              command: ['sh', '-c', 'sleep 39 & exit 0'],
              ready: PortReady(port: 5999, timeout: _s5, interval: Duration(milliseconds: 50))),
          ports: ports);
      Timer(const Duration(milliseconds: 1500), () => ports.inUse[5999] = const PortInUse(5999));
      expect((await o.start(item)).outcome, ItemOutcome.ok);
    });

    test('띄운 명령이 자식을 남기고 먼저 끝나도 멈추면 자식까지 멈춘다', () async {
      final (o, item) = await setUpItem(const ProcessService(id: 'x', command: ['sh', '-c', 'sleep 35 & exit 0']));
      expect((await o.start(item)).outcome, ItemOutcome.ok);
      await Future<void>.delayed(_ms300);
      expect(await count('sleep 35'), 1);

      expect((await o.stop(item)).outcome, ItemOutcome.ok);
      expect(await count('sleep 35'), 0);
    });
  });

  test('멈추다 예상 못 한 예외가 나도 결과로 알리고 종료 중에 머물지 않는다', () async {
    final o = orchestrator(demo(tempProject()), launcher: _BrokenStopLauncher.new);
    const db = ItemRef(projectId: 'demo', serviceId: 'db');
    expect((await o.start(db)).outcome, ItemOutcome.ok);

    final r = await o.stop(db);
    expect(r.outcome, ItemOutcome.failed);
    expect(r.reason, contains('멈추지 못했어요'));
    expect(o.stateOf(db), ItemState.failed);
  });

  group('실행 기록', () {
    test('마지막 전체 실행 결과는 앱을 다시 켜도 남는다', () async {
      final dir = Directory.systemTemp.createTempSync('popoling_runtime_');
      addTearDown(() => dir.deleteSync(recursive: true));
      RuntimeStore store() => RuntimeStore(() async => File('${dir.path}/runtime.json'));
      final project = demo(tempProject());
      final o = orchestrator(project, store: store());
      addTearDown(() => o.stopAll('demo'));
      final summary = await o.runAll('demo');

      final again = await orchestrator(project, store: store()).lastRun('demo');
      expect(again!.startedAt, summary.startedAt);
      expect(again.items.map((r) => (r.item, r.outcome)), summary.items.map((r) => (r.item, r.outcome)));
    });

    test('띄운 프로세스를 기록하고, 멈추면 기록에서 뺀다', () async {
      final store = tempStore();
      final o = orchestrator(demo(tempProject(), extra: [const ProcessService(id: 'x', command: ['sleep', '37'])]),
          store: store);
      const item = ItemRef(projectId: 'demo', serviceId: 'x');
      addTearDown(() => o.stop(item));
      await o.start(item);
      final record = (await store.processes()).single;
      expect(record.item, item);
      expect(record.pid, o.liveProcesses.single.process.pid);
      expect(record.command, ['sleep', '37']);
      expect(record.appRunId, store.appRunId);

      await o.stop(item);
      expect(await store.processes(), isEmpty);
    });
  });

  group('앱 재시작 후 복구', () {
    const x = ItemRef(projectId: 'demo', serviceId: 'x');
    Project withX() => demo(tempProject(), extra: [const ProcessService(id: 'x', command: ['sh', '-c', 'sleep 30 & wait'])]);

    /// 앱을 다시 켜기 전 실행이 남긴 [x] 의 기록.
    Future<RuntimeStore> storeWithOldRecord() async {
      final store = tempStore();
      await store.putProcess(ProcessRecord(
          item: x, pid: 4242, pgid: 4242, command: const ['sh'], startedAt: DateTime(2026, 11, 22), appRunId: 'old'));
      return store;
    }

    test('앱을 다시 켜면 증명된 프로세스를 실행 중으로 되살리고 멈출 수 있다 (AT-06)', () async {
      final dir = Directory.systemTemp.createTempSync('popoling_recover_');
      addTearDown(() => dir.deleteSync(recursive: true));
      RuntimeStore store() => RuntimeStore(() async => File('${dir.path}/runtime.json'));
      final project = withX();
      final logs = tempLogs();
      final before = orchestrator(project, store: store(), logs: logs);
      expect((await before.start(x)).outcome, ItemOutcome.ok);
      final pid = before.liveProcesses.single.process.pid;
      addTearDown(() => Process.run('kill', ['-KILL', '--', '-$pid']));

      // 기록은 비동기로 써진다. 파일에 남을 때까지 기다린다(실제 재시작은 몇 초 뒤라 상관없다).
      for (var i = 0; i < 50 && (await store().processes()).isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final after = orchestrator(project, store: store(), logs: logs); // 다시 켠 앱
      final states = <ItemState>[];
      after.events.where((e) => e is ItemStateChanged).cast<ItemStateChanged>().listen((e) => states.add(e.state));
      await after.recover();
      expect(after.stateOf(x), ItemState.ready);
      expect(states, [ItemState.running, ItemState.ready]);
      expect(after.liveProcesses.single.process.pid, pid);
      expect((await store().processes()).single.appRunId, isNot('old'));

      expect((await after.stop(x)).outcome, ItemOutcome.ok);
      expect((await Process.run('kill', ['-0', '--', '-$pid'])).exitCode, isNot(0), reason: '그룹째 멈췄다');
    });

    test('증명되지 않은 기록은 확인 불가이고 멈추지 않는다 (AT-07)', () async {
      final store = await storeWithOldRecord();
      final o = orchestrator(withX(), store: store, processes: _AttachOnly(const Unverified()));
      await o.recover();
      expect(o.stateOf(x), ItemState.unknown);
      final r = await o.stop(x);
      expect(r.outcome, ItemOutcome.failed);
      expect(o.stateOf(x), ItemState.unknown, reason: '멈춘 척하지 않는다');
      expect(await o.stopAll('demo'), isA<RunSummary>());
      expect(o.stateOf(x), ItemState.unknown);
      expect((await store.processes()).single.pid, 4242, reason: '기록은 남긴다');
    });

    test('확인 불가 항목은 기록의 PID 를 알려 주고, forget 은 기록만 지우고 중지로 둔다 (#102)', () async {
      final store = await storeWithOldRecord();
      final o = orchestrator(withX(), store: store, processes: _AttachOnly(const Unverified()));
      await o.recover();
      expect(o.unknownPid(x), 4242);

      await o.forget(x);
      expect(o.stateOf(x), ItemState.stopped);
      expect(o.unknownPid(x), isNull);
      expect(await store.processes(), isEmpty);
    });

    test('forget 은 확인 불가가 아닌 항목의 기록을 건드리지 않는다', () async {
      final store = await storeWithOldRecord();
      final fake = _FakeRunning();
      final o = orchestrator(withX(), store: store, processes: _AttachOnly(Attached(fake)));
      await o.recover();
      await o.forget(x);
      expect(o.stateOf(x), isNot(ItemState.stopped));
      expect(await store.processes(), isNotEmpty);
    });

    test('끝난 기록은 지우고 중지로 둔다', () async {
      final store = await storeWithOldRecord();
      final o = orchestrator(withX(), store: store, processes: _AttachOnly(const Gone()));
      await o.recover();
      expect(o.stateOf(x), ItemState.stopped);
      expect(await store.processes(), isEmpty);
    });

    test('설정에서 항목이 빠졌으면 확인 불가로 둔다', () async {
      final store = await storeWithOldRecord();
      final fake = _FakeRunning();
      final o = orchestrator(demo(tempProject()), store: store, processes: _AttachOnly(Attached(fake)));
      await o.recover();
      expect(o.stateOf(x), ItemState.unknown);
      expect(fake.stopped, isFalse);
    });

    test('되살린 항목이 끝나면 로그의 종료 코드로 상태를 바꾼다', () async {
      final store = await storeWithOldRecord();
      final logs = tempLogs();
      final fake = _FakeRunning();
      final o = orchestrator(withX(), store: store, logs: logs, processes: _AttachOnly(Attached(fake)));
      await o.recover();
      expect(o.stateOf(x), ItemState.ready);

      final log = await logs.fileOf(x);
      log.parent.createSync(recursive: true);
      log.writeAsStringSync('${endLine(2)}\n');
      final failed = o.events.where((e) => e is ItemStateChanged).cast<ItemStateChanged>().firstWhere((e) => e.state == ItemState.crashed);
      fake.finish();
      expect((await failed).exitCode, 2);
      expect(await store.processes(), isEmpty);
    });

    test('프로젝트 목록을 못 읽어도 복구는 예외 없이 끝난다', () async {
      final o = RunnerOrchestrator(
        projects: () => throw StateError('아직 준비 안 됨'),
        launcher: () => throw StateError('아직 준비 안 됨'),
        ports: () => FakePortProbe(),
        http: () => FakeHttpProbe(),
        runtime: () => FakeRuntimeQuery(),
        processes: _AttachOnly(const Gone()),
        logs: tempLogs(),
        store: tempStore(),
      );
      await o.recover();
    });

    test('앱을 다시 켜면 떠 있는 Compose 항목을 되살리고 준비까지 확인해 준비 완료로 바꾼다', () async {
      final project = demo(tempProject());
      FakeItemLauncher? shared;
      ItemLauncher launcher(ProjectRepository repo) => shared ??= FakeItemLauncher(repo, reachable: {'storage'});
      const db = ItemRef(projectId: 'demo', serviceId: 'db');
      expect((await orchestrator(project, launcher: launcher).start(db)).outcome, ItemOutcome.ok);

      final after = orchestrator(project, launcher: launcher);
      final ready = after.events.where((e) => e is ItemStateChanged).cast<ItemStateChanged>().firstWhere((e) => e.item == db && e.state == ItemState.ready);
      await after.recover();
      await ready.timeout(const Duration(seconds: 5));
      expect(after.stateOf(db), ItemState.ready);
      expect(after.stateOf(const ItemRef(projectId: 'demo', serviceId: 'api')), ItemState.stopped);
    });
  });

  group('모바일 flutter run', () {
    const app = ItemRef(projectId: 'demo', serviceId: 'app');

    /// `android/` 가 있는 폴더와, 받은 인자를 찍는 가짜 `flutter`.
    Project mobileProject() {
      final folder = tempProject();
      Directory('$folder/android').createSync();
      final flutter = File('$folder/flutter')..writeAsStringSync('#!/bin/sh\necho "\$@"\necho "Flutter run key commands."\nexec sleep 30\n');
      Process.runSync('chmod', ['+x', flutter.path]);
      return Project(
        id: 'demo',
        name: 'demo',
        folderPath: folder,
        registeredAt: DateTime(2026, 12, 7),
        config: ProjectConfig(services: [ProcessService(id: 'app', command: [flutter.path, 'run'])]),
      );
    }

    FlutterDevices devices(String json) => FlutterDevices(run: (c) async => ProcessResult(0, 0, c.contains('devices') ? json : '', ''));

    test('켜진 기기를 -d 로 넘겨 실행한다', () async {
      final logs = tempLogs();
      final o = orchestrator(mobileProject(),
          logs: logs, mobile: devices('[{"name":"e","id":"emulator-5554","targetPlatform":"android-arm64","emulator":true}]'));
      addTearDown(() => o.stop(app));
      expect((await o.start(app)).outcome, ItemOutcome.ok);
      expect((await logs.tail(app, lines: 5)).join('\n'), contains('run -d emulator-5554'));
    });

    test('기기도 에뮬레이터도 없으면 띄우지 않는다', () async {
      final o = orchestrator(mobileProject(), mobile: devices('[]'));
      expect((await o.start(app)).outcome, ItemOutcome.failed);
      expect(o.stateOf(app), ItemState.startFailed);
    });
  });

  group('켜 둔 Docker 항목 확인', () {
    const db = ItemRef(projectId: 'demo', serviceId: 'db');
    late FakeItemLauncher fake;

    Future<(RunnerOrchestrator, Project)> started() async {
      final project = demo(tempProject());
      final o = orchestrator(project,
          launcher: (repo) => fake = FakeItemLauncher(repo), composeCheckInterval: const Duration(milliseconds: 20));
      expect((await o.start(db)).outcome, ItemOutcome.ok);
      return (o, project);
    }

    test('컨테이너가 죽으면 멈춤', () async {
      final (o, project) = await started();
      await Future<void>.delayed(_ms300);
      expect(o.stateOf(db), ItemState.ready);

      await fake.stop('demo', project.config!.services.first); // 포폴링 밖에서 죽었다
      await Future<void>.delayed(_ms300);
      expect(o.stateOf(db), ItemState.crashed);
    });

    test('Docker 를 끄면 멈춤', () async {
      final (o, _) = await started();
      fake.dockerRunning = false;
      await Future<void>.delayed(_ms300);
      expect(o.stateOf(db), ItemState.crashed);
    });

    test('직접 중지한 것은 멈춤으로 세지 않는다', () async {
      final (o, _) = await started();
      await o.stop(db);
      await Future<void>.delayed(_ms300);
      expect(o.stateOf(db), ItemState.stopped);
    });
  });

  group('로그 조건인데 명령이 실패하고 자식이 남은 경우', () {
    test('남은 자식을 기다리지 않고 바로 시작 실패', () async {
      const svc = ProcessService(
          id: 'build', command: ['sh', '-c', 'sleep 30 >/dev/null 2>&1 & echo BUILD FAILED; exit 1'], ready: LogReady(pattern: 'never', timeout: Duration(seconds: 20)));
      const item = ItemRef(projectId: 'demo', serviceId: 'build');
      final o = orchestrator(demo(tempProject(), extra: [svc]));
      addTearDown(() => o.stop(item));
      final watch = Stopwatch()..start();
      final r = await o.start(item);
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      expect(r.outcome, ItemOutcome.failed);
      expect(r.exitCode, 1);
      expect(o.stateOf(item), ItemState.startFailed);
    });
  });

  group('명령·폴더가 같은 항목 여러 개 (#280)', () {
    test('각각 띄우고, 서로를 터미널에서 켠 것으로 보지 않으며, 전체 종료가 끝난다', () async {
      // 이슈의 `node gen.js` 처럼 스크립트 파일을 띄운다. `sh -c`·exec 는 명령줄 모양이 달라 재현되지 않는다
      const command = ['sh', 'loop.sh'];
      final folder = tempProject();
      File('$folder/loop.sh').writeAsStringSync('echo ready\nsleep 31\n');
      final project = Project(
        id: 'demo',
        name: 'demo',
        folderPath: folder,
        registeredAt: DateTime(2026, 12, 7),
        config: const ProjectConfig(services: [ProcessService(id: 'a', command: command), ProcessService(id: 'b', command: command)]),
      );
      final o = orchestrator(project);
      addTearDown(() => o.stopAll('demo'));
      expect((await o.start(const ItemRef(projectId: 'demo', serviceId: 'a'))).outcome, ItemOutcome.ok);
      await Future<void>.delayed(const Duration(milliseconds: 700)); // a 의 프로세스가 뜬 뒤에야 b 가 그것을 찾는다
      expect((await o.start(const ItemRef(projectId: 'demo', serviceId: 'b'))).outcome, ItemOutcome.ok);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      await o.checkExternal('demo');
      expect(o.liveProcesses.map((p) => p.item.serviceId), unorderedEquals(['a', 'b']));
      expect(o.externalPid(const ItemRef(projectId: 'demo', serviceId: 'b')), isNull);

      expect((await o.stopAll('demo').timeout(const Duration(seconds: 15))).succeeded, isTrue);
      expect(o.liveProcesses, isEmpty);
    });
  });

  group('앱 종료 (FR-12)', () {
    const api = ItemRef(projectId: 'demo', serviceId: 'api');
    const db = ItemRef(projectId: 'demo', serviceId: 'db');

    test('떠 있는 것만 알려 주고 모두 멈춘다 (원격 제외)', () async {
      final o = orchestrator(demo(tempProject()));
      expect(await o.stillUp(), isEmpty);
      await o.runAll('demo');
      expect((await o.stillUp()).map((i) => i.serviceId), unorderedEquals(['db', 'api', 'web']));
      expect(await o.stopEverything(), isEmpty);
      expect(await o.stillUp(), isEmpty);
      expect(o.liveProcesses, isEmpty);
    });

    test('준비 시간을 넘겨 실패했지만 살아 있는 프로세스도 포함한다', () async {
      const slow = ProcessService(
          id: 'slow', command: ['sleep', '30'], ready: LogReady(pattern: 'never', timeout: _ms300));
      const x = ItemRef(projectId: 'demo', serviceId: 'slow');
      final o = orchestrator(demo(tempProject(), extra: const [slow]));
      expect((await o.start(x)).outcome, ItemOutcome.failed);
      expect(await o.stillUp(), [x]);
      expect(await o.stopEverything(), isEmpty);
      expect(o.liveProcesses, isEmpty);
    });

    test('시작하는 중이면 뒤늦게 뜬 것까지 정리된 뒤에 끝난다', () async {
      late _SlowStartLauncher launcher;
      final o = orchestrator(demo(tempProject()), launcher: (repo) => launcher = _SlowStartLauncher(repo));
      unawaited(o.start(db));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await o.stillUp(), [db]);
      expect(await o.stopEverything(), isEmpty);
      expect(launcher.calls.last, 'stop');
      expect(launcher.calls, contains('start'));
    });

    test('실행 기록을 파일에서 지운 뒤에 끝난다', () async {
      final dir = Directory.systemTemp.createTempSync('popoling_exit_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/runtime.json');
      final store = RuntimeStore(() async => file);
      final o = orchestrator(demo(tempProject()), store: store);
      await o.start(api);
      for (var i = 0; i < 50 && !file.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(file.readAsStringSync(), contains('"api"'));
      expect(await o.stopEverything(), isEmpty);
      expect(file.readAsStringSync(), isNot(contains('"api"'))); // 바로 앱이 꺼져도 남지 않는다
    });

    test('이미 멈추는 중인 항목은 끝나길 기다린다', () async {
      final o = orchestrator(demo(tempProject()));
      await o.start(api);
      final stop = o.stop(api);
      expect(await o.stopEverything(), isEmpty);
      expect((await stop).outcome, ItemOutcome.ok);
    });

    test('멈추지 못한 항목을 이유와 함께 돌려준다', () async {
      final o = orchestrator(demo(tempProject()), launcher: _BrokenStopLauncher.new);
      await o.start(db);
      final failed = await o.stopEverything();
      expect(failed.single.item, db);
      expect(failed.single.reason, contains('docker 응답 없음'));
    });

    test('확인 불가 항목은 묻지도 멈추지도 않는다', () async {
      const x = ItemRef(projectId: 'demo', serviceId: 'x');
      final store = tempStore();
      await store.putProcess(ProcessRecord(
          item: x, pid: 4242, pgid: 4242, command: const ['sleep'], startedAt: DateTime(2026, 11, 22), appRunId: 'old'));
      final o = orchestrator(demo(tempProject()), store: store, processes: _AttachOnly(const Unverified()));
      await o.recover();
      expect(o.stateOf(x), ItemState.unknown);
      expect(await o.stillUp(), isEmpty);
      expect(await o.stopEverything(), isEmpty);
    });
  });

  group('실행 전 pull (FR-19)', () {
    const ok = PullResult(outcome: ItemOutcome.ok, message: 'origin/main에서 받을 새 커밋이 없어요.');
    const skipped = PullResult(outcome: ItemOutcome.skipped, message: '오프라인');

    Project project({bool pull = true}) => Project(
          id: 'demo',
          name: 'demo',
          folderPath: tempProject(),
          registeredAt: DateTime(2026, 11, 23),
          config: ProjectConfig(
            git: GitConfig(pullBeforeRun: pull),
            services: const [ProcessService(id: 'x', command: ['sleep', '30'])],
          ),
        );

    test('항목을 띄우기 전에 받고 결과를 요약에 남긴다', () async {
      late RunnerOrchestrator o;
      final git = _FakeGit(ok, () => expect(o.liveProcesses, isEmpty));
      o = orchestrator(project(), git: git);
      addTearDown(() => o.stopAll('demo'));
      final s = await o.runAll('demo');
      expect(git.calls, 1);
      expect(s.pull, ok);
      expect((await o.lastRun('demo'))!.pull, ok);
    });

    test('받지 못해도 실행은 계속하고 성공으로 친다', () async {
      final o = orchestrator(project(), git: _FakeGit(skipped));
      addTearDown(() => o.stopAll('demo'));
      final s = await o.runAll('demo');
      expect(s.pull, skipped);
      expect(s.succeeded, isTrue);
    });

    test('설정에서 끄면 받지 않는다', () async {
      final git = _FakeGit(ok);
      final o = orchestrator(project(pull: false), git: git);
      addTearDown(() => o.stopAll('demo'));
      expect((await o.runAll('demo')).pull, isNull);
      expect(git.calls, 0);
    });

    test('받는 사이 전체 종료를 누르면 아무것도 띄우지 않는다', () async {
      late RunnerOrchestrator o;
      o = orchestrator(project(), git: _FakeGit(ok, () => unawaited(o.stopAll('demo'))));
      final s = await o.runAll('demo');
      expect(s.items.single.outcome, ItemOutcome.skipped);
      expect(s.pull!.message, contains('전체 종료'));
      expect(o.liveProcesses, isEmpty);
    });

    test('받는 사이 시작 취소를 누르면 아무것도 띄우지 않는다', () async {
      late RunnerOrchestrator o;
      o = orchestrator(project(), git: _FakeGit(ok, () => unawaited(o.cancelRun('demo'))));
      final s = await o.runAll('demo');
      expect(s.items.single.outcome, ItemOutcome.skipped);
      expect(s.pull!.message, contains('시작 취소'));
      expect(o.liveProcesses, isEmpty);
    });

    test('받기가 느려도 전체 종료하면 전체 실행은 바로 끝나고 받은 코드를 반영하지 않는다', () async {
      final git = _SlowGit();
      final o = orchestrator(project(), git: git);
      final running = o.runAll('demo');
      await Future<void>.delayed(_ms300);
      await o.stopAll('demo');
      final s = await running.timeout(const Duration(seconds: 1));
      expect(s.items.single.outcome, ItemOutcome.skipped);
      expect(s.pull!.message, contains('전체 종료'));
      git.gate.complete();
      await Future<void>.delayed(_ms300);
      expect(o.liveProcesses, isEmpty);
    });

    test('받기가 느려도 시작 취소하면 전체 실행은 바로 끝나고 받은 코드를 반영하지 않는다', () async {
      final git = _SlowGit();
      final o = orchestrator(project(), git: git);
      final running = o.runAll('demo');
      await Future<void>.delayed(_ms300);
      await o.cancelRun('demo');
      final s = await running.timeout(const Duration(seconds: 1));
      expect(s.items.single.outcome, ItemOutcome.skipped);
      expect(s.pull!.message, contains('시작 취소'));
      git.gate.complete();
      await Future<void>.delayed(_ms300);
      expect(o.liveProcesses, isEmpty);
    });

    test('실행 중인 항목이 있으면 코드를 바꾸지 않는다', () async {
      final o = orchestrator(project(), git: _FakeGit(ok));
      addTearDown(() => o.stopAll('demo'));
      await o.start(const ItemRef(projectId: 'demo', serviceId: 'x'));
      final s = await o.runAll('demo');
      expect(s.pull!.outcome, ItemOutcome.skipped);
      expect(s.pull!.message, contains('실행 중인 항목'));
    });

    test('Git 탭 [최신 코드 받기]는 실행 문구 없이 받고, 실행 중이면 받지 않는다 (#84)', () async {
      final git = _FakeGit(ok);
      final o = orchestrator(project(pull: false), git: git);
      addTearDown(() => o.stopAll('demo'));
      expect(await o.pullNow('demo'), ok);
      expect(git.beforeRun, isFalse);
      await o.start(const ItemRef(projectId: 'demo', serviceId: 'x'));
      final r = (await o.pullNow('demo'))!;
      expect((r.outcome, r.message), (ItemOutcome.skipped, '실행 중인 항목이 있어요. 전체 종료한 뒤 다시 눌러 주세요.'));
      expect(git.calls, 1);
    });

    test('받은 뒤 설정을 다시 읽고, 실행 명령이 바뀌어 확인이 필요하면 아무것도 띄우지 않는다 (#103)', () async {
      final before = project();
      final repo = _SyncRepo(before);
      final o = orchestrator(before, repo: repo, git: _FakeGit(ok, () {
        repo.onDisk = before.copyWith(
          config: before.config!.copyWith(services: const [ProcessService(id: 'x', command: ['sleep', '31'])]),
          configIssues: const [ConfigIssue.unconfirmedCommands],
        );
      }));
      addTearDown(() => o.stopAll('demo'));
      final s = await o.runAll('demo');
      expect(repo.reloads, 1);
      expect(o.liveProcesses, isEmpty);
      expect(s.items.single.outcome, ItemOutcome.skipped);
      expect(s.items.single.reason, contains('실행 명령이 바뀌어'));
      expect(s.pull, ok, reason: '받은 결과는 그대로 남긴다');
    });

    test('받은 뒤 다시 읽은 설정이 확인된 것이면 새 설정으로 띄운다 (#103)', () async {
      final before = project();
      final repo = _SyncRepo(before);
      final o = orchestrator(before, repo: repo, git: _FakeGit(ok, () {
        repo.onDisk = before.copyWith(config: before.config!.copyWith(services: const [ProcessService(id: 'x', command: ['sleep', '31'])]));
      }));
      addTearDown(() => o.stopAll('demo'));
      expect((await o.runAll('demo')).succeeded, isTrue);
      expect(o.liveProcesses.single.service.command, ['sleep', '31'], reason: '받기 전에 읽은 예전 명령으로 띄우지 않는다');
    });

    test('Git 탭 [최신 코드 받기]도 받은 뒤 설정을 다시 읽는다 (#103)', () async {
      final before = project(pull: false);
      final repo = _SyncRepo(before);
      final o = orchestrator(before, repo: repo, git: _FakeGit(ok));
      await o.pullNow('demo');
      expect(repo.reloads, 1);
    });

    test('Git 탭에서 받는 중에 누른 전체 실행은 받기가 끝난 뒤 띄운다 (#84)', () async {
      final git = _SlowGit();
      final o = orchestrator(project(pull: false), git: git);
      addTearDown(() => o.stopAll('demo'));
      final pulling = o.pullNow('demo');
      await Future<void>.delayed(_ms300);
      final running = o.runAll('demo');
      await Future<void>.delayed(_ms300);
      expect(o.liveProcesses, isEmpty);
      git.gate.complete();
      expect((await pulling)!.outcome, ItemOutcome.ok);
      expect((await running).succeeded, isTrue);
    });
  });
}

/// popoling.yaml 다시 읽기를 흉내 낸다. 다시 읽으면 [onDisk] 가 목록에 들어간다.
class _SyncRepo extends FakeProjectRepository implements ConfigFileSync {
  _SyncRepo(Project p) : onDisk = p, super(projects: [p]);

  Project onDisk;
  var reloads = 0;

  @override
  Future<Project> getProject(String id) async => reloads > 0 ? onDisk : super.getProject(id);

  @override
  Future<Project> reloadConfig(String id) async {
    reloads++;
    return onDisk;
  }

  @override
  Future<Project> confirmCommands(Project seen) async => onDisk = seen.copyWith(configIssues: const []);

  @override
  Stream<Project> watchOutsideChanges(String id) => const Stream.empty();
}

/// pull 결과만 정해 준다.
class _FakeGit extends GitAdapter {
  _FakeGit(this.result, [this.onPull]);

  final PullResult result;
  final void Function()? onPull;
  var calls = 0;
  bool? beforeRun;

  @override
  Future<PullResult?> pull(String folder, {String? Function()? veto, bool beforeRun = true}) async {
    calls++;
    this.beforeRun = beforeRun;
    onPull?.call();
    return switch (veto?.call()) {
      final reason? => PullResult(outcome: ItemOutcome.skipped, message: reason),
      null => result,
    };
  }
}

/// [gate] 를 열 때까지 받기가 끝나지 않는다(느린 fetch).
class _SlowGit extends GitAdapter {
  final gate = Completer<void>();

  @override
  Future<PullResult?> pull(String folder, {String? Function()? veto, bool beforeRun = true}) async {
    await gate.future;
    return switch (veto?.call()) {
      final reason? => PullResult(outcome: ItemOutcome.skipped, message: reason),
      null => const PullResult(outcome: ItemOutcome.ok, message: '받았어요.'),
    };
  }
}

/// 근거 로그를 늦게 읽는다.
/// 근거 로그를 읽는 도중에 [go] 를 만들고, [item] 의 출력에 'up' 이 남을 때까지 읽기를 끝내지 않는다.
class _SlowTailLogs extends LogStore {
  _SlowTailLogs(super.root, {required this.go, required this.item});

  final File go;
  final ItemRef item;

  @override
  Future<List<String>> tail(ItemRef item, {int lines = 5000, int maxRead = 1024 * 1024}) async {
    if (item == this.item && !go.existsSync()) {
      go.createSync();
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (!(await super.tail(item)).any((l) => l.contains('up')) && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }
    return super.tail(item, lines: lines, maxRead: maxRead);
  }
}

/// [attach] 결과만 정해 주는 실행기. 띄우지는 않는다.
class _AttachOnly implements ProcessLauncher {
  _AttachOnly(this.result, {this.running, this.endsOn = const {}});

  final AttachResult result;
  int? running;

  /// 이 PID 는 이 포폴링 자신을 켠 프로세스로 본다([containsSelf]).
  final selfPids = <int>{};

  @override
  Future<bool> containsSelf(int pid) async => selfPids.contains(pid);

  /// 이 강제 여부의 신호를 받으면 꺼진다. 받은 신호는 [signals] 에 남는다.
  final Set<bool> endsOn;
  final signals = <(int, bool)>[];

  @override
  Future<void> endOutside(int pid, {required bool force}) async {
    signals.add((pid, force));
    if (endsOn.contains(force)) running = null;
  }

  @override
  Future<AttachResult> attach({required int pid, required DateTime startedAt, String? jobName}) async => result;

  @override
  Future<int?> findRunning(List<String> command, {required String workingDirectory}) async => running;

  @override
  Future<GroupUsage?> usageOf(int pid) async => null;

  @override
  Future<RunningProcess> start(List<String> command,
          {required String workingDirectory, Map<String, String> environment = const {}, required LogTarget log}) =>
      throw UnimplementedError();
}

/// 터미널에서 켠 것을 천천히 찾는 실행기.
class _SlowFind extends _AttachOnly {
  _SlowFind() : super(const Gone());

  var calls = 0, _now = 0, mostAtOnce = 0;

  @override
  Future<int?> findRunning(List<String> command, {required String workingDirectory}) async {
    calls++;
    if (++_now > mostAtOnce) mostAtOnce = _now;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    _now--;
    return running;
  }
}

/// 다시 붙은 것처럼 보이는 프로세스. [finish] 를 부르면 끝난다.
class _FakeRunning implements RunningProcess {
  final _done = Completer<int>();
  var stopped = false;

  void finish() => _done.complete(-1);

  @override
  int get pid => 4242;

  @override
  int get pgid => 4242;

  @override
  DateTime get startedAt => DateTime(2026, 11, 22);

  @override
  String? get jobName => null;

  @override
  Stream<OutputLine> get output => const Stream.empty();

  @override
  Future<int> get exitCode => _done.future;

  @override
  Future<bool> get groupAlive async => !_done.isCompleted;

  @override
  Future<bool> contains(int pid) async => false;

  @override
  Future<GroupUsage?> usage() async => null;

  @override
  Future<StopResult> stop(Duration timeout) async {
    stopped = true;
    finish();
    return const StopResult(forced: false);
  }
}
