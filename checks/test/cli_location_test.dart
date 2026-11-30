import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/env/cli_location.dart';
import 'package:popoling_checks/src/env/system_env_checker.dart';
import 'package:popoling_core/models.dart';

void main() {
  group('locateCli', () {
    test('Windows: PATH 순서·PATHEXT 순서로 처음 찾은 파일', () {
      final files = {r'C:\nvm\node.exe', r'C:\Program Files\nodejs\node.exe', r'C:\npm\npm.cmd'};
      String? find(String cli) => locateCli(cli,
          path: r'C:\nvm;C:\Program Files\nodejs\;C:\npm', windows: true, pathExt: '.COM;.EXE;.BAT;.CMD', exists: files.contains);

      expect(find('node'), r'C:\nvm\node.exe');
      expect(find('npm'), r'C:\npm\npm.cmd');
      expect(find('java'), isNull);
    });

    test('macOS: : 로 나눈 PATH 에서 이름 그대로', () {
      final files = {'/opt/homebrew/bin/node', '/usr/bin/git'};
      String? find(String cli) => locateCli(cli, path: '/opt/homebrew/bin:/usr/bin/', windows: false, exists: files.contains);

      expect(find('node'), '/opt/homebrew/bin/node');
      expect(find('git'), '/usr/bin/git');
      expect(find('java'), isNull);
    });
  });

  group('SystemEnvChecker 설치 위치', () {
    List<String> direct(String cli, List<String> args) => [cli, ...args];

    test('찾은 명령은 위치를 담고, 미설치면 없다', () async {
      final checker = SystemEnvChecker(
        resolve: (cli, args) => cli == 'java' ? null : direct(cli, args),
        locate: (cli) => '/usr/local/bin/$cli',
        run: (exe, args) async => ProcessResult(0, 0, 'v22.3.0\n', ''),
      );
      final r = await checker.check(const [CliRequirement('node', version: '>=20'), CliRequirement('java')]);

      expect(r[0].status, EnvStatus.passed);
      expect(r[0].installPath, '/usr/local/bin/node');
      expect(r[1].status, EnvStatus.notInstalled);
      expect(r[1].installPath, isNull);
    });

    test('버전이 맞지 않아도 위치는 보여 준다, Docker 는 docker 명령의 위치', () async {
      final checker = SystemEnvChecker(
        resolve: direct,
        locate: (cli) => 'C:\\bin\\$cli.exe',
        run: (exe, args) async => ProcessResult(0, 0, exe == 'docker' ? '27.1.1' : 'v18.0.0', ''),
      );
      final r = await checker.check(const [CliRequirement('node', version: '>=20'), DockerRequirement()]);

      expect(r[0].status, EnvStatus.versionMismatch);
      expect(r[0].installPath, r'C:\bin\node.exe');
      expect(r[1].installPath, r'C:\bin\docker.exe');
    });

    test('위치를 찾다 문제가 생겨도 점검 결과는 그대로', () async {
      final checker = SystemEnvChecker(
        resolve: direct,
        locate: (_) => throw const FileSystemException('권한 없음'),
        run: (exe, args) async => ProcessResult(0, 0, '2.45.0', ''),
      );
      final r = await checker.check(const [CliRequirement('git')]);
      expect(r.single.status, EnvStatus.passed);
      expect(r.single.installPath, isNull);
    });
  });
}
