import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_runner/src/log/log_store.dart';
import 'package:popoling_runner/src/orchestrator/runner_orchestrator.dart';
import 'package:popoling_runner/src/process/process_launcher.dart';
import 'package:popoling_runner/src/runtime/runtime_store.dart';

/// db 를 터미널에서 켜 둔 것처럼 알리는 가짜(#265). Compose 항목만 써서 어느 OS 에서나 돈다.
class _OutsideLauncher extends FakeItemLauncher {
  _OutsideLauncher(super.projects);

  var outsideUp = true;
  final stopped = <String>[];

  ComposeStatus get _outside => ComposeStatus(const [], outside: [
        if (outsideUp) const ContainerStatus(service: 'db', name: 'shop-db-1', state: ContainerState.running),
      ]);

  // db 만 밖에서 켜져 있고 나머지 항목은 평소처럼 띄운다.
  @override
  Future<LaunchStatus> start(String projectId, ServiceConfig service) async =>
      service.id == 'db' && outsideUp ? _outside : super.start(projectId, service);

  @override
  Future<LaunchStatus> status(String projectId, ServiceConfig service) async =>
      service.id == 'db' ? _outside : super.status(projectId, service);

  @override
  Future<void> stop(String projectId, ServiceConfig service) async {
    stopped.add(service.id);
    await super.stop(projectId, service);
  }
}

class _NoProcesses extends Fake implements ProcessLauncher {}

const _db = ComposeService(id: 'db', file: './docker-compose.yml', ready: ComposeHealthyReady(timeout: Duration(seconds: 2)));
const _item = ItemRef(projectId: 'demo', serviceId: 'db');
const _api = ComposeService(id: 'api', file: './docker-compose.yml', services: ['api'], dependsOn: ['db']);

void main() {
  late _OutsideLauncher launcher;
  late RunnerOrchestrator o;

  void use(List<ServiceConfig> services) {
    final dir = Directory.systemTemp.createTempSync('popoling_outside_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final repo = FakeProjectRepository(projects: [
      Project(
          id: 'demo', name: 'demo', folderPath: dir.path, registeredAt: DateTime(2026, 12, 7), config: ProjectConfig(services: services)),
    ]);
    launcher = _OutsideLauncher(repo);
    o = RunnerOrchestrator(
      projects: () => repo,
      launcher: () => launcher,
      ports: () => FakePortProbe(),
      http: () => FakeHttpProbe(),
      runtime: () => FakeRuntimeQuery(),
      processes: _NoProcesses(),
      logs: LogStore(() async => dir),
      store: RuntimeStore(() async => File('${dir.path}/runtime.json')),
    );
  }

  setUp(() => use(const [_db]));

  test('db 만 밖에서 켜 두면 나머지를 이어서 켜 전체 실행이 성공하고, 전체 종료는 내가 띄운 것만 멈춘다', () async {
    use(const [_db, _api]);
    expect((await o.runAll('demo')).succeeded, isTrue);
    expect(o.liveCompose.map((c) => c.item.serviceId), ['api']);
    await o.stopAll('demo');
    expect(launcher.stopped, ['api']);
    expect(o.stateOf(_item), ItemState.ready);
  });

  test('밖에서 켠 Docker 는 준비 완료로 성공하고, 내 것으로 세지 않는다', () async {
    final summary = await o.runAll('demo');
    expect(summary.succeeded, isTrue);
    expect(o.stateOf(_item), ItemState.ready);
    expect(o.outsideCompose(_item), isTrue);
    expect(o.liveCompose, isEmpty);
    expect(await o.stillUp(), isEmpty);
  });

  test('[중지]와 전체 종료는 밖에서 켠 Docker 를 멈추지 않는다', () async {
    await o.start(_item);
    expect((await o.stop(_item)).outcome, ItemOutcome.skipped);
    expect((await o.stopAll('demo')).items.single.outcome, ItemOutcome.skipped);
    expect(o.stateOf(_item), ItemState.ready);
    expect(launcher.stopped, isEmpty);
  });

  test('이미 밖에서 켜진 것으로 보이면 전체 실행이 상태를 다시 돌리지 않고, 그새 꺼졌으면 켠다', () async {
    await o.checkExternal('demo');
    final seen = <ItemState>[];
    final sub = o.events.listen((e) {
      if (e is ItemStateChanged && e.item == _item) seen.add(e.state);
    });
    addTearDown(sub.cancel);
    expect((await o.runAll('demo')).succeeded, isTrue);
    await pumpEventQueue();
    expect(seen, isEmpty);
    expect(o.outsideCompose(_item), isTrue);
    expect(o.liveCompose, isEmpty);
    launcher.outsideUp = false;
    await o.start(_item);
    await pumpEventQueue();
    expect(seen, contains(ItemState.starting));
    expect(o.outsideCompose(_item), isFalse);
  });

  test('새로 확인하면 밖에서 켠 것을 찾고, 꺼지면 중지로 돌린다', () async {
    await o.checkExternal('demo');
    expect(o.outsideCompose(_item), isTrue);
    launcher.outsideUp = false;
    await o.checkExternal('demo');
    expect(o.stateOf(_item), ItemState.stopped);
    expect(o.outsideCompose(_item), isFalse);
  });
}
