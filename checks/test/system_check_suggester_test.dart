import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/health/system_check_suggester.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';

void main() {
  late Directory dir;
  late FakeProjectAnalysisStore analysis;
  late FakeHttpProbe http;
  late FakePortProbe ports;
  late SystemCheckSuggester suggester;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('popoling_suggest');
    analysis = FakeProjectAnalysisStore();
    http = FakeHttpProbe(responses: {'http://localhost:8080/health': 200, 'https://api.example.com/health': 200});
    ports = FakePortProbe(inUse: [const PortInUse(3306)]);
    suggester = SystemCheckSuggester(analysis: () => analysis, http: () => http, ports: () => ports);
  });
  tearDown(() => dir.delete(recursive: true));

  Future<void> write(String path, String text) async {
    final file = File('${dir.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  Project project() => Project(id: 'shop', name: 'shop', folderPath: dir.path, registeredAt: DateTime(2026));
  ProcessService api({List<int> p = const [8080], String cwd = './backend', ReadyCondition ready = const NoneReady()}) =>
      ProcessService(id: 'api', command: const ['x'], cwd: cwd, ports: p, ready: ready);
  Future<CheckSuggestion> suggest(ServiceConfig s) => suggester.suggest(project(), s);
  List<String?> urls(CheckSuggestion s) => [for (final o in s.options) o.url];

  group('이미 적힌 값', () {
    test('준비 조건의 주소는 추측하지 않고 그대로 쓴다', () async {
      final s = await suggest(api(ready: const HttpReady(url: 'http://localhost:9000/ping', expectStatus: 204)));
      expect(s.name, 'api 헬스');
      expect(urls(s), ['http://localhost:9000/ping']);
      expect(s.options.single.expectStatus, 204);
      expect(s.note, isNull);
    });

    test('외부 서버의 포트 조건은 그 호스트로 채운다', () async {
      final s = await suggest(const RemoteService(id: 'mq', ready: PortReady(port: 5672, host: 'mq.example.com')));
      expect(s.name, 'mq 포트');
      expect(s.options.single.port, 5672);
      expect(s.options.single.host, 'mq.example.com');
    });
  });

  group('DB 는 포트만', () {
    test('분석 결과의 compose 이미지로 DB 를 안다', () async {
      await analysis.save(
        'shop',
        ProjectAnalysis(
          databases: const [FoundThing(name: 'PostgreSQL', evidence: [Evidence(path: 'compose.yaml', detail: 'store: postgres:16')])],
          analyzedAt: DateTime(2026),
        ),
      );
      final s = await suggest(const ComposeService(id: 'store', file: './compose.yaml', services: ['store'], ports: [15432]));
      expect(s.name, 'store 포트');
      expect(s.options.single.port, 15432);
      expect(s.options.single.url, isNull);
    });

    test('분석 결과가 없으면 알려진 DB 포트로 안다', () async {
      final s = await suggest(const ComposeService(id: 'db', file: './compose.yaml', ports: [3306]));
      expect(s.name, 'db 포트');
      expect(s.options.single.port, 3306);
    });
  });

  group('Docker 항목', () {
    test('코드 폴더를 빌드하지 않는 이미지는 포트만', () async {
      final s = await suggest(const ComposeService(id: 'mosquitto', file: './compose.yaml', services: ['mosquitto'], ports: [1883]));
      expect(s.name, 'mosquitto 포트');
      expect(s.options.single.port, 1883);
      expect(s.portOnly, isTrue);
    });

    test('포트를 몰라도 포트만 칸으로 연다', () async {
      final s = await suggest(const ComposeService(id: 'db', file: './compose.yaml'));
      expect(s.options, isEmpty);
      expect(s.portOnly, isTrue);
    });

    test('내 코드 폴더를 빌드하면 주소로 채운다', () async {
      await analysis.save(
        'shop',
        ProjectAnalysis(
          parts: const [ProjectPart(path: 'services/query', role: PartRole.backend, evidence: Evidence(path: 'services/query/requirements.txt'))],
          analyzedAt: DateTime(2026),
        ),
      );
      await write('services/query/main.py', '@app.get("/health")');
      final s = await suggest(const ComposeService(id: 'query', file: './compose.yaml', services: ['query'], ports: [8000]));
      expect(urls(s), ['http://localhost:8000/health']);
      expect(s.portOnly, isFalse);
    });
  });

  group('헬스 경로', () {
    test('Spring Actuator 의존성이 있으면 /actuator/health', () async {
      await write('backend/build.gradle', "implementation 'org.springframework.boot:spring-boot-starter-actuator'");
      final s = await suggest(api());
      expect(urls(s), ['http://localhost:8080/actuator/health']);
      expect(s.note, isNull);
    });

    test('Spring 설정이 경로를 바꾸면 추측하지 않는다', () async {
      await write('backend/build.gradle', 'spring-boot-starter-actuator');
      await write('backend/src/main/resources/application.yml', 'server:\n  servlet:\n    context-path: /shop\n');
      final s = await suggest(api());
      expect(urls(s), ['http://localhost:8080/']);
      expect(s.note, contains('Spring 설정'));
    });

    test('서버 포트와 management 설정이 따로 있는 흔한 설정은 /actuator/health 그대로다', () async {
      await write('backend/pom.xml', '<artifactId>spring-boot-starter-actuator</artifactId>');
      await write('backend/src/main/resources/application.properties',
          'server.port=8080\nmanagement.endpoints.web.exposure.include=health\n# support import\n');
      await write('backend/src/main/resources/application-local.yml',
          'server:\n  port: 8080\nmanagement:\n  endpoints:\n    web:\n      exposure:\n        include: health\n');
      expect(urls(await suggest(api())), ['http://localhost:8080/actuator/health']);
    });

    test('actuator 를 다른 포트로 옮겼으면 추측하지 않는다', () async {
      await write('backend/build.gradle', 'spring-boot-starter-actuator');
      for (final (name, text) in const [
        ('application.properties', 'management.server.port=9090'),
        ('application.yml', 'management:\n  # 관리용\n  server:\n    port: 9090\n'),
        ('application.yaml', 'management.server:\n  port: 9090\n'),
      ]) {
        await write('backend/src/main/resources/$name', text);
        expect(urls(await suggest(api())), ['http://localhost:8080/'], reason: name);
        await File('${dir.path}/backend/src/main/resources/$name').delete();
      }
    });

    test('코드의 health 경로를 찾고 여럿이면 후보로 준다', () async {
      await write('backend/server.js', "app.get('/healthz', ok)\napp.get(\"/api/health\", ok)");
      await write('backend/node_modules/x/index.js', "app.get('/health', ok)");
      final s = await suggest(api());
      expect(urls(s), ['http://localhost:8080/api/health', 'http://localhost:8080/healthz']);
    });

    test('어디에 붙는지 모르는 router 경로는 쓰지 않는다', () async {
      await write('backend/routes.js', "router.get('/health', ok)");
      final s = await suggest(api());
      expect(urls(s), ['http://localhost:8080/']);
      expect(s.note, contains('경로를 못 찾았'));
    });

    test('FastAPI 경로', () async {
      await write('backend/main.py', '@app.get("/health")\ndef health(): ...');
      expect(urls(await suggest(api(p: [8000]))), ['http://localhost:8000/health']);
    });

    test('Next.js 의 api/health 라우트', () async {
      await write('web/app/api/health/route.ts', 'export function GET() {}');
      expect(urls(await suggest(api(cwd: 'web', p: [3000]))), ['http://localhost:3000/api/health']);
    });

    test('화면 서버는 첫 주소', () async {
      await write('web/package.json', '{"devDependencies":{"vite":"^5.0.0"}}');
      final s = await suggest(api(cwd: './web', p: [5173]));
      expect(urls(s), ['http://localhost:5173/']);
      expect(s.note, isNull);
    });

    test('포트가 여럿이면 포트마다 후보', () async {
      final s = await suggest(api(p: [8080, 9090]));
      expect(urls(s), ['http://localhost:8080/', 'http://localhost:9090/']);
    });

    test('포트를 모르면 비워 두고 이유를 알린다', () async {
      final s = await suggest(api(p: const []));
      expect(s.options, isEmpty);
      expect(s.note, contains('포트'));
    });

    test('프로젝트 폴더 밖은 읽지 않는다', () async {
      await write('inside/a.txt', '');
      await write('outside.js', "app.get('/health', ok)");
      final inner = Project(id: 'shop', name: 'shop', folderPath: '${dir.path}/inside', registeredAt: DateTime(2026));
      final s = await suggester.suggest(inner, api(cwd: '..'));
      expect(urls(s), ['http://localhost:8080/']);
    });
  });

  group('한 번 확인', () {
    test('이 컴퓨터 주소와 포트는 확인한다', () async {
      expect((await suggester.tryOnce(const CheckConfig(name: 'a', url: 'http://localhost:8080/health')))!.ok, isTrue);
      expect((await suggester.tryOnce(const CheckConfig(name: 'a', port: 3306)))!.ok, isTrue);
    });

    test('외부 서버나 \${이름} 이 든 값은 보내지 않는다', () async {
      expect(await suggester.tryOnce(const CheckConfig(name: 'a', url: 'https://api.example.com/health')), isNull);
      expect(await suggester.tryOnce(const CheckConfig(name: 'a', port: 3306, host: 'db.example.com')), isNull);
      expect(await suggester.tryOnce(const CheckConfig(name: 'a', url: r'http://localhost:8080/h?t=${TOKEN}')), isNull);
    });
  });
}
