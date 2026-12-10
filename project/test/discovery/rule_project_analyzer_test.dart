import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart' show ConfigValidator;
import 'package:popoling_core/models.dart';
import 'package:popoling_project/src/discovery/rule_project_analyzer.dart';
import 'package:popoling_project/src/schema_config_validator.dart';

import 'helpers.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('popoling_analyzer'));
  tearDown(() => dir.delete(recursive: true));

  Future<ProjectAnalysis> analyze({void Function(AnalysisStep)? onStep}) =>
      RuleProjectAnalyzer(const SchemaConfigValidator(), clock: () => DateTime(2026, 11, 30)).analyze(dir.path, onStep: onStep);

  ProcessService proc(ProjectAnalysis a, String id) => a.services.whereType<ProcessService>().firstWhere((s) => s.id == id);

  test('AT-38 샘플: db(compose) → backend(./gradlew bootRun, 8080) · frontend(npm run dev, 5173)', () async {
    await writeFiles(dir, at38Files);
    final a = await analyze();
    expect(a.services.map((s) => s.id), ['db', 'backend', 'frontend']);
    final db = a.services.first as ComposeService;
    expect(db.file, './docker-compose.yml');
    expect(db.ready, isA<ComposeHealthyReady>());
    final fe = proc(a, 'frontend');
    expect(fe.command, ['npm', 'run', 'dev']);
    expect(fe.cwd, 'frontend');
    expect(fe.ports, [5173]);
    expect(fe.dependsOn, ['db']);
    expect(fe.ready, isA<PortReady>());
    final be = proc(a, 'backend');
    expect(be.command, ['./gradlew', 'bootRun']);
    expect(be.ports, [8080]);
    expect(a.stack, ['Java', 'Spring Boot', 'Node.js', 'React', 'Vite', 'MySQL', 'AWS']);
    expect(a.apis.length, 3);
    expect(a.hasFrontAndBack, isTrue);
    expect(a.sources, {AnalysisSource.rules});
    // 환경 점검 초안: npm 은 도구, ./gradlew 는 프로젝트 스크립트라 뺀다, Compose 가 있으니 Docker
    expect(a.requires.map((r) => r.toMap()), [{'cli': 'npm'}, {'docker': true}]);
  });

  ComposeService compose(ProjectAnalysis a, String id) => a.services.whereType<ComposeService>().firstWhere((s) => s.id == id);

  test('AT-41: Compose 로 전부 띄우면 서비스마다 Docker 항목, build 폴더는 로컬 항목 없음', () async {
    await writeFiles(dir, {
      ...at38Files,
      'docker-compose.yml': 'services:\n'
          '  db:\n    image: mysql:8\n    healthcheck:\n      test: ["CMD", "mysqladmin", "ping"]\n'
          '  backend:\n    build: ./backend\n    ports: ["8080:8080"]\n    depends_on: [db]\n'
          '  frontend:\n    build:\n      context: ./frontend/\n    ports: ["127.0.0.1:5173:5173/tcp"]\n'
          '    depends_on:\n      backend:\n        condition: service_started\n',
    });
    final a = await analyze();
    expect(a.services.map((s) => s.id), ['db', 'backend', 'frontend']);
    expect(a.services.whereType<ProcessService>(), isEmpty);
    final db = compose(a, 'db'), be = compose(a, 'backend'), fe = compose(a, 'frontend');
    expect([db.services, be.services, fe.services], [['db'], ['backend'], ['frontend']]);
    expect([db.file, be.file], ['./docker-compose.yml', './docker-compose.yml']);
    expect([db.dependsOn, be.dependsOn, fe.dependsOn], [<String>[], ['db'], ['backend']]);
    expect([db.ports, be.ports, fe.ports], [<int>[], [8080], [5173]]);
    // Docker 는 컨테이너가 뜨자마자 내 컴퓨터 쪽 포트를 열어 두므로, 포트 열림이 아니라 healthcheck 로 본다
    expect([db.ready, be.ready, fe.ready], everyElement(isA<ComposeHealthyReady>()));
  });

  test('끝나는 서비스(service_completed_successfully)와 profiles 서비스는 항목으로 만들지 않는다 (#181 리뷰)', () async {
    await writeFiles(dir, {
      'compose.yml': 'services:\n'
          '  db:\n    image: postgres:16\n'
          '  migrate:\n    image: flyway/flyway\n    depends_on: [db]\n'
          '  api:\n    image: my/api\n    ports: ["8080:8080"]\n'
          '    depends_on:\n      db:\n        condition: service_healthy\n      migrate:\n        condition: service_completed_successfully\n'
          '  adminer:\n    image: adminer\n    profiles: [tools]\n    depends_on: [db]\n',
    });
    final a = await analyze();
    expect(a.services.map((s) => s.id), ['db', 'api'], reason: 'migrate 는 api 를 띄울 때 Compose 가 알아서 돌리고, adminer 는 프로필을 켜야 뜬다');
    expect(compose(a, 'api').dependsOn, ['db'], reason: '만들지 않은 항목은 기다리지 않는다');
    expect(compose(a, 'api').file, './compose.yml');
  });

  test('한 폴더에 Compose 파일이 여럿이면 Docker 가 읽는 첫 파일 하나만 쓴다', () async {
    await writeFiles(dir, {
      'compose.yaml': 'services:\n  db:\n    image: mysql:8\n',
      'docker-compose.yml': 'services:\n  old:\n    image: mysql:5\n',
    });
    final a = await analyze();
    expect(a.services.map((s) => s.id), ['db']);
  });

  test('Compose 에 없는 폴더만 로컬 명령, 로컬 항목은 Compose 의 DB·도구만 기다린다(폴더를 빌드하는 Compose 항목은 부르는 근거가 있을 때만)', () async {
    await writeFiles(dir, {
      ...at38Files,
      'docker-compose.yml': 'services:\n  db:\n    image: mysql:8\n  backend:\n    build: backend\n    depends_on: [db]\n',
    });
    final a = await analyze();
    expect(a.services.map((s) => s.id), ['db', 'backend', 'frontend']);
    expect(compose(a, 'backend').ready, isA<ComposeHealthyReady>());
    final fe = proc(a, 'frontend');
    expect(fe.command, ['npm', 'run', 'dev']);
    expect(fe.dependsOn, ['db'], reason: 'frontend 가 backend 를 부른다는 근거(proxy·API 주소)가 없다');
  });

  test('루트에 Compose 가 있으면 하위 폴더의 배포용 Compose(deploy/…prod.yml)는 실행 항목으로 만들지 않는다 (#285 리뷰)', () async {
    await writeFiles(dir, {
      'docker-compose.yml': 'services:\n  db:\n    image: mysql:8\n    ports: ["3306:3306"]\n',
      'deploy/docker-compose.prod.yml': 'services:\n  db:\n    image: mysql:8\n    ports: ["3306:3306"]\n  nginx:\n    image: nginx\n    ports: ["80:80"]\n',
    });
    final a = await analyze();
    expect(a.services.map((s) => s.id), ['db'], reason: '같은 -p popoling-<id> 로 띄우면 두 파일의 db 가 엉킨다');
  });

  test('배포용 이름 변형(prod·production·staging)만 있으면 고르지 않는다', () async {
    await writeFiles(dir, {
      'docker-compose.prod.yml': 'services:\n  web:\n    image: nginx\n',
      'compose.staging.yaml': 'services:\n  web:\n    image: nginx\n',
    });
    final a = await analyze();
    expect(a.services, isEmpty);
  });

  test('하위 폴더(docker/)의 Compose 는 그 파일 폴더 기준으로 build 를 풀어, 그 폴더는 로컬로 또 띄우지 않는다', () async {
    await writeFiles(dir, {
      ...({...at38Files}..remove('docker-compose.yml')),
      'docker/docker-compose.yml': 'services:\n  db:\n    image: mysql:8\n  api:\n    build: ../backend\n    depends_on: [db]\n',
    });
    final a = await analyze();
    expect(a.services.map((s) => s.id), ['db', 'backend', 'frontend'], reason: 'api 가 backend 폴더를 빌드한다');
    expect(compose(a, 'backend').file, './docker/docker-compose.yml');
    expect(compose(a, 'backend').services, ['api']);
    expect(a.databases.single.evidence.first.path, 'docker/docker-compose.yml');
  });

  test('부분 폴더의 Compose 는 그 폴더 기준으로 build 를 보고, 쓸 수 없는 이름·확실하지 않은 포트는 고친다·뺀다', () async {
    await writeFiles(dir, {
      ...at38Files,
      'docker-compose.yml': 'services:\n  db:\n    image: mysql:8\n',
      'backend/docker-compose.yml': 'services:\n  my.api:\n    build: .\n    ports: ["3000", 9000, "\${PORT}:80", "8000-8001:8000-8001", {published: 8443, target: 443}]\n'
          '  my.worker:\n    image: my/worker\n',
    });
    final a = await analyze();
    expect(a.services.map((s) => s.id), ['db', 'backend', 'my-worker', 'frontend'], reason: 'my.api 는 backend 폴더를 빌드해서 폴더 이름, my.worker 는 쓸 수 없는 글자만 고친다');
    final api = compose(a, 'backend');
    expect(api.file, './backend/docker-compose.yml');
    expect(api.services, ['my.api']);
    expect(api.ports, [8443]);
  });

  test('Compose 서비스가 부분 폴더를 빌드하면 항목 이름은 그 폴더 이름(구조 탭이 그 폴더 상자에 잇는다), Compose 서비스 이름은 그대로', () async {
    await writeFiles(dir, {
      ...({...at38Files}..remove('docker-compose.yml')),
      'docker-compose.yml': 'services:\n  db:\n    image: mysql:8\n  api:\n    build: ./backend\n    ports: ["8080:8080"]\n    depends_on: [db]\n'
          '  nginx:\n    image: nginx\n    depends_on: [api]\n',
    });
    final a = await analyze();
    expect(a.services.map((s) => s.id), ['db', 'backend', 'nginx', 'frontend']);
    expect(compose(a, 'backend').services, ['api']);
    expect(compose(a, 'nginx').dependsOn, ['backend'], reason: 'Compose 의 depends_on 도 새 이름으로');
  });

  test('한 폴더를 두 서비스가 빌드하면 이름을 바꾸지 않는다(어느 쪽이 그 폴더인지 모른다)', () async {
    await writeFiles(dir, {
      ...({...at38Files}..remove('docker-compose.yml')),
      'docker-compose.yml': 'services:\n  api:\n    build: ./backend\n  worker:\n    build: ./backend\n',
    });
    final a = await analyze();
    expect(a.services.whereType<ComposeService>().map((s) => s.id), ['api', 'worker']);
  });

  group('화면이 부르는 서버(화면 → 서버 선)', () {
    Future<ProcessService> frontendWith(Map<String, String> extra) async {
      await writeFiles(dir, {...at38Files, ...extra});
      return proc(await analyze(), 'frontend');
    }

    test('Vite proxy 가 backend 포트를 가리키면 frontend 가 backend 를 기다린다', () async {
      final fe = await frontendWith({
        'frontend/vite.config.ts': "export default defineConfig({ server: { port: 5173, proxy: { '/api': 'http://localhost:8080' } } })\n",
      });
      expect(fe.dependsOn, ['db', 'backend']);
    });

    test('.env.example 의 API 주소(VITE_API_URL)도 본다', () async {
      final fe = await frontendWith({'frontend/.env.example': 'VITE_APP_TITLE=shop\nVITE_API_URL=http://localhost:8080/api\n'});
      expect(fe.dependsOn, ['db', 'backend']);
    });

    test('package.json 의 "proxy"(Create React App)도 본다', () async {
      final fe = await frontendWith({
        'frontend/package.json': '{"name":"web","proxy":"http://127.0.0.1:8080","scripts":{"dev":"vite"},"dependencies":{"react":"18"},"devDependencies":{"vite":"5"}}',
      });
      expect(fe.dependsOn, ['db', 'backend']);
    });

    test('Compose 로 띄우는 backend 를 가리켜도 기다린다', () async {
      await writeFiles(dir, {
        ...({...at38Files}..remove('docker-compose.yml')),
        'docker-compose.yml': 'services:\n  db:\n    image: mysql:8\n  api:\n    build: ./backend\n    ports: ["8080:8080"]\n',
        'frontend/vite.config.js': "export default { server: { proxy: { '/api': { target: 'http://localhost:8080', changeOrigin: true } } } }\n",
      });
      expect(proc(await analyze(), 'frontend').dependsOn, ['db', 'backend']);
    });

    test('서버가 화면 주소를 적어 두어도(로그인 돌아올 주소 등) 서버 → 화면 선을 만들지 않고, 두 항목 다 남는다 (#285 리뷰)', () async {
      await writeFiles(dir, {
        ...at38Files,
        'frontend/vite.config.ts': "export default { server: { proxy: { '/api': 'http://localhost:8080' } } }\n",
        'backend/.env.example': 'KAKAO_API_REDIRECT_URI=http://localhost:5173/oauth\n',
      });
      final a = await analyze();
      expect(a.services.map((s) => s.id), ['db', 'backend', 'frontend'], reason: '서로 기다리는 순환이 생겨 둘 다 빠지면 안 된다');
      expect(proc(a, 'frontend').dependsOn, ['db', 'backend']);
      expect(proc(a, 'backend').dependsOn, ['db'], reason: '부르는 포트는 화면(프론트엔드)에서만 본다');
    });

    test('맞는 포트가 없거나 proxy 가 아닌 주소면 더하지 않는다', () async {
      final fe = await frontendWith({
        'frontend/vite.config.ts': "export default { server: { proxy: { '/api': 'http://localhost:9999' } } }\n",
        'frontend/.env.example': 'VITE_SITE_URL=http://localhost:8080\n',
      });
      expect(fe.dependsOn, ['db']);
    });
  });

  test('YAML 병합 키(<<: *기본값)로 쓴 Compose 서비스도 이미지·포트를 읽는다', () async {
    await writeFiles(dir, {
      'docker-compose.yml': 'x-db: &db\n  image: postgres:16\n  ports: ["5432:5432"]\n'
          'services:\n  db:\n    <<: *db\n    restart: always\n  db2:\n    <<: [*db]\n    ports: ["5433:5432"]\n',
    });
    final a = await analyze();
    expect(a.databases.single.name, 'PostgreSQL');
    expect(compose(a, 'db').ports, [5432]);
    expect(compose(a, 'db2').ports, [5433], reason: '자기 키가 병합한 값보다 앞선다');
  });

  test('변수 포트는 기본값을 읽고(\${DB_PORT:-3307}), 기본값이 없으면 뺀다', () async {
    await writeFiles(dir, {
      'docker-compose.yml': 'services:\n  db:\n    image: mysql:8\n    ports: ["\${DB_PORT:-3307}:3306", "\${ADMIN_PORT}:8080", {published: "\${WEB-8443}", target: 443}]\n',
    });
    expect(compose(await analyze(), 'db').ports, [3307, 8443]);
  });

  test('pnpm-lock.yaml 이 있으면 pnpm, scripts 에 dev 가 없고 start 만 있으면 [pm, start]', () async {
    await writeFiles(dir, {'package.json': '{"scripts":{"start":"node a.js"},"dependencies":{"express":"4"}}', 'pnpm-lock.yaml': ''});
    final s = (await analyze()).services.single as ProcessService;
    expect(s.command, ['pnpm', 'start']);
    expect(s.id, 'api');
    expect(s.cwd, '.');
  });

  test('scripts 의 --port 3001 을 포트로', () async {
    await writeFiles(dir, {'package.json': '{"scripts":{"dev":"next dev --port 3001"},"dependencies":{"next":"14"}}'});
    expect(((await analyze()).services.single as ProcessService).ports, [3001]);
  });

  test('manage.py 면 python manage.py runserver, 포트 8000', () async {
    await writeFiles(dir, {'requirements.txt': 'django\n', 'manage.py': ''});
    final s = (await analyze()).services.single as ProcessService;
    expect(s.command, ['python', 'manage.py', 'runserver']);
    expect(s.ports, [8000]);
  });

  test('Flutter 앱은 flutter run, 포트 없음. 라이브러리 폴더는 항목을 만들지 않는다', () async {
    await writeFiles(dir, {
      'pubspec.yaml': 'name: a\ndependencies:\n  flutter:\n    sdk: flutter\n',
      'macos/a': '',
      'core/pubspec.yaml': 'name: core\ndependencies:\n  flutter:\n    sdk: flutter\n',
    });
    final s = (await analyze()).services.single as ProcessService;
    expect(s.command, ['flutter', 'run']);
    expect(s.ports, isEmpty);
    expect(s.id, 'app');
    expect(s.ready, isA<LogReady>().having((r) => r.pattern, 'pattern', 'Flutter run key commands'));
  });

  test('.git 만 있는 폴더는 services 0개(실행 방법 못 찾음)', () async {
    await Directory('${dir.path}/.git').create();
    expect((await analyze()).services, isEmpty);
  });

  test('onStep 은 stack, structure, services, done 순서', () async {
    await writeFiles(dir, {'package.json': '{}'});
    final steps = <AnalysisStep>[];
    await analyze(onStep: steps.add);
    expect(steps, AnalysisStep.values);
  });

  test('id 가 겹치면 -2 를 붙인다', () async {
    // 루트 express(api) 와 하위 폴더 api(express) — 둘 다 id 후보가 api
    await writeFiles(dir, {
      'package.json': '{"scripts":{"start":"node a"},"dependencies":{"express":"4"}}',
      'api/package.json': '{"scripts":{"start":"node b"},"dependencies":{"express":"4"}}',
    });
    expect((await analyze()).services.map((s) => s.id), ['api', 'api-2']);
  });

  test('한 줄 설명을 채운다', () async {
    await writeFiles(dir, {'package.json': '{"description":"작은 쇼핑몰"}'});
    expect((await analyze()).summary, '작은 쇼핑몰');
  });

  test('종류를 모르는 DB 는 스택 태그에 넣지 않는다', () async {
    await writeFiles(dir, {'package.json': '{"dependencies":{"prisma":"5"}}'});
    final a = await analyze();
    expect(a.databases.single.name, 'DB 사용(종류 모름)');
    expect(a.stack, ['Node.js']);
  });

  test('두 단계 아래 부분도 실행 항목이 된다: 이름은 마지막 폴더 이름, cwd 는 부분 경로 (#290)', () async {
    await writeFiles(dir, {
      'Frontend/hur_app/pubspec.yaml': 'dependencies:\n  flutter:\n    sdk: flutter\n',
      'Frontend/hur_app/macos/x': '',
      'Backend/node_server/package.json': '{"scripts":{"start":"node server.js"},"dependencies":{"express":"4"}}',
    });
    final a = await analyze();
    expect(a.services.map((s) => s.id), ['node_server', 'hur_app']);
    expect(proc(a, 'node_server').cwd, 'Backend/node_server');
    expect(proc(a, 'hur_app').command, ['flutter', 'run']);
  });

  test('FastAPI 는 app/main.py 의 변수 이름으로 uvicorn 을 켠다(#290)', () async {
    await writeFiles(dir, {
      'backend/requirements.txt': 'fastapi\nuvicorn\n',
      'backend/app/main.py': 'from fastapi import FastAPI\napi = FastAPI()\n',
    });
    final s = proc(await analyze(), 'backend');
    expect(s.command, ['python', '-m', 'uvicorn', 'app.main:api']);
    expect(s.ports, [8000]);
  });

  test('프로젝트 맨 위의 gradlew 로 backend/build.gradle 을 켠다(#290)', () async {
    await writeFiles(dir, {
      'gradlew': '#!/bin/sh\n',
      'backend/build.gradle': "id 'org.springframework.boot'",
    });
    expect(proc(await analyze(), 'backend').command, ['../gradlew', 'bootRun']);
  });

  group('#315 검증에 걸려 뺀 항목', () {
    const composeFiles = {
      'docker-compose.yml': 'services:\n'
          '  db:\n    image: mysql:8\n'
          '  backend:\n    build: ./backend\n    ports: ["8080:8080"]\n    depends_on: [db]\n'
          '  frontend:\n    build: ./frontend\n    ports: ["5173:5173"]\n    depends_on: [backend]\n',
    };

    /// 정해 둔 항목을 순환으로 걸리게 하고, 그 뒤 검증은 진짜 검증기가 한다.
    Future<ProjectAnalysis> analyzeWith(Set<String> cyclic) =>
        RuleProjectAnalyzer(_Flagging(cyclic), clock: () => DateTime(2026, 12, 9)).analyze(dir.path);

    test('빠진 항목의 이름과 이유를 분석 결과에 남긴다', () async {
      await writeFiles(dir, {...at38Files, ...composeFiles});
      final a = await analyzeWith({'backend'});
      expect(a.services.map((s) => s.id), ['db', 'frontend']);
      expect([for (final s in a.skipped) (s.id, s.reason)], [('backend', '서로 기다리는 순환')]);
    });

    test('빠진 항목을 기다리던 의존은 함께 정리해 초안이 다시 검증에 걸리지 않는다', () async {
      await writeFiles(dir, {...at38Files, ...composeFiles});
      final a = await analyzeWith({'backend'});
      expect(compose(a, 'frontend').dependsOn, isEmpty, reason: 'backend 를 기다리던 의존이 사라진다');
      expect(compose(a, 'frontend').ports, [5173], reason: '나머지 설정은 그대로');
      expect(const SchemaConfigValidator().validate(ProjectConfig(services: a.services)), isEmpty);
    });

    test('다른 항목을 기다리는 의존은 그대로 둔다', () async {
      await writeFiles(dir, {...at38Files, ...composeFiles});
      final a = await analyzeWith({'frontend'});
      expect(a.services.map((s) => s.id), ['db', 'backend']);
      expect(compose(a, 'backend').dependsOn, ['db']);
    });

    test('실제로 순환하는 구성도 두 항목을 빼고 이유를 남긴다', () async {
      await writeFiles(dir, {
        ...at38Files,
        'docker-compose.yml': 'services:\n'
            '  db:\n    image: mysql:8\n'
            '  backend:\n    build: ./backend\n    depends_on: [frontend]\n'
            '  frontend:\n    build: ./frontend\n    depends_on: [backend]\n',
      });
      final a = await analyze();
      expect(a.services.map((s) => s.id), ['db']);
      expect({for (final s in a.skipped) s.id}, {'backend', 'frontend'});
      expect(a.skipped.every((s) => s.reason == '서로 기다리는 순환'), isTrue);
    });

    test('아무것도 안 빠졌으면 skipped 는 비어 있고, 저장하고 읽어도 같다', () async {
      await writeFiles(dir, at38Files);
      final a = await analyze();
      expect(a.skipped, isEmpty);
      expect(a.toMap().containsKey('skipped'), isFalse, reason: '빈 칸은 저장하지 않는다(예전 파일과 같은 모양)');
      final cyc = await analyzeWith({'backend'});
      final back = ProjectAnalysis.fromMap(cyc.toMap());
      expect([for (final s in back.skipped) (s.id, s.reason)], [for (final s in cyc.skipped) (s.id, s.reason)]);
    });
  });
}

/// 정해 둔 id 의 항목을 순환으로 걸린 것처럼 알리는 검증기. 한 번만 걸고 그 뒤에는 진짜 검증기로 본다.
class _Flagging implements ConfigValidator {
  _Flagging(this.cyclic);

  final Set<String> cyclic;
  var _first = true;

  @override
  List<ConfigIssue> validate(ProjectConfig config) {
    if (!_first) return const SchemaConfigValidator().validate(config);
    _first = false;
    return [
      for (final (i, s) in config.services.indexed)
        if (cyclic.contains(s.id)) ConfigIssue(path: 'services[$i].dependsOn', message: '서로 기다려요'),
    ];
  }
}
