import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_project/src/discovery/rules/api_rule.dart';
import 'package:popoling_project/src/discovery/rules/database_rule.dart';
import 'package:popoling_project/src/discovery/rules/external_rule.dart';
import 'package:popoling_project/src/discovery/rules/folder_reader.dart';
import 'package:popoling_project/src/discovery/rules/parts_rule.dart';

import 'helpers.dart';

void main() {
  late Directory dir;
  late FolderReader r;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('popoling_structure');
    r = FolderReader(dir.path);
  });
  tearDown(() => dir.delete(recursive: true));

  test('compose 의 db 서비스(mysql:8)와 의존성 mysql2 를 MySQL 하나로 합치고, Compose 근거에는 서비스 이름을 남긴다', () async {
    await writeFiles(dir, {
      'docker-compose.yml': 'services:\n  db:\n    image: mysql:8\n',
      'api/package.json': '{"dependencies":{"express":"4","mysql2":"3"}}',
    });
    final dbs = await findDatabases(r, await findParts(r));
    expect(dbs.single.name, 'MySQL');
    expect(dbs.single.evidence.map((e) => e.toString()), ['docker-compose.yml (db: mysql:8)', 'api/package.json (mysql2)'], reason: '구조 탭이 서비스 이름으로 Compose 항목을 DB 상자에 잇는다');
  });

  test('prisma 만 있으면 "DB 사용(종류 모름)"', () async {
    await writeFiles(dir, {'package.json': '{"dependencies":{"prisma":"5"}}'});
    expect((await findDatabases(r, await findParts(r))).single.name, 'DB 사용(종류 모름)');
  });

  test('prisma 와 pg 가 함께 있으면 PostgreSQL 하나, prisma 근거는 그쪽에 붙는다', () async {
    await writeFiles(dir, {'package.json': '{"dependencies":{"prisma":"5","pg":"8"}}'});
    final dbs = await findDatabases(r, await findParts(r));
    expect(dbs.single.name, 'PostgreSQL');
    expect(dbs.single.evidence.map((e) => e.detail), containsAll(['pg', 'prisma']));
  });

  test('AT-38 샘플: build.gradle 의 software.amazon.awssdk 는 AWS', () async {
    await writeFiles(dir, at38Files);
    final ext = await findExternals(r, await findParts(r));
    expect(ext.single.name, 'AWS');
    expect(ext.single.evidence.single.path, 'backend/build.gradle');
  });

  test('aws-sdk 의존성과 .env.example 의 AWS_ACCESS_KEY_ID 를 AWS 하나로', () async {
    await writeFiles(dir, {'package.json': '{"dependencies":{"aws-sdk":"2"}}', '.env.example': 'AWS_ACCESS_KEY_ID=\nPORT=3000\n'});
    final ext = await findExternals(r, await findParts(r));
    expect(ext.single.name, 'AWS');
    expect(ext.single.evidence.map((e) => e.toString()), ['package.json (aws-sdk)', '.env.example (AWS_ACCESS_KEY_ID)']);
  });

  test('.env 의 AWS_SECRET 은 읽지 않는다 — .env 만 있으면 외부 연결 0개', () async {
    await writeFiles(dir, {'package.json': '{}', '.env': 'AWS_SECRET_ACCESS_KEY=real\nFIREBASE_KEY=x\n'});
    expect(await findExternals(r, await findParts(r)), isEmpty);
  });

  test('.env.example 의 값은 근거에 남기지 않는다(이름만)', () async {
    await writeFiles(dir, {'package.json': '{}', '.env.example': 'AWS_ACCESS_KEY_ID=AKIAEXAMPLE\n'});
    final ext = await findExternals(r, await findParts(r));
    expect(ext.single.evidence.single.toString(), isNot(contains('AKIAEXAMPLE')));
  });

  test('firebase·@supabase/supabase-js·@google-cloud/storage 를 각각 찾는다', () async {
    await writeFiles(dir, {'package.json': '{"dependencies":{"firebase":"10","@supabase/supabase-js":"2","@google-cloud/storage":"7"}}'});
    expect((await findExternals(r, await findParts(r))).map((e) => e.name), ['Firebase', 'Supabase', 'Google Cloud']);
  });

  test('AT-38 샘플: backend/src/main/resources/openapi.yaml 의 경로 3개를 ApiRoute 3개로', () async {
    await writeFiles(dir, at38Files);
    final apis = await findApis(r, await findParts(r));
    expect(apis.map((a) => '${a.method} ${a.path}'), ['GET /api/orders', 'GET /api/users', 'POST /api/users']);
    expect(apis.first.evidence.path, 'backend/src/main/resources/openapi.yaml');
  });

  test('깨진 openapi.yaml 은 API 0개로, 예외 없음', () async {
    await writeFiles(dir, {'package.json': '{}', 'openapi.yaml': 'paths: [: bad'});
    expect(await findApis(r, await findParts(r)), isEmpty);
  });

  test('API 는 200개까지만', () async {
    final paths = [for (var i = 0; i < 250; i++) '  /p$i:\n    get: {}'].join('\n');
    await writeFiles(dir, {'package.json': '{}', 'swagger.yaml': 'paths:\n$paths\n'});
    expect((await findApis(r, await findParts(r))).length, 200);
  });

  group('Compose 파일 찾기: 이름 변형·하위 폴더', () {
    const db = 'services:\n  db:\n    image: mysql:8\n';
    Future<List<String>> find(Map<String, String> files) async {
      await writeFiles(dir, files);
      return findComposeFiles(r, await findParts(r));
    }

    test('이름 변형(docker-compose.dev.yml)만 있어도 찾는다', () async {
      expect(await find({'docker-compose.dev.yml': db}), ['docker-compose.dev.yml']);
    });

    test('표준 이름이 있으면 변형은 읽지 않는다(Docker 가 기본으로 읽는 파일)', () async {
      expect(await find({'docker-compose.yml': db, 'docker-compose.prod.yml': db}), ['docker-compose.yml']);
    });

    test('변형만 여럿이면 dev·local 이 들어간 것 먼저', () async {
      expect(await find({'compose.prod.yaml': db, 'compose.local.yaml': db}), ['compose.local.yaml']);
    });

    test('변형만 여럿이고 dev·local 이 없으면 이름순 첫 파일', () async {
      expect(await find({'docker-compose.prod.yml': db, 'docker-compose.ci.yml': db}), ['docker-compose.ci.yml']);
    });

    test('override 파일만 있으면 읽지 않는다(기본 파일에 덧붙이는 조각이라)', () async {
      expect(await find({'docker-compose.override.yml': db}), isEmpty);
    });

    test('하위 폴더 두 단계까지(docker/, deploy/local/)의 Compose 파일도 찾는다', () async {
      expect(await find({'docker/docker-compose.yml': db, 'deploy/local/compose.yaml': db}), ['deploy/local/compose.yaml', 'docker/docker-compose.yml']);
    });

    test('세 단계 아래·node_modules·examples·tests 안은 찾지 않는다', () async {
      expect(
        await find({
          'a/b/c/docker-compose.yml': db,
          'node_modules/pkg/docker-compose.yml': db,
          'examples/demo/docker-compose.yml': db,
          'tests/docker-compose.yml': db,
        }),
        isEmpty,
      );
    });

    test('하위 폴더 Compose 로 찾은 DB 는 그 파일 경로를 근거로 남긴다', () async {
      await writeFiles(dir, {'infra/docker-compose.dev.yml': db});
      final dbs = await findDatabases(r, await findParts(r));
      expect(dbs.single.evidence.map((e) => e.toString()), ['infra/docker-compose.dev.yml (db: mysql:8)']);
    });
  });

  test('DB 이미지 이름 변형(bitnami/postgresql, mysql-server, redis-stack, postgis, pgvector, bitnami/mongodb)과 레지스트리 주소가 붙은 이미지도 그 DB 로 본다', () async {
    await writeFiles(dir, {
      'docker-compose.yml': 'services:\n'
          '  a:\n    image: bitnami/postgresql:16\n'
          '  b:\n    image: mysql/mysql-server:8.0\n'
          '  c:\n    image: redis/redis-stack:latest\n'
          '  d:\n    image: postgis/postgis:16-3.4\n'
          '  e:\n    image: pgvector/pgvector:pg16\n'
          '  f:\n    image: bitnami/mongodb:7.0\n'
          '  g:\n    image: localhost:5000/mariadb:11\n',
    });
    final dbs = {for (final d in await findDatabases(r, await findParts(r))) d.name: d.evidence.map((e) => e.detail).toList()};
    expect(dbs.keys.toSet(), {'PostgreSQL', 'MySQL', 'Redis', 'MongoDB', 'MariaDB'});
    expect(dbs['PostgreSQL'], ['a: bitnami/postgresql:16', 'd: postgis/postgis:16-3.4', 'e: pgvector/pgvector:pg16']);
    expect(dbs['MariaDB'], ['g: localhost:5000/mariadb:11']);
  });

  test('DB 관리 화면·모니터링 이미지(mongo-express, redis-commander, postgres-exporter, phpmyadmin, adminer)는 DB 로 보지 않는다', () async {
    await writeFiles(dir, {
      'docker-compose.yml': 'services:\n'
          '  a:\n    image: mongo-express\n'
          '  b:\n    image: rediscommander/redis-commander\n'
          '  c:\n    image: prometheuscommunity/postgres-exporter\n'
          '  d:\n    image: phpmyadmin\n'
          '  e:\n    image: adminer\n',
    });
    expect(await findDatabases(r, await findParts(r)), isEmpty);
  });

}
