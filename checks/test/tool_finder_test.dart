import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/env/tool_finder.dart';
import 'package:popoling_core/models.dart';

void main() {
  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('tool_finder_test'));
  tearDown(() => temp.delete(recursive: true));

  Future<void> write(String path, String text) async {
    final f = File('${temp.path}/$path');
    await f.parent.create(recursive: true);
    await f.writeAsString(text);
  }

  Future<Map<String, FoundTool>> find() async => {for (final t in await const ToolFinder().find(temp.path)) t.cli: t};

  String? versionOf(Map<String, FoundTool> m, String cli) => (m[cli]?.requirement as CliRequirement?)?.version;

  group('범위 바꾸기(normalizeRange)', () {
    const cases = {
      '>=18': '>=18',
      '>= 18.2': '>=18.2',
      '^18.2.0': '>=18.2.0 <19',
      '^0.3.1': '>=0.3.1 <0.4',
      '^20': '>=20 <21',
      '~1.4.2': '>=1.4.2 <1.5',
      '~1': '>=1 <2',
      '18.x': '=18',
      '18.2.x': '=18.2',
      '20': '=20',
      '>=3.9,<4': '>=3.9 <4',
      '>=3.4.0 <4.0.0': '>=3.4.0 <4.0.0',
      '"v22.1.0"': '=22.1.0',
    };
    for (final MapEntry(key: raw, value: want) in cases.entries) {
      test('$raw → $want', () => expect(normalizeRange(raw), want));
    }

    test('읽을 수 없는 조건은 null(설치만 확인)', () {
      for (final raw in ['>=18 || ^20', '14 - 16', '*', 'any', '~=3.10', 'lts/*', '', null, 3]) {
        expect(normalizeRange(raw), isNull, reason: '$raw');
      }
    });
  });

  group('도구 찾기', () {
    test('package.json engines.node 와 packageManager', () async {
      await write('package.json', '{"engines":{"node":">=18 <21"},"packageManager":"pnpm@9.1.0"}');
      final m = await find();
      expect(versionOf(m, 'node'), '>=18 <21');
      expect(m['node']!.evidence, 'package.json 의 engines.node');
      expect(versionOf(m, 'pnpm'), '=9');
      expect(m['pnpm']!.evidence, 'package.json 의 packageManager');
    });

    test('engines 가 없으면 .nvmrc 의 큰 번호, 둘 다 없으면 설치만', () async {
      await write('package.json', '{}');
      expect(versionOf(await find(), 'node'), isNull);
      await write('.nvmrc', 'v20.11.0\n');
      final m = await find();
      expect(versionOf(m, 'node'), '=20');
      expect(m['node']!.evidence, '.nvmrc 에 적힌 버전');
    });

    test('lts/* 같은 .nvmrc 는 버전 없이', () async {
      await write('package.json', '{}');
      await write('.nvmrc', 'lts/*');
      expect(versionOf(await find(), 'node'), isNull);
    });

    test('lock 파일로 패키지 관리자를 찾는다', () async {
      await write('package.json', '{}');
      await write('yarn.lock', '');
      final m = await find();
      expect(m.containsKey('yarn'), isTrue);
      expect(m.containsKey('pnpm'), isFalse);
    });

    test('깨진 package.json 이어도 node 는 제안한다', () async {
      await write('package.json', '{ 깨짐');
      expect((await find()).containsKey('node'), isTrue);
    });

    test('pubspec: Flutter 는 flutter 로, 순수 Dart 는 dart 로', () async {
      await write('pubspec.yaml', 'name: a\nenvironment:\n  sdk: ^3.4.0\n  flutter: ">=3.22.0"\ndependencies:\n  flutter:\n    sdk: flutter\n');
      var m = await find();
      expect(versionOf(m, 'flutter'), '>=3.22.0');
      expect(m.containsKey('dart'), isFalse);

      await write('pubspec.yaml', 'name: a\nenvironment:\n  sdk: ^3.4.0\n');
      m = await find();
      expect(versionOf(m, 'dart'), '>=3.4.0 <4');
      expect(m.containsKey('flutter'), isFalse);
    });

    test('pubspec 의 CRLF 줄바꿈도 읽는다', () async {
      await write('pubspec.yaml', 'name: a\r\nenvironment:\r\n  sdk: ">=3.0.0 <4.0.0"\r\n');
      expect(versionOf(await find(), 'dart'), '>=3.0.0 <4.0.0');
    });

    test('Maven: Java 버전과 mvn(래퍼가 없을 때만)', () async {
      await write('pom.xml', '<project><properties><java.version>17</java.version></properties></project>');
      var m = await find();
      expect(versionOf(m, 'java'), '>=17');
      expect(m['java']!.evidence, 'pom.xml 의 Java 버전');
      expect(m.containsKey('mvn'), isTrue);

      await write('mvnw', '');
      m = await find();
      expect(m.containsKey('mvn'), isFalse);
    });

    test('Gradle: JavaVersion.VERSION_1_8 은 8, toolchain 은 숫자 그대로, 래퍼가 있으면 gradle 안 냄', () async {
      await write('build.gradle', 'sourceCompatibility = JavaVersion.VERSION_1_8');
      expect(versionOf(await find(), 'java'), '>=8');

      await write('build.gradle.kts', 'x');
      await File('${temp.path}/build.gradle').delete();
      await write('build.gradle.kts', 'kotlin { jvmToolchain(21) }');
      await write('gradlew', '');
      final m = await find();
      expect(versionOf(m, 'java'), '>=21');
      expect(m.containsKey('gradle'), isFalse);
    });

    test('Python: requires-python, 없으면 .python-version 의 두 자리', () async {
      await write('pyproject.toml', '[project]\nrequires-python = ">=3.10"\n');
      var m = await find();
      expect(versionOf(m, 'python'), '>=3.10');
      expect(m['python']!.evidence, 'pyproject.toml 의 requires-python');

      await File('${temp.path}/pyproject.toml').delete();
      await write('requirements.txt', 'flask');
      await write('.python-version', '3.11.4\n');
      m = await find();
      expect(versionOf(m, 'python'), '=3.11');
    });

    test('Python 만 있어도 poetry·uv 는 그 파일이 있을 때만', () async {
      await write('requirements.txt', 'x');
      expect((await find()).keys, ['python']);
      await write('poetry.lock', '');
      expect((await find()).containsKey('poetry'), isTrue);
    });

    test('Go·Rust·PHP·Ruby·.NET', () async {
      await write('go.mod', 'module a\n\ngo 1.22.3\n');
      await write('Cargo.toml', '[package]\nname="a"\nrust-version = "1.75"\n');
      await write('composer.json', '{"require":{"php":"^8.1"}}');
      await write('Gemfile', "source 'x'\nruby '3.2.2'\n");
      await write('App.csproj', '<Project><PropertyGroup><TargetFramework>net8.0</TargetFramework></PropertyGroup></Project>');
      final m = await find();
      expect(versionOf(m, 'go'), '>=1.22.3');
      expect(versionOf(m, 'rustc'), '>=1.75');
      expect(m.containsKey('cargo'), isTrue);
      expect(versionOf(m, 'php'), '>=8.1 <9');
      expect(m.containsKey('composer'), isTrue);
      expect(versionOf(m, 'ruby'), '=3.2');
      expect(versionOf(m, 'dotnet'), '>=8');
    });

    test('.tool-versions 의 알려진 도구만', () async {
      await write('.tool-versions', 'nodejs 20.11.0\njava temurin-17.0.1 # 주석\nunknown 1.0\npython 3.12.1\n');
      final m = await find();
      expect(versionOf(m, 'node'), '=20');
      expect(versionOf(m, 'java'), '>=17');
      expect(versionOf(m, 'python'), '=3.12');
      expect(m.containsKey('unknown'), isFalse);
    });

    test('바로 아래 폴더도 보고, 근거에 폴더 이름을 붙인다', () async {
      await write('web/package.json', '{"engines":{"node":"^20"}}');
      await write('api/go.mod', 'module a\n\ngo 1.21\n');
      final m = await find();
      expect(m['node']!.evidence, 'web/package.json 의 engines.node');
      expect(m['go']!.evidence, 'api/go.mod 의 go 줄');
    });

    test('Flutter 의 android·ios 폴더와 node_modules 는 보지 않는다(Android SDK 제안만 나온다)', () async {
      await write('android/build.gradle', 'sourceCompatibility = JavaVersion.VERSION_17');
      await write('node_modules/x/package.json', '{}');
      expect((await find()).keys, ['android']);
    });

    test('Compose 가 빌드하는 폴더(Dockerfile)의 도구는 제안하지 않는다', () async {
      await write('docker-compose.yml', 'services: {}');
      await write('api/Dockerfile', 'FROM node');
      await write('api/package.json', '{}');
      await write('web/package.json', '{}');
      final m = await find();
      expect(m['node']!.evidence, startsWith('web/'));
    });

    test('같은 도구는 한 줄로, 버전이 적힌 쪽을 쓴다', () async {
      await write('a/package.json', '{}');
      await write('b/package.json', '{"engines":{"node":">=20"}}');
      final all = await const ToolFinder().find(temp.path);
      expect(all.where((t) => t.cli == 'node'), hasLength(1));
      expect((all.firstWhere((t) => t.cli == 'node').requirement as CliRequirement).version, '>=20');
    });

    test('없는 폴더·빈 폴더는 빈 목록', () async {
      expect(await const ToolFinder().find('${temp.path}/없음'), isEmpty);
      expect(await find(), isEmpty);
    });

    test('아무것도 실행하거나 쓰지 않는다: 폴더 내용이 그대로다', () async {
      await write('package.json', '{}');
      final before = temp.listSync(recursive: true).length;
      await find();
      expect(temp.listSync(recursive: true).length, before);
    });
  });
}
