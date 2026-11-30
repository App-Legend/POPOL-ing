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

  test('compose 의 mysql:8 이미지와 의존성 mysql2 를 MySQL 하나로 합친다', () async {
    await writeFiles(dir, {
      'docker-compose.yml': 'services:\n  db:\n    image: mysql:8\n',
      'api/package.json': '{"dependencies":{"express":"4","mysql2":"3"}}',
    });
    final dbs = await findDatabases(r, await findParts(r));
    expect(dbs.single.name, 'MySQL');
    expect(dbs.single.evidence.map((e) => e.toString()), ['docker-compose.yml (mysql:8)', 'api/package.json (mysql2)']);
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
}
