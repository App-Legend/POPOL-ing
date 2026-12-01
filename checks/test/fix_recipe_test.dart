import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/fix/fix_recipe.dart';
import 'package:popoling_core/models.dart';

/// 도구 고치기 할 일(#88, FR-07): 결과·OS·도구 관리자 유무로 실행할 명령 또는 안내를 정한다.
void main() {
  EnvCheckResult cli(String name, EnvStatus status, {String? version, String? found}) =>
      EnvCheckResult(requirement: CliRequirement(name, version: version), status: status, foundVersion: found);
  bool all(String _) => true;
  bool none(String _) => false;

  const accept = ['--accept-source-agreements', '--accept-package-agreements'];

  test('맞거나 확인하지 못한 도구, Docker 꺼짐은 할 일이 없다', () {
    expect(fixFor(cli('node', EnvStatus.passed), os: FixOs.windows, has: all), isNull);
    expect(fixFor(cli('node', EnvStatus.checkFailed), os: FixOs.windows, has: all), isNull);
    expect(
        fixFor(EnvCheckResult(requirement: const DockerRequirement(), status: EnvStatus.daemonNotRunning),
            os: FixOs.windows, has: all),
        isNull);
  });

  test('표에 없는 도구는 할 일이 없다(직접 설치)', () {
    expect(fixFor(cli('flutter', EnvStatus.notInstalled), os: FixOs.windows, has: all), isNull);
  });

  test('Windows node 버전 바꾸기: nvm install → nvm use, 관리자 안내', () {
    final f = fixFor(cli('node', EnvStatus.versionMismatch, version: '>=20', found: '18.2.0'), os: FixOs.windows, has: all)
        as RunFix;
    expect(f.install, isFalse);
    expect(f.version, '20');
    expect(f.commands, [
      ['nvm', 'install', '20'],
      ['nvm', 'use', '20'],
    ]);
    expect(f.adminNote, isNotNull);
  });

  test('macOS node 설치: brew install node@20 → brew link', () {
    final f = fixFor(cli('node', EnvStatus.notInstalled, version: '20.11.1'), os: FixOs.macos, has: all) as RunFix;
    expect(f.install, isTrue);
    expect(f.commands, [
      ['brew', 'install', 'node@20'],
      ['brew', 'link', '--overwrite', '--force', 'node@20'],
    ]);
  });

  test('Windows java 설치는 winget, 입력을 묻지 않게 동의 옵션을 붙인다', () {
    final f = fixFor(cli('java', EnvStatus.notInstalled, version: '>=17'), os: FixOs.windows, has: all) as RunFix;
    expect(f.commands, [
      ['winget', 'install', '-e', '--id', 'EclipseAdoptium.Temurin.17.JDK', ...accept],
    ]);
  });

  test('Docker 설치', () {
    const docker = EnvCheckResult(requirement: DockerRequirement(), status: EnvStatus.notInstalled);
    expect((fixFor(docker, os: FixOs.windows, has: all) as RunFix).commands, [
      ['winget', 'install', '-e', '--id', 'Docker.DockerDesktop', ...accept],
    ]);
    expect((fixFor(docker, os: FixOs.macos, has: all) as RunFix).commands, [
      ['brew', 'install', '--cask', 'docker'],
    ]);
  });

  test('java 버전이 다르면 앱이 바꾸지 않고 설치 명령 안내(복사)', () {
    final f = fixFor(cli('java', EnvStatus.versionMismatch, version: '>=17', found: '11.0.2'), os: FixOs.macos, has: all)
        as GuideFix;
    expect(f.title, 'java 17을(를) 설치해 주세요');
    expect(f.command, ['brew', 'install', 'openjdk@17']);
    expect(f.body, contains('PATH'));
  });

  test('버전을 정하지 못하면 명령 없는 안내', () {
    final f = fixFor(cli('node', EnvStatus.versionMismatch, version: '<20', found: '22.1.0'), os: FixOs.windows, has: all)
        as GuideFix;
    expect(f.command, isNull);
    expect(f.body, contains('직접'));
  });

  test('도구 관리자가 없으면 설치하지 않고 안내: Windows node 는 nvm-windows(winget 있으면 설치 명령)', () {
    bool onlyWinget(String c) => c == 'winget';
    final f = fixFor(cli('node', EnvStatus.notInstalled), os: FixOs.windows, has: onlyWinget) as GuideFix;
    expect(f.title, 'nvm-windows가 필요해요');
    expect(f.command, ['winget', 'install', '-e', '--id', 'CoreyButler.NVMforWindows', ...accept]);
    expect(f.url, 'https://github.com/coreybutler/nvm-windows');

    final noWinget = fixFor(cli('node', EnvStatus.notInstalled), os: FixOs.windows, has: none) as GuideFix;
    expect(noWinget.command, isNull);
  });

  test('macOS 에 brew 가 없으면 Homebrew 안내', () {
    final f = fixFor(cli('git', EnvStatus.notInstalled), os: FixOs.macos, has: none) as GuideFix;
    expect(f.title, 'Homebrew가 필요해요');
    expect(f.url, 'https://brew.sh');
    expect(f.command, isNotNull);
  });

  test('명령을 한 줄로 보여 주기', () {
    expect(commandLine(['winget', 'install', '-e', '--id', 'Git.Git']), 'winget install -e --id Git.Git');
  });
}
