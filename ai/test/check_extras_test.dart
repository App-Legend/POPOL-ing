import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_ai/src/check_extras.dart';
import 'package:popoling_ai/src/code_check.dart';
import 'package:popoling_ai/src/project_scan_source.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';

/// 일부러 설치 경로·설명을 담아 돌려주는 환경 점검. 보내는 글에 새지 않는지 본다.
class _PathyEnv implements EnvChecker {
  @override
  Future<List<EnvCheckResult>> check(List<Requirement> requires) async => [
        for (final r in requires)
          EnvCheckResult(
            requirement: r,
            status: EnvStatus.passed,
            foundVersion: '20.11.0',
            message: r'C:\Users\suyeon\secret-folder 에서 찾았어요',
            installPath: r'C:\Users\suyeon\AppData\nodejs\node.exe',
          ),
      ];
}

class _BrokenEnv implements EnvChecker {
  @override
  Future<List<EnvCheckResult>> check(List<Requirement> requires) async => throw StateError('점검 실패');
}

/// `app/` 의 Registry 와 같은 규칙(없으면 StateError)의 테스트용 구현.
class _Registry implements AppRegistry {
  final Map<Type, Object> _services = {};

  @override
  void provide<T extends Object>(T service) => _services[T] = service;

  @override
  T read<T extends Object>() => (_services[T] ?? (throw StateError('$T 구현이 등록되지 않았습니다.'))) as T;

  @override
  void route(String path, WidgetBuilder builder) {}

  @override
  void tab(ProjectTab tab) {}

  @override
  List<ProjectTab> get tabs => const [];
}

Project project(ProjectConfig? config) =>
    Project(id: 'shop', name: 'shop', folderPath: '/work/shop', registeredAt: DateTime(2026, 12, 1), config: config);

RunSummary run(ItemOutcome outcome) => RunSummary(
      projectId: 'shop',
      startedAt: DateTime(2026, 12, 8, 10),
      finishedAt: DateTime(2026, 12, 8, 10, 1),
      items: [ItemResult(item: const ItemRef(projectId: 'shop', serviceId: 'api'), outcome: outcome)],
    );

CheckExtrasBuilder builder({
  ProjectConfig? config,
  EnvChecker? env,
  Future<RunSummary?> Function(String)? lastRun,
  ProjectAnalysisStore? analyses,
  Map<String, String> files = const {},
  Future<String?> Function(List<String> args, String folder)? git,
}) =>
    CheckExtrasBuilder(
      projects: FakeProjectRepository(projects: [project(config)]),
      env: env,
      lastRun: lastRun,
      analyses: analyses,
      readText: (path) async => files[path.replaceAll(r'\', '/')],
      runGit: git ?? (args, folder) async => null,
    );

void main() {
  group('커밋 기록(#338)', () {
    String rec(String hash, String subject, List<String> files) => '\x1e$hash\x1f$subject\n\n${files.join('\n')}\n';

    test('프로젝트 폴더에서 git log 를 인자 배열로 부르고, 번호·제목·바꾼 파일 이름을 읽는다', () async {
      final dir = await Directory.systemTemp.createTemp('popoling_fakegit');
      addTearDown(() => dir.delete(recursive: true));
      await Directory('${dir.path}/.git').create();
      List<String>? called;
      String? where;
      final e = await CheckExtrasBuilder(
        projects: FakeProjectRepository(projects: [Project(id: 'shop', name: 'shop', folderPath: dir.path, registeredAt: DateTime(2026, 12, 1))]),
        readText: (_) async => null,
        runGit: (args, folder) async {
        called = args;
        where = folder;
          return rec('a1b2c3d', 'feat: 로그인 화면', ['web/login.tsx', 'web/api.ts']) + rec('e4f5a6b', 'fix', ['README.md']);
        },
      ).build('shop');
      expect(where, dir.path);
      expect(called, containsAllInOrder(['log', '-n', '$maxCheckCommits', '--no-merges']));
      expect(called!.last, '.', reason: '이 폴더를 건드린 커밋만');
      expect(called!.join(' '), isNot(contains('%an')), reason: '작성자 이름은 읽지 않는다');
      expect(called!.join(' '), isNot(contains('%ae')));
      expect(called!.join(' '), isNot(contains('%b')), reason: '본문도 읽지 않는다');
      expect([for (final c in e.commits) '${c.hash} | ${c.subject} | ${c.files.join(', ')}'], [
        'a1b2c3d | feat: 로그인 화면 | web/login.tsx, web/api.ts',
        'e4f5a6b | fix | README.md',
      ]);
    });

    test('파일이 많은 커밋은 10개까지만 쓰고 "외 N개"', () {
      final c = CheckExtrasBuilder.parseGitLog(rec('abc', 'chore: 잠금 파일', [for (var i = 0; i < 25; i++) 'f$i']));
      expect(c.single.files, hasLength(11));
      expect(c.single.files.last, '외 15개');
    });

    test('git 이 없거나 저장소가 아니면(실행 실패) 빈 목록', () async {
      expect((await builder(git: (args, folder) async => null).build('shop')).commits, isEmpty);
      expect(CheckExtrasBuilder.parseGitLog(''), isEmpty);
    });

    test('실제 git: 임시 저장소의 커밋을 읽고 병합 커밋은 빼며, 작성자 이메일은 결과에 없다', () async {
      final git = await Process.run('git', ['--version']).then((r) => r.exitCode == 0).catchError((Object _) => false);
      if (!git) {
        markTestSkipped('git 없음');
        return;
      }
      final dir = await Directory.systemTemp.createTemp('popoling_git');
      addTearDown(() => dir.delete(recursive: true));
      Future<void> g(List<String> a) async {
        final r = await Process.run('git', ['-c', 'user.name=테스트', '-c', 'user.email=secret@example.com', '-c', 'commit.gpgsign=false', ...a], workingDirectory: dir.path);
        expect(r.exitCode, 0, reason: '${r.stderr}');
      }

      await g(['init', '-q', '-b', 'main']);
      await File('${dir.path}/앱.txt').writeAsString('1');
      await g(['add', '.']);
      await g(['commit', '-q', '-m', 'feat: 첫 커밋', '-m', '본문은 보내지 않는다']);
      await g(['checkout', '-q', '-b', 'side']);
      await File('${dir.path}/b.txt').writeAsString('2');
      await g(['add', '.']);
      await g(['commit', '-q', '-m', 'fix: 옆 가지']);
      await g(['checkout', '-q', 'main']);
      await g(['merge', '-q', '--no-ff', '-m', 'Merge branch side', 'side']);

      final b = CheckExtrasBuilder(
        projects: FakeProjectRepository(projects: [Project(id: 'g', name: 'g', folderPath: dir.path, registeredAt: DateTime(2026, 12, 11))]),
        readText: (_) async => null,
      );
      final commits = (await b.build('g')).commits;
      expect(commits.map((c) => c.subject), ['fix: 옆 가지', 'feat: 첫 커밋']);
      expect(commits.last.files, ['앱.txt'], reason: '한글 파일 이름 그대로');
      final all = commits.map((c) => '${c.hash} ${c.subject} ${c.files}').join();
      expect(all, isNot(contains('secret@example.com')));
      expect(all, isNot(contains('테스트')));
      expect(all, isNot(contains('본문은')));
    });

    test('#347 실제 git: 저장소가 바로 안쪽 폴더 하나에 있고 커밋 제목이 UTF-8 이 아니어도, 커밋과 README 를 읽는다', () async {
      final git = await Process.run('git', ['--version']).then((r) => r.exitCode == 0).catchError((Object _) => false);
      if (!git) {
        markTestSkipped('git 없음');
        return;
      }
      final dir = await Directory.systemTemp.createTemp('popoling_inner');
      addTearDown(() => dir.delete(recursive: true));
      final repo = await Directory('${dir.path}/app').create();
      Future<void> g(List<String> a) async {
        final r = await Process.run('git', ['-c', 'user.name=t', '-c', 'user.email=t@example.com', '-c', 'commit.gpgsign=false', ...a], workingDirectory: repo.path);
        expect(r.exitCode, 0, reason: '${r.stderr}');
      }

      await g(['init', '-q', '-b', 'main']);
      await File('${repo.path}/a.txt').writeAsString('1');
      await g(['add', 'a.txt']);
      await File('${dir.path}/msg.txt').writeAsBytes([...'fix: '.codeUnits, 0xC7, 0xD1, 0xB1, 0xDB]); // CP949 로 쓴 "한글"
      await g(['commit', '-q', '-F', '${dir.path}/msg.txt']);
      await File('${dir.path}/README.md').writeAsString('# 앱');

      CheckExtrasBuilder b() => CheckExtrasBuilder(
            projects: FakeProjectRepository(projects: [Project(id: 'i', name: 'i', folderPath: dir.path, registeredAt: DateTime(2026, 12, 13))]),
          );
      final e = await b().build('i');
      expect(e.readme?.text, '# 앱', reason: '커밋을 못 읽어도 README 는 남아야 한다');
      expect(e.commits.single.subject, startsWith('fix: '));
      expect(e.commits.single.files, ['a.txt']);

      await Directory('${dir.path}/other/.git').create(recursive: true);
      expect((await b().build('i')).commits, isEmpty, reason: '안쪽 저장소가 둘이면 어느 것인지 모른다');
    });

    test('저장소가 아닌 폴더에서는 git 을 띄우지 않는다', () async {
      final dir = await Directory.systemTemp.createTemp('popoling_nogit');
      addTearDown(() => dir.delete(recursive: true));
      expect(await CheckExtrasBuilder.hasGit(dir.path), isFalse, reason: '임시 폴더 위로 .git 이 없다');
      var called = false;
      final e = await CheckExtrasBuilder(
        projects: FakeProjectRepository(projects: [Project(id: 'n', name: 'n', folderPath: dir.path, registeredAt: DateTime(2026, 12, 11))]),
        readText: (_) async => null,
        runGit: (args, folder) async {
          called = true;
          return 'x';
        },
      ).build('n');
      expect(called, isFalse);
      expect(e.commits, isEmpty);
    });

    test('폴더가 없으면 git 을 부르지 않고 빈 목록', () async {
      final b = CheckExtrasBuilder(
        projects: FakeProjectRepository(projects: [Project(id: 'x', name: 'x', folderPath: '/없는/폴더', registeredAt: DateTime(2026, 12, 11))]),
        readText: (_) async => null,
      );
      expect((await b.build('x')).commits, isEmpty);
    });
  });

  group('README', () {
    test('폴더 맨 위의 README 를 앞 200줄만 읽는다', () async {
      final text = [for (var i = 1; i <= 250; i++) '줄 $i'].join('\n');
      final e = await builder(files: {'/work/shop/README.md': text}).build('shop');
      expect(e.readme?.path, 'README.md');
      expect(e.readme!.text.split('\n'), hasLength(200));
      expect(e.readme!.text, startsWith('줄 1\n'));
    });

    test('README.md 가 없으면 readme.md·README 도 찾아 보고, 하나도 없으면 null', () async {
      expect((await builder(files: {'/work/shop/readme.md': '# 앱'}).build('shop')).readme?.path, 'readme.md');
      expect((await builder(files: {'/work/shop/README': '# 앱'}).build('shop')).readme?.path, 'README');
      expect((await builder().build('shop')).readme, isNull);
    });

    test('하위 폴더의 README 는 보내지 않는다', () async {
      final e = await builder(files: {'/work/shop/api/README.md': '# api'}).build('shop');
      expect(e.readme, isNull);
    });
  });

  group('실행 정보', () {
    ProjectConfig config(List<ServiceConfig> services, {List<Requirement> requires = const []}) => ProjectConfig(services: services, requires: requires);

    test('아는 것이 하나도 없으면 실행 정보를 보내지 않는다(null)', () async {
      expect((await builder().build('shop')).runInfo, isNull);
      expect((await builder(config: const ProjectConfig()).build('shop')).runInfo, isNull);
    });

    test('실행 항목은 이름·명령·폴더·포트를 한 줄로', () async {
      final e = await builder(config: config(const [
        ProcessService(id: 'api', command: ['node', 'server.js'], ports: [3001]),
        ProcessService(id: 'web', command: ['npm', 'run', 'dev'], cwd: 'web', ports: [5173, 5174]),
        ComposeService(id: 'db', file: './docker-compose.yml', services: ['postgres'], ports: [5432]),
        RemoteService(id: 'cloud', ready: HttpReady(url: 'https://prod.example.com/health')),
      ])).build('shop');
      expect(e.runInfo!.items, [
        'api: node server.js · 포트 3001',
        'web: npm run dev · 폴더 web · 포트 5173, 5174',
        'db: docker compose ./docker-compose.yml (서비스 postgres) · 포트 5432',
        'cloud: 원격 연결 확인',
      ]);
    });

    test('환경 변수 값·.env 파일 이름·원격 주소·내 컴퓨터 경로는 넣지 않는다', () async {
      final e = await builder(config: config(const [
        ProcessService(
          id: 'api',
          command: ['node', 'server.js'],
          cwd: r'C:\Users\suyeon\work\shop',
          env: {'DB_PASSWORD': 'hunter2'},
          envFile: '.env',
          ready: HttpReady(url: 'http://internal.example.com:8080/health'),
        ),
        RemoteService(id: 'cloud', ready: HttpReady(url: 'https://prod.example.com/health')),
      ])).build('shop');
      final all = e.runInfo!.items.join('\n');
      for (final leaked in ['hunter2', 'DB_PASSWORD', '.env', 'suyeon', 'example.com', 'internal']) {
        expect(all, isNot(contains(leaked)), reason: leaked);
      }
      expect(e.runInfo!.items.first, 'api: node server.js');
    });

    test('도구는 이름·버전만, 설치 경로와 설명은 넣지 않는다', () async {
      final e = await builder(
        config: config(const [], requires: const [CliRequirement('node', version: '>=18'), DockerRequirement()]),
        env: _PathyEnv(),
      ).build('shop');
      expect(e.runInfo!.tools, ['node 20.11.0', 'docker 20.11.0']);
      final all = e.runInfo!.tools.join('\n');
      expect(all, isNot(contains('suyeon')));
      expect(all, isNot(contains(r'\')));
    });

    test('설치 안 됨·버전 불일치·Docker 꺼짐을 구분해 적는다', () async {
      final e = await builder(
        config: config(const [], requires: const [CliRequirement('node', version: '>=20'), CliRequirement('java'), DockerRequirement()]),
        env: FakeEnvChecker(installed: {'node': '18.0.0'}, dockerRunning: false),
      ).build('shop');
      expect(e.runInfo!.tools, ['node 18.0.0 (필요 >=20)', 'java 없음', 'docker 꺼져 있음']);
    });

    test('Windows 처럼 확인하지 않고 넘긴 Xcode 는 있다고 보내지 않는다', () async {
      final cfg = config(const [], requires: const [SdkRequirement(SdkRequirement.xcode), SdkRequirement(SdkRequirement.android)]);
      final e = await builder(config: cfg, env: _VersionlessPass()).build('shop');
      expect(e.runInfo!.tools, ['xcode 확인 못 함', 'android 있음']);
    });

    test('환경 점검이 없거나 실패해도 나머지는 보낸다', () async {
      final cfg = config(const [ProcessService(id: 'api', command: ['node', 'a.js'])], requires: const [CliRequirement('node')]);
      expect((await builder(config: cfg).build('shop')).runInfo!.tools, isEmpty);
      final broken = await builder(config: cfg, env: _BrokenEnv()).build('shop');
      expect(broken.runInfo!.tools, isEmpty);
      expect(broken.runInfo!.items, ['api: node a.js']);
    });

    test('마지막 전체 실행: 성공·실패·기록 없음', () async {
      final cfg = config(const [ProcessService(id: 'api', command: ['node', 'a.js'])]);
      expect((await builder(config: cfg, lastRun: (_) async => run(ItemOutcome.ok)).build('shop')).runInfo!.lastRunSucceeded, isTrue);
      expect((await builder(config: cfg, lastRun: (_) async => run(ItemOutcome.failed)).build('shop')).runInfo!.lastRunSucceeded, isFalse);
      expect((await builder(config: cfg, lastRun: (_) async => null).build('shop')).runInfo!.lastRunSucceeded, isNull);
      expect((await builder(config: cfg, lastRun: (_) async => throw StateError('x')).build('shop')).runInfo!.lastRunSucceeded, isNull);
    });

    test('등록 분석이 찾은 API 는 방식과 경로만', () async {
      final store = FakeProjectAnalysisStore();
      await store.save(
        'shop',
        ProjectAnalysis(
          analyzedAt: DateTime(2026, 12, 1),
          apis: const [ApiRoute(method: 'GET', path: '/products', evidence: Evidence(path: 'api/routes.js', detail: 'express'))],
        ),
      );
      final e = await builder(analyses: store).build('shop');
      expect(e.runInfo!.apis, ['GET /products']);
      expect(e.runInfo!.apis.join(), isNot(contains('routes.js')));
    });
  });

  group('앱에 등록된 계약으로 만들기', () {
    final cfg = ProjectConfig(
      services: const [ProcessService(id: 'api', command: ['node', 'a.js'], ports: [3001])],
      requires: const [CliRequirement('node')],
    );
    Project shop() => Project(id: 'shop', name: 'shop', folderPath: '/work/shop', registeredAt: DateTime(2026, 12, 1), config: cfg);

    test('설정·환경 점검·분석 저장소를 등록된 것에서 꺼내 쓴다', () async {
      final repo = FakeProjectRepository(projects: [shop()]);
      final store = FakeProjectAnalysisStore();
      await store.save('shop', ProjectAnalysis(analyzedAt: DateTime(2026, 12, 1), apis: const [ApiRoute(method: 'POST', path: '/orders', evidence: Evidence(path: 'a.js'))]));
      final app = _Registry()
        ..provide<ProjectRepository>(repo)
        ..provide<EnvChecker>(FakeEnvChecker(installed: {'node': '20.11.0'}))
        ..provide<Orchestrator>(FakeOrchestrator(repo))
        ..provide<ProjectAnalysisStore>(store);
      final e = await CheckExtrasBuilder.fromRegistry(app, readText: (_) async => null).build('shop');
      expect(e.runInfo!.items, ['api: node a.js · 포트 3001']);
      expect(e.runInfo!.tools, ['node 20.11.0']);
      expect(e.runInfo!.lastRunSucceeded, isNull, reason: '전체 실행을 한 번도 안 했다');
      expect(e.runInfo!.apis, ['POST /orders']);
    });

    test('아직 등록되지 않은 계약(환경 점검·실행기·분석 저장소)은 없는 대로 만든다', () async {
      final app = _Registry()..provide<ProjectRepository>(FakeProjectRepository(projects: [shop()]));
      final e = await CheckExtrasBuilder.fromRegistry(app, readText: (_) async => null).build('shop');
      expect(e.runInfo!.items, ['api: node a.js · 포트 3001']);
      expect(e.runInfo!.tools, isEmpty);
      expect(e.runInfo!.apis, isEmpty);
    });
  });

  group('ProjectScanSource 와 이어 붙이기', () {
    test('만든 README·실행 정보를 그대로 넘기고, 커밋은 아직 비어 있다', () async {
      final source = ProjectScanSource(
        FakeProjectScan(FakeProjectRepository()),
        extras: (id) => builder(config: const ProjectConfig(services: [ProcessService(id: 'api', command: ['node', 'a.js'])]), files: {'/work/shop/README.md': '# 앱'}).build(id),
      );
      final e = await source.extras('shop');
      expect(e.readme?.path, 'README.md');
      expect(e.runInfo!.items, ['api: node a.js']);
      expect(e.commits, isEmpty, reason: '커밋 기록은 C 의 규칙 검사에 칸이 생긴 뒤에 잇는다');
    });

    test('만드는 쪽이 없거나 실패하면 빈 재료', () async {
      expect((await ProjectScanSource(FakeProjectScan(FakeProjectRepository())).extras('shop')).readme, isNull);
      final broken = ProjectScanSource(FakeProjectScan(FakeProjectRepository()), extras: (_) async => throw StateError('x'));
      expect((await broken.extras('shop')).runInfo, isNull);
    });
  });
}

/// 모두 버전 없이 통과로 답한다.
class _VersionlessPass implements EnvChecker {
  @override
  Future<List<EnvCheckResult>> check(List<Requirement> requires) async =>
      [for (final r in requires) EnvCheckResult(requirement: r, status: EnvStatus.passed)];
}
