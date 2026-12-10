import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/env/system_env_checker.dart';
import 'package:popoling_checks/src/env/tool_finder.dart';
import 'package:popoling_core/models.dart';

const _android = SdkRequirement(SdkRequirement.android);
const _xcode = SdkRequirement(SdkRequirement.xcode);

List<String> _direct(String cli, List<String> args) => [cli, ...args];

void main() {
  group('Android SDK 점검(#306)', () {
    final sep = Platform.pathSeparator;

    SystemEnvChecker checker(Map<String, String> env, Set<String> dirs, {Map<String, String> files = const {}}) => SystemEnvChecker(
          environment: env,
          dirExists: dirs.contains,
          readText: (p) => files[p],
        );

    test('ANDROID_HOME 폴더가 있으면 통과하고 platform-tools 버전을 읽는다', () async {
      final props = '/sdk${sep}platform-tools${sep}source.properties';
      final [r] = await checker({'ANDROID_HOME': '/sdk'}, {'/sdk', '/sdk${sep}platform-tools'}, files: {props: 'Pkg.Desc=Android SDK Platform-Tools\nPkg.Revision=35.0.1\n'}).check([_android]);
      expect(r.status, EnvStatus.passed);
      expect(r.foundVersion, '35.0.1');
      expect(r.installPath, '/sdk');
    });

    test('ANDROID_SDK_ROOT 도 쓰고, 버전 파일이 없으면 버전 없이 통과한다', () async {
      final [r] = await checker({'ANDROID_SDK_ROOT': '/old'}, {'/old', '/old${sep}platform-tools'}).check([_android]);
      expect(r.status, EnvStatus.passed);
      expect(r.foundVersion, isNull);
    });

    test('환경 변수가 없어도 Android Studio 기본 위치에 있으면 통과한다', () async {
      final dir = 'C:\\Users\\a\\AppData\\Local${sep}Android${sep}Sdk';
      final [r] = await checker({'LOCALAPPDATA': 'C:\\Users\\a\\AppData\\Local'}, {dir, '$dir${sep}platform-tools'}).check([_android]);
      expect(r.status, EnvStatus.passed);
      expect(r.installPath, dir);
    });

    test('환경 변수가 없고 기본 위치에도 없으면 설치 안 됨', () async {
      final [r] = await checker({'HOME': '/home/a'}, {}).check([_android]);
      expect(r.status, EnvStatus.notInstalled);
      expect(r.message, contains('ANDROID_HOME'));
    });

    test('ANDROID_HOME 이 없는 폴더를 가리키면 그렇게 알려 준다', () async {
      final [r] = await checker({'ANDROID_HOME': '/gone'}, {}).check([_android]);
      expect(r.status, EnvStatus.notInstalled);
      expect(r.message, contains('가리키는 폴더가 없어요'));
    });

    test('SDK 폴더만 남고 platform-tools 가 없으면 설치 안 됨', () async {
      final [r] = await checker({'ANDROID_HOME': '/empty'}, {'/empty'}).check([_android]);
      expect(r.status, EnvStatus.notInstalled);
      expect(r.message, contains('platform-tools'));
    });

    test('환경 변수 폴더가 비었어도 기본 위치에 SDK 가 있으면 통과한다', () async {
      final dir = '/home/a${sep}Android${sep}Sdk';
      final [r] = await checker({'ANDROID_HOME': '/empty', 'HOME': '/home/a'}, {'/empty', dir, '$dir${sep}platform-tools'}).check([_android]);
      expect(r.status, EnvStatus.passed);
      expect(r.installPath, dir);
    });

    test('빈 환경 변수는 없는 것으로 본다', () async {
      final [r] = await checker({'ANDROID_HOME': '  '}, {}).check([_android]);
      expect(r.status, EnvStatus.notInstalled);
    });
  });

  group('Xcode 점검(#306)', () {
    test('맥이 아니면 확인하지 않고 통과한다(명령도 안 부른다)', () async {
      var called = false;
      final c = SystemEnvChecker(isMacOS: false, resolve: _direct, run: (_, _) async {
        called = true;
        return ProcessResult(0, 0, '', '');
      });
      final [r] = await c.check([_xcode]);
      expect(r.status, EnvStatus.passed);
      expect(called, isFalse);
    });

    test('맥에서 xcodebuild 가 버전을 말하면 통과', () async {
      final c = SystemEnvChecker(isMacOS: true, resolve: _direct, run: (_, _) async => ProcessResult(0, 0, 'Xcode 15.2\nBuild version 15C500b\n', ''));
      final [r] = await c.check([_xcode]);
      expect(r.status, EnvStatus.passed);
      expect(r.foundVersion, '15.2');
    });

    test('명령줄 도구만 있어 xcodebuild 가 실패하면 설치 안 됨', () async {
      final c = SystemEnvChecker(
          isMacOS: true, resolve: _direct, run: (_, _) async => ProcessResult(0, 1, '', 'xcode-select: error: tool xcodebuild requires Xcode'));
      final [r] = await c.check([_xcode]);
      expect(r.status, EnvStatus.notInstalled);
    });

    test('xcodebuild 가 없으면 설치 안 됨', () async {
      final c = SystemEnvChecker(isMacOS: true, resolve: (_, _) => null, run: (_, _) async => ProcessResult(0, 0, '', ''));
      final [r] = await c.check([_xcode]);
      expect(r.status, EnvStatus.notInstalled);
    });
  });

  group('개발 키트 제안(#306)', () {
    late Directory temp;
    setUp(() async => temp = await Directory.systemTemp.createTemp('sdk_finder_test'));
    tearDown(() => temp.delete(recursive: true));

    Future<void> write(String path) async {
      final f = File('${temp.path}/$path');
      await f.parent.create(recursive: true);
      await f.writeAsString('');
    }

    Future<List<String>> found({required bool mac}) async => [for (final t in await ToolFinder(isMacOS: mac).find(temp.path)) t.cli];

    test('android/ 에 gradle 파일이 있으면 Android SDK 를 제안한다', () async {
      await write('android/build.gradle');
      expect(await found(mac: false), contains('android'));
    });

    test('android/ 가 없으면 제안하지 않는다', () async {
      await write('lib/main.dart');
      expect(await found(mac: true), isNot(contains('android')));
    });

    test('ios/ 의 Xcode 프로젝트는 맥에서만 제안한다', () async {
      await write('ios/Runner.xcodeproj/project.pbxproj');
      expect(await found(mac: true), contains('xcode'));
      expect(await found(mac: false), isNot(contains('xcode')));
    });

    test('하위 폴더(app/)의 android/ 도 찾고 근거에 폴더를 적는다', () async {
      await write('app/android/settings.gradle.kts');
      final tools = await const ToolFinder().find(temp.path);
      expect(tools.single.evidence, startsWith('app/'));
      expect(tools.single.label, 'Android SDK');
    });
  });
}
