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

  group('#307 에서 더한 도구', () {
    List<List<String>> run(String tool, FixOs os, [String? version]) =>
        (fixFor(cli(tool, EnvStatus.notInstalled, version: version), os: os, has: all) as RunFix).commands;
    List<String> winget(String id, [String? v]) => ['winget', 'install', '-e', '--id', id, if (v != null) ...['--version', v], ...accept];

    test('버전 조건이 없으면 최신(ruby·php·dotnet 은 기본 버전)', () {
      expect(run('dart', FixOs.windows), [winget('Google.DartSDK')]);
      expect(run('pnpm', FixOs.windows), [winget('pnpm.pnpm')]);
      expect(run('yarn', FixOs.windows), [winget('Yarn.Yarn')]);
      expect(run('cargo', FixOs.windows), [winget('Rustlang.Rustup')]);
      expect(run('ruby', FixOs.windows), [winget('RubyInstallerTeam.Ruby.3.4')]);
      expect(run('php', FixOs.windows), [winget('PHP.PHP.8.4')]);
      expect(run('dotnet', FixOs.windows), [winget('Microsoft.DotNet.SDK.10')]);
      expect(run('dart', FixOs.macos), [['brew', 'install', 'dart-sdk']]);
      expect(run('rustc', FixOs.macos), [['brew', 'install', 'rust']]);
    });

    test('범위에 최신이 맞으면 최신', () {
      expect(run('dart', FixOs.windows, '>=3.5.0 <4.0.0'), [winget('Google.DartSDK')]);
      expect(run('php', FixOs.windows, '>=8.1 <9'), [winget('PHP.PHP.8.4')]);
    });

    test('dotnet 은 범위여도 프로젝트의 주 버전(.NET 앱은 더 높은 주 버전에서 실행되지 않는다)', () {
      expect(run('dotnet', FixOs.windows, '>=8'), [winget('Microsoft.DotNet.SDK.8')]);
      expect(run('dotnet', FixOs.windows, '>=8.0'), [winget('Microsoft.DotNet.SDK.8')]);
    });

    test('Windows: 고정한 버전을 설치한다', () {
      expect(run('dart', FixOs.windows, '=3.6.1'), [winget('Google.DartSDK', '3.6.1')]);
      expect(run('pnpm', FixOs.windows, '=9'), [['npm', 'install', '-g', 'pnpm@9']]);
      expect(run('yarn', FixOs.windows, '=1.22.19'), [['npm', 'install', '-g', 'yarn@1.22.19']]);
      expect(run('ruby', FixOs.windows, '=3.2'), [winget('RubyInstallerTeam.Ruby.3.2')]);
      expect(run('ruby', FixOs.windows, '=3.2.2'), [winget('RubyInstallerTeam.Ruby.3.2', '3.2.2-1')]);
      expect(run('php', FixOs.windows, '=8.2'), [winget('PHP.PHP.8.2')]);
      expect(run('dotnet', FixOs.windows, '=8'), [winget('Microsoft.DotNet.SDK.8')]);
      expect(run('rustc', FixOs.windows, '=1.80'), [['rustup', 'toolchain', 'install', '1.80'], ['rustup', 'default', '1.80']]);
    });

    test('macOS: 이름@버전은 연결까지 하고, dart 는 Dart 팀 저장소를 더한다', () {
      expect(run('ruby', FixOs.macos, '=3.2'), [['brew', 'install', 'ruby@3.2'], ['brew', 'link', '--overwrite', '--force', 'ruby@3.2']]);
      expect(run('dotnet', FixOs.macos, '=8'), [['brew', 'install', 'dotnet@8'], ['brew', 'link', '--overwrite', '--force', 'dotnet@8']]);
      expect(run('dart', FixOs.macos, '=3.5.4'), [
        ['brew', 'tap', 'dart-lang/dart'],
        ['brew', 'install', 'dart-lang/dart/dart@3.5.4'],
        ['brew', 'link', '--overwrite', '--force', 'dart@3.5.4'],
      ]);
      expect(run('pnpm', FixOs.macos, '=9'), [['npm', 'install', '-g', 'pnpm@9']]);
    });

    test('설치할 수 없는 버전은 명령 없는 안내', () {
      for (final (tool, os, version) in [
        ('yarn', FixOs.windows, '=4.1.0'),
        ('dart', FixOs.windows, '=3.0.0'),
        ('dart', FixOs.macos, '=2.19.0'),
        ('ruby', FixOs.macos, '=3.2.2'),
        ('php', FixOs.windows, '<8'),
      ]) {
        final f = fixFor(cli(tool, EnvStatus.notInstalled, version: version), os: os, has: all) as GuideFix;
        expect(f.lines, isEmpty, reason: '$tool $version');
        expect(f.body, contains('직접'), reason: '$tool $version');
      }
    });

    test('버전을 정했는데 npm·rustup 이 없으면 안내', () {
      bool onlyWinget(String c) => c == 'winget';
      expect((fixFor(cli('pnpm', EnvStatus.notInstalled, version: '=9'), os: FixOs.windows, has: onlyWinget) as GuideFix).title,
          'Node.js(npm)가 필요해요');
      final rust = fixFor(cli('rustc', EnvStatus.notInstalled, version: '=1.80'), os: FixOs.windows, has: onlyWinget) as GuideFix;
      expect(rust.title, 'rustup이 필요해요');
      expect(rust.command, winget('Rustlang.Rustup'));
    });

    test('이미 다른 버전이 있으면 여러 줄 명령도 모두 안내한다', () {
      final f = fixFor(cli('ruby', EnvStatus.versionMismatch, version: '=3.2', found: '3.4.1'), os: FixOs.macos, has: all) as GuideFix;
      expect(f.lines, hasLength(2));
      final rust = fixFor(cli('rustc', EnvStatus.versionMismatch, version: '>=1.80', found: '1.70.0'), os: FixOs.windows, has: all)
          as GuideFix;
      expect(rust.command, ['rustup', 'update', 'stable']);
    });

    test('안내만 하는 도구', () {
      for (final tool in ['flutter', 'gradle', 'mvn', 'composer', 'android', 'xcode']) {
        expect(fixFor(cli(tool, EnvStatus.notInstalled), os: FixOs.macos, has: all), isNull, reason: tool);
        expect(installGuideFor(tool)?.url, startsWith('https://'), reason: tool);
      }
      expect(installGuideFor('terraform'), isNull);
    });
  });

  test('명령을 한 줄로 보여 주기', () {
    expect(commandLine(['winget', 'install', '-e', '--id', 'Git.Git']), 'winget install -e --id Git.Git');
  });
}
