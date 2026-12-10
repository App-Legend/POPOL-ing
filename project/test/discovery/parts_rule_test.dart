import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_project/src/discovery/rules/folder_reader.dart';
import 'package:popoling_project/src/discovery/rules/parts_rule.dart';

import 'helpers.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('popoling_parts'));
  tearDown(() => dir.delete(recursive: true));

  test('frontend(React+Vite)·backend(Spring) 를 부분 둘로, 역할과 스택을 붙인다', () async {
    await writeFiles(dir, at38Files);
    final parts = await findParts(FolderReader(dir.path));
    expect(parts.map((p) => p.path), ['backend', 'frontend']);
    expect(parts.map((p) => p.role), [PartRole.backend, PartRole.frontend]);
    expect(parts[0].stack, ['Java', 'Spring Boot']);
    expect(parts[1].stack, ['Node.js', 'React', 'Vite']);
    expect(parts[0].evidence.path, 'backend/build.gradle');
  });

  test('Flutter 앱의 android 폴더는 Java 서버로 보지 않는다', () async {
    await writeFiles(dir, {'pubspec.yaml': 'name: a\ndependencies:\n  flutter:\n    sdk: flutter\n', 'android/build.gradle.kts': ''});
    final parts = await findParts(FolderReader(dir.path));
    expect(parts.single.path, '.');
    expect(parts.single.role, PartRole.app);
  });

  test('루트에만 package.json(express) 이면 부분 하나, path 는 "."', () async {
    await writeFiles(dir, {'package.json': '{"dependencies":{"express":"4"}}'});
    final parts = await findParts(FolderReader(dir.path));
    expect(parts.single.path, '.');
    expect(parts.single.role, PartRole.backend);
    expect(parts.single.stack, ['Node.js', 'Express']);
    expect(parts.single.evidence.path, 'package.json');
  });

  test('pubspec.yaml 에 flutter 가 있고 OS 폴더가 있으면 app 역할 Flutter', () async {
    await writeFiles(dir, {'pubspec.yaml': 'name: a\ndependencies:\n  flutter:\n    sdk: flutter\n', 'macos/Runner/a': ''});
    final p = (await findParts(FolderReader(dir.path))).single;
    expect((p.role, p.stack.join(',')), (PartRole.app, 'Flutter'));
  });

  test('OS 폴더가 없는 Flutter 폴더(라이브러리)는 app 이 아니다', () async {
    await writeFiles(dir, {'core/pubspec.yaml': 'name: core\ndependencies:\n  flutter:\n    sdk: flutter\n'});
    final p = (await findParts(FolderReader(dir.path))).single;
    expect((p.role, p.stack.join(',')), (PartRole.other, 'Flutter'));
  });

  test('카테고리: Flutter 앱의 OS 폴더와 웹 프론트엔드로 정한다', () async {
    const flutter = 'name: a\ndependencies:\n  flutter:\n    sdk: flutter\n';
    await writeFiles(dir, {
      'app/pubspec.yaml': flutter, 'app/macos/a': '', 'app/windows/a': '', 'app/ios/a': '',
      'core/pubspec.yaml': flutter, 'core/lib/a.dart': '', // OS 폴더 없는 라이브러리는 세지 않는다
    });
    final r = FolderReader(dir.path);
    expect(await findPlatforms(r, await findParts(r)), ['데스크톱 앱', 'Windows', 'macOS', '모바일']);
    await writeFiles(dir, {'web/package.json': '{"dependencies":{"react":"18"}}'});
    expect(await findPlatforms(r, await findParts(r)), ['데스크톱 앱', 'Windows', 'macOS', '모바일', '웹']);
  });

  test('requirements.txt 의 fastapi 는 Python·FastAPI 백엔드', () async {
    await writeFiles(dir, {'api/requirements.txt': 'fastapi==0.110\nuvicorn\n'});
    final p = (await findParts(FolderReader(dir.path))).single;
    expect((p.path, p.role, p.stack.join(',')), ('api', PartRole.backend, 'Python,FastAPI'));
  });

  test('깨진 package.json 은 건너뛰고 나머지 부분은 찾는다', () async {
    await writeFiles(dir, {'web/package.json': '{ not json', 'api/pom.xml': '<artifactId>spring-boot-starter-web</artifactId>'});
    final parts = await findParts(FolderReader(dir.path));
    expect(parts.map((p) => p.path), ['api']);
  });

  test('node_modules·숨김 폴더는 부분으로 보지 않는다', () async {
    await writeFiles(dir, {'node_modules/x/package.json': '{}', '.cache/package.json': '{}', 'web/package.json': '{"dependencies":{"vue":"3"}}'});
    expect((await findParts(FolderReader(dir.path))).map((p) => p.path), ['web']);
  });

  test('한 줄 설명: description 우선, 없으면 README 첫 문단 120자', () async {
    await writeFiles(dir, {'package.json': '{"description":"작은 쇼핑몰"}', 'README.md': '# 제목\n\n다른 설명'});
    expect(await findSummary(FolderReader(dir.path)), '작은 쇼핑몰');
    await writeFiles(dir, {'package.json': '{}', 'README.md': '# 제목\n\n${'가' * 200}\n\n둘째 문단'});
    expect(await findSummary(FolderReader(dir.path)), '가' * 120);
  });

  test('한 줄 설명은 README 의 HTML 줄을 건너뛴다', () async {
    await writeFiles(dir, {'README.md': '<p align="center">\n  <img src="logo.svg">\n</p>\n\n작은 앱'});
    expect(await findSummary(FolderReader(dir.path)), '작은 앱');
  });

  test('FolderReader 는 .env 를 읽지 않고 .env.example 은 읽는다', () async {
    await writeFiles(dir, {'.env': 'SECRET=1', '.env.local': 'X=1', '.env.example': 'AWS_KEY='});
    final r = FolderReader(dir.path);
    expect(await r.text('.env'), isNull);
    expect(await r.text('.env.local'), isNull);
    expect(await r.text('.env.example'), 'AWS_KEY=');
  });

  test('FolderReader 는 폴더 밖 경로를 읽지 않는다', () async {
    expect(await FolderReader(dir.path).text('../etc/passwd'), isNull);
  });

  test('표지 파일이 없는 폴더는 한 단계 더 본다: Frontend/hur_app · Backend/node_server (#290)', () async {
    await writeFiles(dir, {
      'Frontend/hur_app/pubspec.yaml': 'dependencies:\n  flutter:\n    sdk: flutter\n',
      'Frontend/hur_app/windows/runner.txt': '',
      'Backend/node_server/package.json': '{"dependencies":{"express":"4"}}',
    });
    final parts = await findParts(FolderReader(dir.path));
    expect(parts.map((p) => p.path), ['Backend/node_server', 'Frontend/hur_app']);
    expect(parts.map((p) => p.role), [PartRole.backend, PartRole.app]);
  });

  test('부분인 폴더 안은 더 내려가지 않고, docs·examples 안은 부분으로 보지 않는다', () async {
    await writeFiles(dir, {
      'web/package.json': '{"dependencies":{"react":"18"}}',
      'web/server/package.json': '{"dependencies":{"express":"4"}}',
      'examples/demo/package.json': '{}',
      'apps/api/requirements.txt': 'flask\n',
    });
    expect((await findParts(FolderReader(dir.path))).map((p) => p.path), ['apps/api', 'web']);
  });
}
