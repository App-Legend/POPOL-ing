import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_runner/src/log/log_store.dart';
import 'package:popoling_runner/src/orchestrator/runner_orchestrator.dart';
import 'package:popoling_runner/src/process/posix_process_launcher.dart';
import 'package:popoling_runner/src/runtime/runtime_store.dart';

/// `up -d` 가 api 는 이미지를 만들지 못하고(빌드 실패), db 는 이미지를 받지 못한다(받기 실패).
class _BrokenImageLauncher extends FakeItemLauncher {
  _BrokenImageLauncher(super.projects);

  @override
  Future<LaunchStatus> start(String projectId, ServiceConfig service) async => throw switch (service.id) {
        'api' => ImageBuildException(exitCode: 17, output: '...', errorLines: const ['ERROR: failed to solve: npm ci exited 1']),
        _ => ImagePullException(exitCode: 18, output: 'pull access denied'),
      };

  @override
  Future<LaunchStatus> rebuildAndStart(String projectId, ComposeService service) => start(projectId, service);
}

// #180 기획서 §8: Compose 항목이 이미지를 만들거나 받지 못하면 실패 안내 카드가 알아볼 수 있게 원인을 붙인다.
// Compose 항목만 써서 프로세스를 띄우지 않으므로 Windows 에서도 돈다.
void main() {
  const apiRef = ItemRef(projectId: 'demo', serviceId: 'api');
  const dbRef = ItemRef(projectId: 'demo', serviceId: 'db');

  RunnerOrchestrator orchestrator() {
    final tmp = Directory.systemTemp.createTempSync('compose_failure_cause').resolveSymbolicLinksSync();
    addTearDown(() => Directory(tmp).deleteSync(recursive: true));
    final repo = FakeProjectRepository(projects: [
      Project(
        id: 'demo',
        name: 'demo',
        folderPath: tmp,
        registeredAt: DateTime(2026, 12, 6),
        config: const ProjectConfig(services: [
          ComposeService(id: 'db', file: './docker-compose.yml', services: ['db']),
          ComposeService(id: 'api', file: './docker-compose.yml', services: ['api'], dependsOn: ['db']),
        ]),
      ),
    ]);
    final launcher = _BrokenImageLauncher(repo);
    final ports = FakePortProbe();
    final http = FakeHttpProbe();
    final runtime = FakeRuntimeQuery();
    return RunnerOrchestrator(
      projects: () => repo,
      launcher: () => launcher,
      ports: () => ports,
      http: () => http,
      runtime: () => runtime,
      processes: PosixProcessLauncher(relay: 'unused', searchPath: () async => ''), // Compose 항목만이라 쓰지 않는다
      logs: LogStore(() async => Directory('$tmp/logs')..createSync()),
      store: RuntimeStore(() async => File('$tmp/runtime.json')),
    );
  }

  test('이미지를 만들지 못하면 빌드 오류 줄을 근거로 ImageBuildFailed', () async {
    final o = orchestrator();
    final built = await o.start(apiRef);
    expect(built.outcome, ItemOutcome.failed);
    expect(built.cause, isA<ImageBuildFailed>().having((c) => c.evidence, 'evidence', ['ERROR: failed to solve: npm ci exited 1']));
    expect(built.reason, contains('이미지를 만들지 못했어요'));
    expect(o.causeOf(apiRef), isA<ImageBuildFailed>());
    expect(o.stateOf(apiRef), ItemState.startFailed);
  });

  test('이미지를 받지 못하면 ImagePullFailed', () async {
    final o = orchestrator();
    final pulled = await o.start(dbRef);
    expect(pulled.cause, isA<ImagePullFailed>());
    expect(o.stateOf(dbRef), ItemState.startFailed);
  });

  test('[다시 빌드하고 시작]이 또 실패해도 같은 원인으로 알린다', () async {
    final o = orchestrator();
    final rebuilt = await o.rebuildAndStart(apiRef);
    expect(rebuilt.cause, isA<ImageBuildFailed>());
  });
}
