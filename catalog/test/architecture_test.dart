import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_catalog/src/architecture/architecture.dart';
import 'package:popoling_core/models.dart';

final _at = DateTime(2026, 12, 2);

ProjectPart _part(String path, PartRole role, List<String> stack, String file) =>
    ProjectPart(path: path, role: role, stack: stack, evidence: Evidence(path: file));

/// React(frontend) + Spring(backend) + MySQL(Compose) 프로젝트. AT-43 의 예.
final _shop = ProjectAnalysis(
  stack: const ['React', 'Spring Boot', 'MySQL'],
  parts: [
    _part('frontend', PartRole.frontend, const ['React'], 'frontend/package.json'),
    _part('backend', PartRole.backend, const ['Spring Boot'], 'backend/build.gradle'),
  ],
  databases: const [
    FoundThing(name: 'MySQL', evidence: [
      Evidence(path: 'docker-compose.yml', detail: 'mysql: mysql:8'), // 분석기는 `서비스 이름: 이미지`로 남긴다
      Evidence(path: 'backend/build.gradle', detail: 'mysql-connector-j'),
    ]),
  ],
  externals: const [
    FoundThing(name: 'AWS S3', evidence: [Evidence(path: 'backend/build.gradle', detail: 'aws-sdk')]),
  ],
  analyzedAt: _at,
);

/// [_shop] 에서 Compose 의 MySQL 근거 단서만 [detail] 로 바꾼다.
ProjectAnalysis _withComposeDb(String detail) => ProjectAnalysis(
      stack: _shop.stack,
      parts: _shop.parts,
      databases: [
        FoundThing(name: 'MySQL', evidence: [Evidence(path: 'docker-compose.yml', detail: detail), _shop.databases.single.evidence.last]),
      ],
      externals: _shop.externals,
      analyzedAt: _at,
    );

const _shopConfig = ProjectConfig(services: [
  ComposeService(id: 'mysql', file: 'docker-compose.yml', services: ['mysql'], ports: [3306]),
  ProcessService(id: 'api', command: ['gradlew', 'bootRun'], cwd: 'backend', ports: [8080], dependsOn: ['mysql']),
  ProcessService(id: 'web', command: ['npm', 'run', 'dev'], cwd: './frontend/', ports: [5173], dependsOn: ['api']),
]);

void main() {
  group('상자', () {
    test('부분은 역할에 따라 왼쪽(프론트엔드)·가운데(백엔드), DB·외부 연결은 오른쪽', () {
      final d = buildArchitecture(_shop, _shopConfig);
      ArchBox box(String id) => d.boxes.singleWhere((b) => b.id == id);

      expect(box('part:frontend').column, ArchColumn.client);
      expect(box('part:backend').column, ArchColumn.server);
      expect(box('db:MySQL').column, ArchColumn.data);
      expect(box('ext:AWS S3').column, ArchColumn.data);
      expect(box('part:frontend').title, 'frontend');
      expect(box('part:frontend').stack, ['React']);
      expect(box('db:MySQL').kind, ArchKind.database);
      expect(box('ext:AWS S3').kind, ArchKind.external);
    });

    test('앱(app)은 왼쪽, 기타(other)는 가운데, 루트 부분 이름은 "프로젝트 폴더"', () {
      final a = ProjectAnalysis(
        parts: [_part('.', PartRole.app, const ['Flutter'], 'pubspec.yaml'), _part('tools', PartRole.other, const [], 'tools/package.json')],
        analyzedAt: _at,
      );
      final d = buildArchitecture(a, null);
      expect(d.boxes.where((b) => b.kind != ArchKind.user).map((b) => (b.id, b.column, b.title)), [
        ('part:.', ArchColumn.client, '프로젝트 폴더'),
        ('part:tools', ArchColumn.server, 'tools'),
      ]);
    });

    test('근거는 상자에 그대로 붙는다 (부분은 표지 파일, DB 는 찾은 근거 전부)', () {
      final d = buildArchitecture(_shop, _shopConfig);
      expect(d.boxes.singleWhere((b) => b.id == 'part:backend').evidence.map((e) => e.path), ['backend/build.gradle']);
      expect(d.boxes.singleWhere((b) => b.id == 'db:MySQL').evidence.map((e) => e.toString()),
          ['docker-compose.yml (mysql: mysql:8)', 'backend/build.gradle (mysql-connector-j)']);
    });
  });

  group('실행 항목 잇기', () {
    test('프로세스 항목은 실행 폴더(cwd)가 부분 폴더와 같으면 그 상자에 (./·/ 차이는 무시)', () {
      final d = buildArchitecture(_shop, _shopConfig);
      expect(d.boxes.singleWhere((b) => b.id == 'part:frontend').serviceIds, ['web']);
      expect(d.boxes.singleWhere((b) => b.id == 'part:backend').serviceIds, ['api']);
      expect(d.boxes.singleWhere((b) => b.id == 'part:backend').ports, [8080]);
    });

    test('Compose 항목은 근거에 적힌 서비스 이름과 같으면 그 DB 상자에', () {
      final d = buildArchitecture(_shop, _shopConfig);
      final db = d.boxes.singleWhere((b) => b.id == 'db:MySQL');
      expect(db.serviceIds, ['mysql']);
      expect(db.ports, [3306]);
    });

    test('서비스 이름이 DB 와 상관없어도(예: db) 근거에 그 이름이 적혀 있으면 그 DB 상자에', () {
      const config = ProjectConfig(services: [ComposeService(id: 'db', file: 'docker-compose.yml', services: ['db'], ports: [3306])]);
      final db = buildArchitecture(_withComposeDb('db: mysql:8'), config).boxes.singleWhere((b) => b.id == 'db:MySQL');
      expect(db.serviceIds, ['db']);
      expect(db.ports, [3306]);
    });

    test('근거에 서비스 이름이 있으면 이름이 비슷하기만 한 서비스(mysql-admin)는 잇지 않는다', () {
      const config = ProjectConfig(services: [ComposeService(id: 'mysql-admin', file: 'docker-compose.yml', services: ['mysql-admin'])]);
      final d = buildArchitecture(_withComposeDb('db: mysql:8'), config);
      expect(d.boxes.singleWhere((b) => b.id == 'db:MySQL').serviceIds, isEmpty);
    });

    test('다른 Compose 파일의 같은 이름 서비스는 잇지 않는다', () {
      const config = ProjectConfig(services: [ComposeService(id: 'db', file: 'infra/docker-compose.yml', services: ['db'])]);
      final d = buildArchitecture(_withComposeDb('db: mysql:8'), config);
      expect(d.boxes.singleWhere((b) => b.id == 'db:MySQL').serviceIds, isEmpty);
    });

    test('예전에 저장한 분석(근거에 이미지만)은 서비스 이름에 DB 이미지 이름이 들어 있으면 그 DB 상자에', () {
      final db = buildArchitecture(_withComposeDb('mysql:8'), _shopConfig).boxes.singleWhere((b) => b.id == 'db:MySQL');
      expect(db.serviceIds, ['mysql']);
    });

    test('예전에 저장한 분석에서 서비스 이름이 DB 와 상관없으면(예: db) 잇지 않는다 — 틀린 상태보다 없는 상태', () {
      const config = ProjectConfig(services: [ComposeService(id: 'db', file: 'docker-compose.yml', services: ['db'], ports: [3306])]);
      final d = buildArchitecture(_withComposeDb('mysql:8'), config);
      expect(d.boxes.singleWhere((b) => b.id == 'db:MySQL').serviceIds, isEmpty);
    });

    test('하위 폴더의 이름 변형 Compose 파일(infra/docker-compose.dev.yml)도 Compose 로 본다', () {
      final analysis = ProjectAnalysis(
        parts: _shop.parts,
        databases: const [
          FoundThing(name: 'MySQL', evidence: [Evidence(path: 'infra/docker-compose.dev.yml', detail: 'db: mysql:8')]),
        ],
        analyzedAt: _at,
      );
      const config = ProjectConfig(services: [ComposeService(id: 'db', file: './infra/docker-compose.dev.yml', services: ['db'], ports: [3306])]);
      final d = buildArchitecture(analysis, config);
      final db = d.boxes.singleWhere((b) => b.id == 'db:MySQL');
      expect(db.serviceIds, ['db']);
      expect(db.place, ArchPlace.docker);
      expect(d.arrows.where((a) => a.to == 'db:MySQL'), isEmpty, reason: 'Compose 파일은 DB 를 정의할 뿐 쓰는 곳이 아니다');
    });

    test('Compose 근거 단서를 서비스 이름과 이미지로 나눈다', () {
      expect(composeDbDetail('db: mysql:8'), (service: 'db', image: 'mysql:8'));
      expect(composeDbDetail('mysql:8'), (service: null, image: 'mysql:8'), reason: '예전 분석');
      expect(composeDbDetail('cache: bitnami/redis:7.2'), (service: 'cache', image: 'bitnami/redis:7.2'));
    });

    test('Compose 서비스 이름이 부분 폴더 이름과 같으면 그 부분 상자에', () {
      const config = ProjectConfig(services: [ComposeService(id: 'backend', file: 'docker-compose.yml', services: ['backend'], ports: [8080])]);
      final d = buildArchitecture(_shop, config);
      expect(d.boxes.singleWhere((b) => b.id == 'part:backend').serviceIds, ['backend']);
    });

    test('분석이 못 알아본 실행 항목도 이름만으로 상자를 두고, 원격 항목은 클라우드 상자(역할은 짐작하지 않는다)', () {
      const config = ProjectConfig(services: [
        RemoteService(id: 'storage', ready: HttpReady(url: 'https://example.com')),
        ProcessService(id: 'docs', command: ['npm', 'start'], cwd: 'docs', ports: [4000]),
      ]);
      final d = buildArchitecture(_shop, config);
      expect(d.boxes.where((b) => b.kind != ArchKind.user).length, 6, reason: '분석 상자 4개 + 못 알아본 항목 2개');
      final docs = d.boxes.singleWhere((b) => b.id == 'svc:docs');
      expect((docs.kind, docs.column, docs.title, docs.place), (ArchKind.part, ArchColumn.server, 'docs', ArchPlace.local));
      expect(docs.path, 'docs');

      expect(docs.serviceIds, ['docs']);

      expect(docs.ports, [4000]);
      expect(docs.evidence.single.path, 'popoling.yaml');
      final storage = d.boxes.singleWhere((b) => b.id == 'svc:storage');
      expect((storage.kind, storage.column, storage.place), (ArchKind.external, ArchColumn.data, ArchPlace.cloud));
      expect(storage.evidence.single.detail, isNot(contains('example.com')), reason: '원격 주소는 상자에 담지 않는다');
    });

    test('12/09 로그 탭 실행 흐름의 항목이 구조 탭에도 같은 이름으로 모두 나온다(분석이 폴더를 못 찾은 샘플)', () {
      const config = ProjectConfig(services: [
        ComposeService(id: 'db', file: './docker-compose.yml'),
        ProcessService(id: 'api', command: ['node', 'server.js'], cwd: './api', ports: [3001], dependsOn: ['db']),
        ProcessService(id: 'web', command: ['node', 'server.js'], cwd: './web', ports: [3000], dependsOn: ['api']),
      ]);
      final a = ProjectAnalysis(
        databases: const [FoundThing(name: 'PostgreSQL', evidence: [Evidence(path: 'docker-compose.yml', detail: 'db: postgres:16')])],
        analyzedAt: _at,
      );
      final d = buildArchitecture(a, config);
      expect({for (final b in d.boxes) if (b.kind != ArchKind.user) b.serviceIds.join()}, {'db', 'api', 'web'});
      expect(d.boxes.where((b) => b.id.startsWith('svc:')).map((b) => b.title), ['api', 'web']);
      expect(d.arrows.where((x) => x.why == ArrowWhy.dependsOn).map((x) => (x.from, x.to)), [('svc:web', 'svc:api')], reason: '부분 → 부분만, DB 로는 긋지 않는다');
    });

    test('12/09 아직 확인 전이면 등록 분석의 실행 항목 초안으로 상자를 만들되 포트·상태는 붙이지 않는다', () {
      final a = ProjectAnalysis(
        services: const [ProcessService(id: 'api', command: ['node', 'a.js'], cwd: 'api', ports: [3001])],
        analyzedAt: _at,
      );
      final d = buildArchitecture(a, null);
      final api = d.boxes.singleWhere((b) => b.id == 'svc:api');
      expect(api.serviceIds, isEmpty, reason: '실행 중이라는 표시를 하지 않는다');

      expect(api.ports, isEmpty);
      expect(api.evidence.single.path, '등록 분석 초안');
    });
  });

  group('화살표 (근거가 확실할 때만)', () {
    test('dependsOn: 부분 → 부분만 긋는다 (시작 순서라 DB·외부 연결로는 긋지 않는다)', () {
      final d = buildArchitecture(_shop, _shopConfig);
      expect(d.arrows.where((a) => a.why == ArrowWhy.dependsOn).map((a) => (a.from, a.to)), [
        ('part:frontend', 'part:backend'),
      ]);
    });

    test('DB·외부 연결의 근거 파일이 부분 폴더 안에 있으면 부분 → 그것', () {
      final d = buildArchitecture(_shop, _shopConfig);
      expect(d.arrows.where((a) => a.why == ArrowWhy.evidence).map((a) => (a.from, a.to)), unorderedEquals([
        ('part:backend', 'db:MySQL'),
        ('part:backend', 'ext:AWS S3'),
      ]));
    });

    test('분석기가 만든 설정(로컬 항목이 모두 Compose 를 먼저 기다림)이어도 화면 → DB 선은 긋지 않는다', () {
      // 규칙 분석(FR-23)은 내 컴퓨터에서 띄우는 항목을 모두 Compose 항목 뒤에 세운다. 쓰는 관계가 아니라 시작 순서다.
      const config = ProjectConfig(services: [
        ComposeService(id: 'mysql', file: './docker-compose.yml', services: ['mysql'], ports: [3306]),
        ProcessService(id: 'backend', command: ['./gradlew', 'bootRun'], cwd: 'backend', ports: [8080], dependsOn: ['mysql']),
        ProcessService(id: 'frontend', command: ['npm', 'run', 'dev'], cwd: 'frontend', ports: [5173], dependsOn: ['mysql']),
      ]);
      final d = buildArchitecture(_shop, config);
      expect(d.arrows.map((a) => (a.from, a.to)), unorderedEquals([
        ('user', 'part:frontend'),
        ('part:backend', 'db:MySQL'),
        ('part:backend', 'ext:AWS S3'),
      ]));
    });

    test('같은 두 상자 사이 화살표는 하나만', () {
      final d = buildArchitecture(_shop, _shopConfig);
      expect(d.arrows.where((a) => a.from == 'part:backend' && a.to == 'db:MySQL').length, 1);
    });

    test('Compose 파일은 DB 를 정의할 뿐 쓰는 곳이 아니라 화살표 근거로 쓰지 않는다', () {
      final a = ProjectAnalysis(
        parts: [_part('.', PartRole.backend, const ['Express'], 'package.json')],
        databases: const [FoundThing(name: 'Redis', evidence: [Evidence(path: 'docker-compose.yml', detail: 'redis:7')])],
        analyzedAt: _at,
      );
      expect(buildArchitecture(a, null).arrows, isEmpty);
    });

    test('부분이 겹치면 가장 깊은 부분에서 긋는다', () {
      final a = ProjectAnalysis(
        parts: [
          _part('.', PartRole.frontend, const ['React'], 'package.json'),
          _part('server', PartRole.backend, const ['Express'], 'server/package.json'),
        ],
        databases: const [FoundThing(name: 'PostgreSQL', evidence: [Evidence(path: 'server/package.json', detail: 'pg')])],
        analyzedAt: _at,
      );
      expect(buildArchitecture(a, null).arrows.where((a) => a.why == ArrowWhy.evidence).map((a) => (a.from, a.to)), [('part:server', 'db:PostgreSQL')]);
    });

    test('dependsOn 의 양쪽이 같은 상자면 긋지 않고, 이름만으로 둔 상자와는 긋는다', () {
      const config = ProjectConfig(services: [
        ProcessService(id: 'api', command: ['a'], cwd: 'backend'),
        ProcessService(id: 'worker', command: ['b'], cwd: 'backend', dependsOn: ['api']),
        ProcessService(id: 'docs', command: ['c'], cwd: 'docs', dependsOn: ['api']),
      ]);
      final a = ProjectAnalysis(parts: [_part('backend', PartRole.backend, const [], 'backend/build.gradle')], analyzedAt: _at);
      expect(buildArchitecture(a, config).arrows.map((x) => (x.from, x.to, x.why)), [('svc:docs', 'part:backend', ArrowWhy.dependsOn)]);
    });
  });

  group('사용자 시작점', () {
    test('화면 상자가 있으면 맨 왼쪽에 사용자 상자, 웹 프론트엔드로는 HTTP', () {
      final d = buildArchitecture(_shop, _shopConfig);
      final user = d.boxes.singleWhere((b) => b.kind == ArchKind.user);
      expect(user.column, ArchColumn.entry);
      expect(user.title, '사용자');
      final a = d.arrows.singleWhere((a) => a.from == user.id);
      expect((a.to, a.label), ('part:frontend', 'HTTP'));
    });

    test('데스크톱·모바일 앱이면 라벨 없이 잇는다', () {
      final a = ProjectAnalysis(parts: [_part('.', PartRole.app, const ['Flutter'], 'pubspec.yaml')], analyzedAt: _at);
      final d = buildArchitecture(a, null);
      expect(d.arrows.single.label, isNull);
    });

    test('화면 상자가 없으면 사용자 상자도 없다', () {
      final a = ProjectAnalysis(parts: [_part('api', PartRole.backend, const ['Express'], 'api/package.json')], analyzedAt: _at);
      expect(buildArchitecture(a, null).boxes.where((b) => b.kind == ArchKind.user), isEmpty);
    });
  });

  group('묶음 (어디서 도는지)', () {
    test('Compose 로 띄우는 DB 는 Docker, 외부 연결은 클라우드, 나머지는 내 컴퓨터', () {
      final d = buildArchitecture(_shop, _shopConfig);
      ArchPlace place(String id) => d.boxes.singleWhere((b) => b.id == id).place;
      expect(place('part:frontend'), ArchPlace.local);
      expect(place('db:MySQL'), ArchPlace.docker);
      expect(place('ext:AWS S3'), ArchPlace.cloud);
    });

    test('Compose 서비스로 띄우는 부분은 Docker', () {
      const config = ProjectConfig(services: [ComposeService(id: 'backend', file: 'docker-compose.yml', services: ['backend'])]);
      final d = buildArchitecture(_shop, config);
      expect(d.boxes.singleWhere((b) => b.id == 'part:backend').place, ArchPlace.docker);
    });

    test('드라이버로만 찾은 DB 는 Docker 로 단정하지 않는다', () {
      final a = ProjectAnalysis(
        parts: [_part('server', PartRole.backend, const ['Express'], 'server/package.json')],
        databases: const [FoundThing(name: 'PostgreSQL', evidence: [Evidence(path: 'server/package.json', detail: 'pg')])],
        analyzedAt: _at,
      );
      expect(buildArchitecture(a, null).boxes.singleWhere((b) => b.id == 'db:PostgreSQL').place, ArchPlace.local);
    });
  });

  group('연결 방식 라벨 (근거로 알 수 있을 때만)', () {
    String? label(ArchDiagram d, String from, String to) => d.arrows.singleWhere((a) => a.from == from && a.to == to).label;

    test('화면 → 웹 서버 프레임워크 백엔드는 HTTP', () {
      expect(label(buildArchitecture(_shop, _shopConfig), 'part:frontend', 'part:backend'), 'HTTP');
    });

    test('Java 빌드 파일의 DB 드라이버는 JDBC, ORM 이 있으면 ORM 이름', () {
      expect(label(buildArchitecture(_shop, _shopConfig), 'part:backend', 'db:MySQL'), 'JDBC');
      final a = ProjectAnalysis(
        parts: [_part('server', PartRole.backend, const ['Express'], 'server/package.json')],
        databases: const [
          FoundThing(name: 'PostgreSQL', evidence: [
            Evidence(path: 'server/package.json', detail: 'pg'),
            Evidence(path: 'server/package.json', detail: 'prisma'),
          ]),
        ],
        analyzedAt: _at,
      );
      expect(label(buildArchitecture(a, null), 'part:server', 'db:PostgreSQL'), 'Prisma');
    });

    test('Node·Python 드라이버만 있으면 SQL, Redis·MongoDB 드라이버는 라벨 없음', () {
      final a = ProjectAnalysis(
        parts: [_part('server', PartRole.backend, const ['Express'], 'server/package.json')],
        databases: const [
          FoundThing(name: 'MySQL', evidence: [Evidence(path: 'server/package.json', detail: 'mysql2')]),
          FoundThing(name: 'Redis', evidence: [Evidence(path: 'server/package.json', detail: 'ioredis')]),
        ],
        analyzedAt: _at,
      );
      final d = buildArchitecture(a, null);
      expect(label(d, 'part:server', 'db:MySQL'), 'SQL');
      expect(label(d, 'part:server', 'db:Redis'), isNull);
    });

    test('외부 연결은 의존성으로 찾았으면 SDK, .env.example 변수 이름뿐이면 화살표 없음', () {
      expect(label(buildArchitecture(_shop, _shopConfig), 'part:backend', 'ext:AWS S3'), 'SDK');
    });

    test('백엔드끼리·라벨을 모르는 의존은 라벨 없음', () {
      const config = ProjectConfig(services: [
        ProcessService(id: 'web', command: ['a'], cwd: 'frontend', dependsOn: ['api']),
        ProcessService(id: 'api', command: ['b'], cwd: 'api'),
      ]);
      final a = ProjectAnalysis(
        parts: [_part('frontend', PartRole.frontend, const ['React'], 'frontend/package.json'), _part('api', PartRole.backend, const ['Python'], 'api/requirements.txt')],
        analyzedAt: _at,
      );
      expect(label(buildArchitecture(a, config), 'part:frontend', 'part:api'), isNull);
    });
  });

  group('로고', () {
    test('부분은 프레임워크를 언어·도구보다 먼저 (Java + Spring Boot → Spring Boot)', () {
      final a = ProjectAnalysis(
        parts: [
          _part('backend', PartRole.backend, const ['Java', 'Spring Boot'], 'backend/build.gradle'),
          _part('web', PartRole.frontend, const ['Vite', 'React'], 'web/package.json'),
        ],
        analyzedAt: _at,
      );
      final d = buildArchitecture(a, null);
      expect(d.boxes.singleWhere((b) => b.id == 'part:backend').logo, 'springboot');
      expect(d.boxes.singleWhere((b) => b.id == 'part:web').logo, 'react');
    });

    test('DB·외부 연결은 이름으로, 로고가 없으면 null (글자 배지)', () {
      final d = buildArchitecture(_shop, _shopConfig);
      expect(d.boxes.singleWhere((b) => b.id == 'db:MySQL').logo, 'mysql');
      expect(d.boxes.singleWhere((b) => b.id == 'ext:AWS S3').logo, isNull);
    });

    test('로고 이름마다 PNG 파일이 있다', () {
      for (final name in techLogos.values) {
        expect(File('assets/tech/$name.png').existsSync(), isTrue, reason: name);
      }
    });
  });

  group('AI 근거(AI-01, 단서 AI)는 확실한 근거가 아니라 선·잇기에 쓰지 않는다', () {
    ProjectAnalysis withAi({List<FoundThing> databases = const [], List<FoundThing> externals = const [], List<ProjectPart>? parts}) => ProjectAnalysis(
          parts: parts ?? _shop.parts,
          databases: [..._shop.databases, ...databases],
          externals: [..._shop.externals, ...externals],
          analyzedAt: _at,
        );

    test('AI 가 댄 근거 파일이 부분 폴더 안이어도 화살표를 긋지 않는다', () {
      final d = buildArchitecture(
        withAi(
          databases: const [FoundThing(name: 'Redis', evidence: [Evidence(path: 'backend/src/main/resources/application.yml', detail: 'AI')])],
          externals: const [FoundThing(name: 'Stripe', evidence: [Evidence(path: 'frontend/src/pay.ts', detail: 'AI')])],
        ),
        _shopConfig,
      );
      expect(d.arrows.where((a) => a.to == 'db:Redis' || a.to == 'ext:Stripe'), isEmpty);
    });

    test('근거 경로가 (AI) 여도 루트 폴더 상자에서 긋지 않는다', () {
      final d = buildArchitecture(
        withAi(
          parts: [_part('.', PartRole.backend, const ['Node.js'], 'package.json')],
          databases: const [FoundThing(name: 'Redis', evidence: [Evidence(path: '(AI)', detail: 'AI')])],
        ),
        null,
      );
      expect(d.arrows.where((a) => a.to == 'db:Redis'), isEmpty);
    });

    test('AI 근거로는 Compose 항목을 DB 상자에 잇지 않는다(이름에 ai 가 들어간 mail 등)', () {
      const config = ProjectConfig(services: [ComposeService(id: 'mail', file: 'docker-compose.yml', services: ['mail'], ports: [1025])]);
      final d = buildArchitecture(withAi(databases: const [FoundThing(name: 'Redis', evidence: [Evidence(path: 'docker-compose.yml', detail: 'AI')])]), config);
      expect(d.boxes.singleWhere((b) => b.id == 'db:Redis').serviceIds, isEmpty);
    });
  });

  test('분석 결과가 비어 있어도 실행 항목은 상자로 나오고, 분석도 항목도 없으면 아무것도 없다', () {
    final d = buildArchitecture(ProjectAnalysis(analyzedAt: _at), _shopConfig);
    expect(d.boxes.every((b) => b.id.startsWith('svc:')), isTrue, reason: '분석이 못 알아본 항목은 이름만으로 둔 상자');
    expect(d.boxes.length, _shopConfig.services.length);
    final empty = buildArchitecture(ProjectAnalysis(analyzedAt: _at), null);
    expect(empty.boxes, isEmpty);
    expect(empty.arrows, isEmpty);
  });

  group('CI/CD (배포 대상 상자·배포 점선 화살표)', () {
    const cd = Pipeline(
      name: 'CD Backend',
      file: '.github/workflows/cd.yml',
      kind: PipelineKind.deploy,
      partPaths: ['backend'],
      targets: [FoundThing(name: 'AWS EC2 (SSH)', evidence: [Evidence(path: '.github/workflows/cd.yml', detail: '9줄 aws ec2')])],
    );
    const ci = Pipeline(name: 'CI Front', file: '.github/workflows/ci.yml', kind: PipelineKind.ci, partPaths: ['./frontend/']);

    ProjectAnalysis withPipelines(List<Pipeline> ps, {List<FoundThing>? externals}) => ProjectAnalysis(
          parts: _shop.parts,
          databases: _shop.databases,
          externals: externals ?? const [],
          pipelines: ps,
          analyzedAt: _at,
        );

    test('배포 대상은 클라우드 줄 상자, 이은 부분 → 대상은 배포 화살표', () {
      final d = buildArchitecture(withPipelines([cd, ci]), null);
      final box = d.boxes.singleWhere((b) => b.id == 'deploy:AWS EC2 (SSH)');
      expect(box.kind, ArchKind.deploy);
      expect(box.column, ArchColumn.data);
      expect(box.place, ArchPlace.cloud);
      expect(box.evidence.single.detail, '9줄 aws ec2');
      final a = d.arrows.singleWhere((a) => a.to == box.id);
      expect((a.from, a.why, a.label), ('part:backend', ArrowWhy.deploy, '배포'));
    });

    test('부분 상자에 CI·배포 표시를 단다 (./frontend/ 도 frontend)', () {
      final d = buildArchitecture(withPipelines([cd, ci]), null);
      expect(d.boxes.singleWhere((b) => b.id == 'part:backend').badges, ['배포']);
      expect(d.boxes.singleWhere((b) => b.id == 'part:frontend').badges, ['CI']);
    });

    test('부분에 이어지지 않은 배포는 상자만 두고 화살표는 긋지 않는다', () {
      const loose = Pipeline(name: 'Deploy', file: 'd.yml', kind: PipelineKind.deploy, targets: [FoundThing(name: 'Vercel')]);
      final d = buildArchitecture(withPipelines([loose]), null);
      expect(d.boxes.map((b) => b.id), contains('deploy:Vercel'));
      expect(d.arrows.where((a) => a.why == ArrowWhy.deploy), isEmpty);
    });

    test('외부 연결로도 찾은 같은 대상(AWS)은 상자 하나에 근거를 모은다', () {
      final d = buildArchitecture(
        withPipelines([cd], externals: const [FoundThing(name: 'AWS', evidence: [Evidence(path: '.env.example', detail: 'AWS_REGION')])]),
        null,
      );
      expect(d.boxes.where((b) => b.title.startsWith('AWS')).map((b) => b.id), ['ext:AWS']);
      expect(d.boxes.singleWhere((b) => b.id == 'ext:AWS').evidence.map((e) => e.detail), ['AWS_REGION', '9줄 aws ec2']);
      expect(d.arrows.singleWhere((a) => a.to == 'ext:AWS').why, ArrowWhy.deploy);
    });

    test('CI 워크플로만 있으면 배포 상자도 배포 화살표도 없다', () {
      final d = buildArchitecture(withPipelines([ci]), null);
      expect(d.boxes.where((b) => b.kind == ArchKind.deploy), isEmpty);
      expect(d.arrows.where((a) => a.why == ArrowWhy.deploy), isEmpty);
    });
  });
}
