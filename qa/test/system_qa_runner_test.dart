import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/testing.dart';
import 'package:popoling_qa/src/qa_history_store.dart';
import 'package:popoling_qa/src/system_qa_runner.dart';

void main() {
  late Directory temp;
  late File historyFile;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qa_runner_test');
    historyFile = File('${temp.path}${Platform.pathSeparator}qa-history.json');
  });
  tearDown(() => temp.delete(recursive: true));

  QaHistoryStore newStore({int keep = 50}) => QaHistoryStore(() async => historyFile, keep: keep);

  final at = DateTime(2026, 11, 29, 14, 30);

  SystemQaRunner runnerWith({
    ProjectRepository? projects,
    HttpProbe? http,
    PortProbe? ports,
    QaHistoryStore? store,
  }) {
    final repo = projects ?? FakeProjectRepository.withSamples();
    final h = http ?? FakeHttpProbe();
    final p = ports ?? FakePortProbe();
    return SystemQaRunner(
      projects: () => repo,
      http: () => h,
      ports: () => p,
      store: store ?? newStore(),
      now: () => at,
    );
  }

  /// checks 만 정해 둔 프로젝트 하나가 든 저장소.
  (FakeProjectRepository, String) projectWith(List<CheckConfig> checks) {
    final project = Project(
      id: 'shop',
      name: 'shop',
      folderPath: '/projects/shop',
      registeredAt: DateTime(2026, 11, 1),
      config: ProjectConfig(checks: checks),
    );
    return (FakeProjectRepository(projects: [project]), project.id);
  }

  group('계약', () {
    qaRunnerContract(() async => QaRunnerFixture(
          runner: runnerWith(store: newStore()),
          projectId: SampleProjects.myTeamProject.id,
          checks: SampleProjects.myTeamProject.config!.checks,
        ));
  });

  test('가짜(FakeQaRunner)가 아니다 — 화면의 "샘플" 표시가 사라져야 한다', () {
    expect(runnerWith(), isNot(isA<FakeQaRunner>()));
  });

  group('검사', () {
    test('url 은 HttpProbe 로 검사해 응답 코드·응답 시간·검사 시각을 남긴다', () async {
      final runner = runnerWith(http: FakeHttpProbe(responses: {'http://localhost:8080/actuator/health': 200}));
      final run = await runner.runChecks(SampleProjects.myTeamProject.id);

      final api = run.results.first;
      expect(api.name, 'API 헬스');
      expect(api.status, QaStatus.passed);
      expect(api.target, 'GET http://localhost:8080/actuator/health');
      expect(api.statusCode, 200);
      expect(api.elapsed, isNotNull);
      expect(api.checkedAt, at);
      expect(api.failureReason, isNull);
    });

    test('기대한 응답 코드가 아니면 실패와 이유를 남기고, 나머지도 계속 검사한다', () async {
      final runner = runnerWith(http: FakeHttpProbe(responses: {
        'http://localhost:8080/actuator/health': 500,
        'http://localhost:5173': 200,
      }));
      final run = await runner.runChecks(SampleProjects.myTeamProject.id);

      expect(run.results.map((r) => r.status), [QaStatus.failed, QaStatus.passed, QaStatus.needsSetup]);
      expect(run.results[0].statusCode, 500);
      expect(run.results[0].failureReason, '기대 200, 받은 500');
      expect((run.passed, run.failed, run.needsSetup), (1, 1, 1));
    });

    test('서버가 꺼져 있으면 실패, 응답 코드는 없다', () async {
      final run = await runnerWith().runChecks(SampleProjects.myTeamProject.id);

      expect(run.results[0].status, QaStatus.failed);
      expect(run.results[0].statusCode, isNull);
      expect(run.results[0].failureReason, '연결 거부');
    });

    test('port 는 PortProbe.connect 로 검사하고 host 를 넘긴다', () async {
      final (repo, id) = projectWith(const [
        CheckConfig(name: 'DB 포트', port: 3306),
        CheckConfig(name: '원격 API', port: 443, host: 'api.example.com'),
        CheckConfig(name: '캐시', port: 6379),
      ]);
      final ports = FakePortProbe(inUse: const [PortInUse(3306)], reachableRemotes: {'api.example.com:443'});
      final run = await runnerWith(projects: repo, ports: ports).runChecks(id);

      expect(run.results.map((r) => r.status), [QaStatus.passed, QaStatus.passed, QaStatus.failed]);
      expect(run.results.map((r) => r.target), ['localhost:3306', 'api.example.com:443', 'localhost:6379']);
      expect(run.results[0].statusCode, isNull);
      expect(run.results[2].failureReason, '연결 거부');
    });

    test('port 검사는 Windows 거부 재시도(약 2초)보다 길게 기다린다', () async {
      final (repo, id) = projectWith(const [CheckConfig(name: 'DB 포트', port: 3306)]);
      final ports = _TimeoutRecorder();
      await runnerWith(projects: repo, ports: ports).runChecks(id);
      expect(ports.timeouts, [SystemQaRunner.portTimeout]);
      expect(SystemQaRunner.portTimeout, greaterThan(const Duration(milliseconds: 2500)));
    });

    test('확인 중 예외가 나도 멈추지 않고 그 check 만 실패로 남긴다', () async {
      final (repo, id) = projectWith(const [
        CheckConfig(name: '잘못된 포트', port: 70000),
        CheckConfig(name: '프론트', url: 'http://localhost:5173'),
      ]);
      final run = await runnerWith(projects: repo, http: FakeHttpProbe(responses: {'http://localhost:5173': 200}))
          .runChecks(id);

      expect(run.results.map((r) => r.status), [QaStatus.failed, QaStatus.passed]);
      expect(run.results[0].target, 'localhost:70000');
      expect(run.results[0].failureReason, '검사하지 못했어요');
    });

    test('checks 가 없는 프로젝트는 결과가 빈 검사로 남는다', () async {
      final runner = runnerWith();
      final run = await runner.runChecks(SampleProjects.algoStudy.id);

      expect(run.results, isEmpty);
      expect(await runner.history(SampleProjects.algoStudy.id), hasLength(1));
    });
  });

  group('주소의 \${이름}을 .env 값으로(#312, FR-18)', () {
    const secret = 'sk-live-9f8e7d';
    late Directory folder;
    setUp(() => folder = Directory('${temp.path}${Platform.pathSeparator}shop')..createSync());

    (SystemQaRunner, _RecordingHttp) setup({required bool ok, String? reason}) {
      final repo = FakeProjectRepository(projects: [
        Project(
          id: 'shop',
          name: 'shop',
          folderPath: folder.path,
          registeredAt: DateTime(2026, 11, 1),
          config: const ProjectConfig(checks: [CheckConfig(name: '외부 API', url: r'https://api.example.com/health?x=${API_TOKEN}')]),
        ),
      ]);
      final http = _RecordingHttp(ok: ok, reason: reason);
      return (runnerWith(projects: repo, http: http), http);
    }

    test('요청에는 .env 값을 쓰고, 결과·이력에는 \${이름}만 남긴다', () async {
      File('${folder.path}${Platform.pathSeparator}.env').writeAsStringSync('API_TOKEN=$secret\n');
      final (runner, http) = setup(ok: true);
      final run = await runner.runChecks('shop');

      expect(http.urls, ['https://api.example.com/health?x=$secret']);
      expect(run.results.single.status, QaStatus.passed);
      expect(run.results.single.target, r'GET https://api.example.com/health?x=${API_TOKEN}');
      expect(historyFile.readAsStringSync(), isNot(contains(secret)));
      expect(historyFile.readAsStringSync(), contains(r'${API_TOKEN}'));
    });

    test('실패 이유에 값이 들어 있어도 \${이름}으로 바꿔 남긴다', () async {
      File('${folder.path}${Platform.pathSeparator}.env').writeAsStringSync('API_TOKEN=$secret\n');
      final (runner, _) = setup(ok: false, reason: '서버가 $secret 를 거절함');
      final run = await runner.runChecks('shop');

      expect(run.results.single.status, QaStatus.failed);
      expect(run.results.single.failureReason, r'서버가 ${API_TOKEN} 를 거절함');
      expect(historyFile.readAsStringSync(), isNot(contains(secret)));
    });

    test('.env 에 이름이 없으면 요청을 보내지 않고 어떤 이름이 빠졌는지 알려 준다', () async {
      File('${folder.path}${Platform.pathSeparator}.env').writeAsStringSync('OTHER=값\nAPI_TOKEN=\n');
      final (runner, http) = setup(ok: true);
      final run = await runner.runChecks('shop');

      expect(http.urls, isEmpty);
      expect(run.results.single.status, QaStatus.failed);
      expect(run.results.single.failureReason, contains('API_TOKEN'));
      expect(run.results.single.failureReason, isNot(contains('other-secret-1')));
      expect(run.results.single.target, r'GET https://api.example.com/health?x=${API_TOKEN}');
    });

    test('.env 파일이 없어도 같은 안내를 한다', () async {
      final (runner, http) = setup(ok: true);
      final run = await runner.runChecks('shop');

      expect(http.urls, isEmpty);
      expect(run.results.single.failureReason, contains('API_TOKEN'));
    });

    test('\${이름}이 없는 주소는 그대로 보낸다', () async {
      final http = _RecordingHttp(ok: true);
      final (repo, id) = projectWith([const CheckConfig(name: 'web', url: 'http://localhost:5173/a?b=1')]);
      await runnerWith(projects: repo, http: http).runChecks(id);

      expect(http.urls, ['http://localhost:5173/a?b=1']);
    });
  });

  group('이력', () {
    test('앱을 다시 켜도(새 runner·새 저장소) 이력이 그대로 남는다', () async {
      final first = runnerWith(http: FakeHttpProbe(responses: {'http://localhost:8080/actuator/health': 500}));
      await first.runChecks(SampleProjects.myTeamProject.id);
      await first.runChecks(SampleProjects.myTeamProject.id, trigger: QaTrigger.staleCheck);

      final history = await runnerWith(store: newStore()).history(SampleProjects.myTeamProject.id);

      expect(history.map((r) => r.trigger), [QaTrigger.staleCheck, QaTrigger.manual]);
      final api = history.last.results.first;
      expect(history.last.projectId, SampleProjects.myTeamProject.id);
      expect(history.last.startedAt, at);
      expect(api.name, 'API 헬스');
      expect(api.status, QaStatus.failed);
      expect(api.statusCode, 500);
      expect(api.elapsed, const Duration(milliseconds: 84));
      expect(api.failureReason, '기대 200, 받은 500');
      expect(history.last.results.last.status, QaStatus.needsSetup);
    });

    test('프로젝트마다 최근 keep 번만 남긴다', () async {
      final runner = runnerWith(store: newStore(keep: 2));
      for (final trigger in [QaTrigger.manual, QaTrigger.manual, QaTrigger.staleCheck]) {
        await runner.runChecks(SampleProjects.myTeamProject.id, trigger: trigger);
      }
      await runner.runChecks(SampleProjects.popoling.id);

      final history = await runner.history(SampleProjects.myTeamProject.id);
      expect(history.map((r) => r.trigger), [QaTrigger.staleCheck, QaTrigger.manual]);
      expect(await runner.history(SampleProjects.popoling.id), hasLength(1));
    });

    test('이력을 저장하지 못해도 검사 결과는 돌려준다', () async {
      // 이력 파일 자리에 폴더가 있으면 바꿔 끼우기가 실패한다(파일이 잠긴 것과 같은 경우)
      await Directory(historyFile.path).create();
      final runner = runnerWith(http: FakeHttpProbe(responses: {'http://localhost:8080/actuator/health': 200}));

      final run = await runner.runChecks(SampleProjects.myTeamProject.id);

      expect(run.results.first.status, QaStatus.passed);
      expect(await runner.history(SampleProjects.myTeamProject.id), isEmpty);
    });

    test('이력 파일을 읽지 못하면 빈 이력으로 보고, 그동안의 이력을 덮어쓰지 않는다', () async {
      await runnerWith().runChecks(SampleProjects.myTeamProject.id);
      final saved = await historyFile.readAsString();
      final locked = runnerWith(store: QaHistoryStore(() async => throw const FileSystemException('잠김')));

      expect(await locked.history(SampleProjects.myTeamProject.id), isEmpty);
      final run = await locked.runChecks(SampleProjects.myTeamProject.id);

      expect(run.results, isNotEmpty);
      expect(await historyFile.readAsString(), saved);
    });

    test('이력 파일이 깨져 있으면 .bak 으로 옮겨 두고 빈 이력으로 새로 쓴다', () async {
      await historyFile.writeAsString('{깨짐');
      final runner = runnerWith();
      expect(await runner.history(SampleProjects.myTeamProject.id), isEmpty);

      await runner.runChecks(SampleProjects.myTeamProject.id);
      expect(await runner.history(SampleProjects.myTeamProject.id), hasLength(1));
      expect(await File('${historyFile.path}.bak').readAsString(), '{깨짐', reason: '깨진 이력은 지우지 않고 남겨 둔다');
    });

    test('JSON 이지만 모양이 다른 이력 파일도 깨진 것으로 보고 .bak 으로 옮긴다', () async {
      await historyFile.writeAsString('[1, 2]');
      final runner = runnerWith();

      await runner.runChecks(SampleProjects.myTeamProject.id);

      expect(await runner.history(SampleProjects.myTeamProject.id), hasLength(1));
      expect(await File('${historyFile.path}.bak').readAsString(), '[1, 2]');
    });

    test('동시에 두 번 검사해도 둘 다 남는다', () async {
      final runner = runnerWith();
      await Future.wait([
        runner.runChecks(SampleProjects.myTeamProject.id),
        runner.runChecks(SampleProjects.popoling.id),
      ]);
      expect(await runner.history(SampleProjects.myTeamProject.id), hasLength(1));
      expect(await runner.history(SampleProjects.popoling.id), hasLength(1));
    });
  });
}

/// connect 에 넘긴 대기 시간을 기록한다.
class _TimeoutRecorder extends FakePortProbe {
  final timeouts = <Duration>[];

  @override
  Future<ProbeResult> connect(int port, {String? host, Duration timeout = PortProbe.defaultTimeout}) {
    timeouts.add(timeout);
    return super.connect(port, host: host, timeout: timeout);
  }
}

/// 보낸 주소를 기록한다. 대상(target)에는 받은 주소를 그대로 적어 값이 새는지 볼 수 있게 한다.
class _RecordingHttp implements HttpProbe {
  _RecordingHttp({required this.ok, this.reason});

  final bool ok;
  final String? reason;
  final urls = <String>[];

  @override
  Future<ProbeResult> get(String url, {int? expectStatus, Duration timeout = HttpProbe.defaultTimeout}) async {
    urls.add(url);
    return ProbeResult(
      target: 'GET $url',
      ok: ok,
      statusCode: ok ? 200 : 500,
      elapsed: const Duration(milliseconds: 5),
      failureReason: ok ? null : reason,
    );
  }
}
