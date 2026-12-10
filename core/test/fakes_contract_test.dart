import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/testing.dart';

/// 가짜 구현이 약속 테스트를 통과하는지 확인한다.
/// 진짜 구현도 각자 기능 폴더에서 같은 묶음을 돌린다.
void main() {
  group('FakeProjectRepository', () {
    projectRepositoryContract(() async => ProjectRepositoryFixture(
          repository: FakeProjectRepository(existingFolders: ['/projects/alpha', r'C:\projects\Beta Project']),
          existingFolder: '/projects/alpha',
          anotherFolder: r'C:\projects\Beta Project',
          missingFolder: '/projects/missing',
        ));
  });

  group('FakeConfigValidator', () {
    configValidatorContract(() => FakeConfigValidator());
  });

  group('FakeProjectScan', () {
    projectScanContract(() async {
      final team = SampleProjects.myTeamProject.id;
      final noIgnore = SampleProjects.popoling.id;
      return ProjectScanFixture(
        scan: FakeProjectScan(FakeProjectRepository.withSamples(), reports: {
          team: FakeProjectScan.at33Report(team),
          noIgnore: FakeProjectScan.at33Report(noIgnore, gitignore: false),
        }),
        sampleProjectId: team,
        noGitignoreProjectId: noIgnore,
      );
    });

    test('넣어 두지 않은 프로젝트는 빈 결과', () async {
      final r = await FakeProjectScan(FakeProjectRepository.withSamples()).scan(SampleProjects.algoStudy.id);
      expect(r.secretLines, isEmpty);
      expect(r.testFileCount, 0);
      expect(r.filesToSend, isEmpty);
    });
  });

  group('FakeQaRunner', () {
    qaRunnerContract(() async => QaRunnerFixture(
          runner: FakeQaRunner(FakeProjectRepository.withSamples()),
          projectId: SampleProjects.myTeamProject.id,
          checks: SampleProjects.myTeamProject.config!.checks,
        ));
  });

  group('FakeLlmClient', () {
    llmClientContract(() async => LlmClientFixture(
          configured: FakeLlmClient(),
          unconfigured: FakeLlmClient(configured: false),
        ));
  });

  group('FakeLogExcerpt', () {
    const log = ['DB_PASSWORD=hunter2', 'Started', 'Connection refused: localhost:3306'];
    logExcerptContract(() async => LogExcerptFixture(
          excerpt: FakeLogExcerpt(FakeProjectRepository.withSamples(),
              logs: {('my-team-project', 'api'): log}, secrets: {'hunter2'}),
          projectId: 'my-team-project',
          serviceId: 'api',
          logLines: log,
          secret: 'hunter2',
        ));
  });

  group('FakeEnvDiff', () {
    envDiffContract(() async => EnvDiffFixture(
          diff: FakeEnvDiff(FakeProjectRepository.withSamples(), changes: {
            'my-team-project': const [EnvChange(name: 'node', before: '20.11.0', after: '22.3.0')],
          }),
          changedProjectId: 'my-team-project',
          changedNames: {'node'},
          noRecordProjectId: 'popoling',
        ));
  });

  group('FakeProjectSecrets', () {
    projectSecretsContract(() async => ProjectSecretsFixture(
          secrets: FakeProjectSecrets(FakeProjectRepository.withSamples(), values: {
            'my-team-project': {'hunter2-db-password'},
          }),
          projectId: 'my-team-project',
          values: {'hunter2-db-password'},
          noEnvProjectId: 'popoling',
        ));
  });

  group('FakePortProbe', () {
    portProbeContract(() async => PortProbeFixture(
          probe: FakePortProbe(inUse: [const PortInUse(8080, pid: 4321, processName: 'java')]),
          freePort: 5173,
          busyPort: 8080,
        ));
  });

  group('FakeRuntimeQuery', () {
    runtimeQueryContract(() async => RuntimeQueryFixture(
          query: FakeRuntimeQuery(owned: [
            (port: 5173, pid: 4321, item: const ItemRef(projectId: 'shop-clone', serviceId: 'web')),
            (port: 3306, pid: null, item: const ItemRef(projectId: 'my-team-project', serviceId: 'db')),
          ]),
          processPort: 5173,
          processPid: 4321,
          processItem: const ItemRef(projectId: 'shop-clone', serviceId: 'web'),
          foreignPid: 9876,
          composePort: 3306,
          composeItem: const ItemRef(projectId: 'my-team-project', serviceId: 'db'),
          unownedPort: 8080,
        ));
  });

  group('FakeOrchestrator', () {
    final project = SampleProjects.myTeamProject;
    orchestratorContract(() async => OrchestratorFixture(
          orchestrator: FakeOrchestrator(FakeProjectRepository.withSamples()),
          failingOrchestrator: FakeOrchestrator(FakeProjectRepository.withSamples(),
              failing: {ItemRef(projectId: project.id, serviceId: 'api')}),
          projectId: project.id,
          services: project.config!.services,
          failingServiceId: 'api',
        ));

    test('넣어 둔 실패 원인대로 상태를 바꾸고 causeOf 로 꺼낼 수 있다', () async {
      final api = ItemRef(projectId: project.id, serviceId: 'api');
      final runner = FakeOrchestrator(FakeProjectRepository.withSamples(),
          failing: {api}, causes: {api: const ReadyTimeout(Duration(seconds: 60), evidence: ['Waiting for db'])});
      final changed = runner.events.firstWhere((e) => e is ItemStateChanged && e.item == api && e.state.isFailure);

      final r = await runner.start(api);

      expect(runner.stateOf(api), ItemState.readyTimeout);
      expect(r.cause, isA<ReadyTimeout>());
      expect(runner.causeOf(api), same(r.cause));
      expect((await changed as ItemStateChanged).cause, same(r.cause));
      await runner.stop(api);
      expect(runner.causeOf(api), isNull, reason: '멈추면 원인을 지운다');
    });

    test('준비 시간 초과 항목을 더 기다리면 준비 완료가 되고 건너뛴 항목을 이어서 시작한다', () async {
      final api = ItemRef(projectId: project.id, serviceId: 'api');
      final web = ItemRef(projectId: project.id, serviceId: 'web');
      final runner = FakeOrchestrator(FakeProjectRepository.withSamples(),
          failing: {api}, causes: {api: const ReadyTimeout(Duration(seconds: 60))});
      await runner.runAll(project.id);
      expect(runner.stateOf(web), ItemState.skipped);

      expect((await runner.waitLonger(api)).cause, isA<ReadyTimeout>(), reason: '아직 실패하게 두면 다시 준비 시간 초과');
      expect(runner.stateOf(api), ItemState.readyTimeout);
      expect(runner.stateOf(web), ItemState.skipped);

      runner.failing.remove(api);
      expect((await runner.waitLonger(api)).outcome, ItemOutcome.ok);
      expect(runner.stateOf(api), ItemState.ready);
      expect(runner.stateOf(web), ItemState.ready);
    });

    test('원인을 안 넣으면 시작 실패(명령 오류, 종료 코드 1)', () async {
      final api = ItemRef(projectId: project.id, serviceId: 'api');
      final r = await FakeOrchestrator(FakeProjectRepository.withSamples(), failing: {api}).start(api);
      expect(r.cause, isA<CommandFailed>().having((c) => c.exitCode, 'exitCode', 1));
      expect(r.cause!.state, ItemState.startFailed);
      expect(r.exitCode, 1);
    });
  });

  group('FakeFileHistory', () {
    final commit = FileCommit(shortHash: '4d6153a', author: '민지', committedAt: DateTime(2026, 11, 27), subject: 'api 포트 바꿈');
    fileHistoryContract(() async => FileHistoryFixture(
          history: FakeFileHistory(FakeProjectRepository.withSamples(),
              commits: {('my-team-project', 'api/popoling.yaml'): commit}),
          projectId: 'my-team-project',
          committedPath: 'api/popoling.yaml',
          uncommittedPath: 'api/.env',
        ));
  });

  group('FakeHttpProbe', () {
    httpProbeContract(() async => HttpProbeFixture(
          probe: FakeHttpProbe(responses: {'http://localhost:8080/health': 200, 'http://localhost:8080/boom': 500}),
          okUrl: 'http://localhost:8080/health',
          errorUrl: 'http://localhost:8080/boom',
          downUrl: 'http://localhost:9/health',
        ));
  });

  group('FakeEnvChecker', () {
    envCheckerContract(() async => EnvCheckerFixture(
          checker: FakeEnvChecker(installed: {'node': '22.3.0'}),
          installedCli: 'node',
          dockerRunning: true,
        ));
  });

  group('FakeEnvChecker (Docker 꺼짐)', () {
    envCheckerContract(() async => EnvCheckerFixture(
          checker: FakeEnvChecker(installed: {'node': '22.3.0'}, dockerRunning: false),
          installedCli: 'node',
          dockerRunning: false,
        ));
  });

  ItemLauncherFixture launcherFixture({required bool dockerRunning}) {
    final services = SampleProjects.myTeamProject.config!.services;
    return ItemLauncherFixture(
      launcher: FakeItemLauncher(
        FakeProjectRepository.withSamples(),
        ports: {'mysql': [3306]},
        reachable: {'storage'},
        dockerRunning: dockerRunning,
      ),
      projectId: SampleProjects.myTeamProject.id,
      compose: services.whereType<ComposeService>().single,
      composePort: 3306,
      process: services.whereType<ProcessService>().first,
      remoteUp: services.whereType<RemoteService>().single,
      remoteDown: const RemoteService(id: 'old-api', ready: HttpReady(url: 'https://old-api.example.com/health')),
      dockerRunning: dockerRunning,
    );
  }

  group('FakeItemLauncher', () {
    itemLauncherContract(() async => launcherFixture(dockerRunning: true));
  });

  group('FakeItemLauncher (Docker 꺼짐)', () {
    itemLauncherContract(() async => launcherFixture(dockerRunning: false));
  });

  group('가짜 구현만의 동작', () {
    test('FakeItemLauncher 는 Compose 항목마다 따로 멈추고, 원격은 reachable 을 바꾸면 바로 끊긴다', () async {
      final launcher = FakeItemLauncher(FakeProjectRepository.withSamples(),
          ports: {'mysql': [3306], 'redis': [6379]}, reachable: {'storage'});
      const db = ComposeService(id: 'db', file: './docker-compose.yml', services: ['mysql']);
      const cache = ComposeService(id: 'cache', file: './docker-compose.yml', services: ['redis']);
      await launcher.start('my-team-project', db);
      await launcher.start('my-team-project', cache);
      await launcher.stop('my-team-project', db);
      expect(await launcher.composeOwnerOf(3306), isNull);
      expect(await launcher.composeOwnerOf(6379), const ItemRef(projectId: 'my-team-project', serviceId: 'cache'));

      final storage = SampleProjects.myTeamProject.config!.services.whereType<RemoteService>().single;
      launcher.reachable.clear();
      expect(((await launcher.status('my-team-project', storage)) as RemoteStatus).connected, isFalse);
    });

    test('FakeLlmClient 는 보낸 prompt 를 남기고, 키가 없으면 보내지 않는다', () async {
      final ai = FakeLlmClient(failWith: LlmFailure.quotaExceeded);
      await expectLater(ai.complete('a'), throwsA(isA<LlmException>()));
      ai.configured = false;
      await expectLater(ai.complete('b'), throwsA(isA<LlmException>()));
      expect(ai.sent, ['a']);
    });

    test('FakeEnvChecker 는 버전 범위를 규칙대로 비교한다', () async {
      final env = FakeEnvChecker(installed: {'node': 'v20.11.1'});
      Future<EnvStatus> status(String range) async =>
          (await env.check([CliRequirement('node', version: range)])).single.status;
      expect(await status('>=20'), EnvStatus.passed);
      expect(await status('20'), EnvStatus.passed);
      expect(await status('=20.11'), EnvStatus.passed);
      expect(await status('>=17 <20'), EnvStatus.versionMismatch);
      expect(await status('>20.11.1'), EnvStatus.versionMismatch);
      expect(await status('<=20.11.1'), EnvStatus.passed);
      expect(await status('18'), EnvStatus.versionMismatch);
    });

    test('FakePortProbe 는 포트를 비우면 바로 PortFree 가 되고, 원격은 넣은 주소만 연결된다', () async {
      final ports = FakePortProbe(inUse: [const PortInUse(5173)], reachableRemotes: {'db.example.com:3306'});
      ports.inUse.remove(5173);
      expect(await ports.whoUses(5173), isA<PortFree>());
      expect((await ports.connect(3306, host: 'db.example.com')).ok, isTrue);
      expect((await ports.connect(3307, host: 'db.example.com')).ok, isFalse);
    });

    test('ItemRef 는 ID 가 같으면 같은 항목이다', () {
      expect(const ItemRef(projectId: 'shop-clone', serviceId: 'web'), const ItemRef(projectId: 'shop-clone', serviceId: 'web'));
      expect(const ItemRef(projectId: 'shop-clone', serviceId: 'web').hashCode,
          const ItemRef(projectId: 'shop-clone', serviceId: 'web').hashCode);
      expect(const ItemRef(projectId: 'shop-clone', serviceId: 'web'), isNot(const ItemRef(projectId: 'shop-clone', serviceId: 'api')));
    });

    test('FakeRuntimeQuery 는 항목을 목록에서 빼면 바로 null 이 된다', () async {
      final runtime = FakeRuntimeQuery(owned: [(port: 5173, pid: 4321, item: const ItemRef(projectId: 'shop-clone', serviceId: 'web'))]);
      runtime.owned.clear();
      expect(await runtime.ownerOf(const PortInUse(5173, pid: 4321)), isNull);
    });

    test('FakeProjectRepository 는 폴더 이름으로 ID 를 만들고, 겹치면 숫자를 붙인다', () async {
      final repo = FakeProjectRepository(existingFolders: [r'C:\work\My App', '/home/me/my-app', '/x/포폴링']);
      expect((await repo.addProject(r'C:\work\My App')).id, 'my-app');
      expect((await repo.addProject('/home/me/my-app')).id, 'my-app-2');
      expect((await repo.addProject('/x/포폴링')).id, 'project');
    });

    test('FakeProjectRepository 는 addFolder 로 넣은 popoling.yaml 을 등록 때 읽는다', () async {
      final repo = FakeProjectRepository();
      repo.addFolder('/projects/new', config: const ProjectConfig(about: About(summary: '새 프로젝트')));
      final project = await repo.addProject('/projects/new');
      expect(project.about.summary, '새 프로젝트');
    });

    test('FakeQaRunner 는 목업처럼 통과·실패·설정 필요를 꾸민다', () async {
      final qa = FakeQaRunner(FakeProjectRepository.withSamples(), failing: {'프론트 메인'});
      final run = await qa.runChecks('my-team-project');
      expect([for (final r in run.results) r.status], [QaStatus.passed, QaStatus.failed, QaStatus.needsSetup]);
      expect((run.passed, run.failed, run.needsSetup), (1, 1, 1));
      expect(run.results.first.statusCode, 200);
    });

    test('FakeConfigValidator 는 넣어 둔 문제를 돌려주고, 받은 설정을 기록한다', () {
      const issue = ConfigIssue(path: 'services[0].id', message: '겹쳐요');
      final validator = FakeConfigValidator(issues: [issue]);
      expect(validator.validate(const ProjectConfig()), [issue]);
      expect(validator.validated, hasLength(1));
    });
  });
}
