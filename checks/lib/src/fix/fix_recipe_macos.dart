/// macOS: 도구 설치·버전 바꾸기 명령표(#88, FR-07). OS별 명령은 이 파일에만 둔다.
///
/// 모두 Homebrew 로 설치한다. node 버전도 nvm 대신 brew 의 `node@<주 버전>` 을 쓴다. macOS 의 nvm 은 프로그램이 아니라
/// 셸 함수라 셸 해석 없이는 부를 수 없어서다. `node@N` 은 기본으로 PATH 에 연결되지 않아(keg-only) `brew link` 가 필요하다.
/// 버전을 정한 pnpm·yarn 은 npm 으로, rust 는 rustup 으로, dart 는 Dart 팀의 brew 저장소(`dart-lang/dart`)로 설치한다.
/// 이름은 2026-12 기준. 바뀌면 여기만 고친다. 실제 확인은 A(맥).
library;

import 'fix_recipe.dart';

/// [tool] 의 [version] 을 설치하려면 있어야 하는 도구 관리자 명령.
String macosManager(String tool, String version) => switch (tool) {
      'pnpm' || 'yarn' when version.isNotEmpty => 'npm',
      'rustc' || 'cargo' when version.isNotEmpty => 'rustup',
      _ => 'brew',
    };

/// `이름@버전` 은 keg-only 라 PATH 에 잡히게 연결까지 한다.
List<List<String>> _versioned(String formula, {String? tap}) => [
      if (tap != null) ['brew', 'tap', tap],
      ['brew', 'install', tap == null ? formula : '$tap/$formula'],
      ['brew', 'link', '--overwrite', '--force', formula],
    ];

/// [tool] 의 [version] 을 설치하는 명령. 표에 없는 도구나 설치할 수 없는 버전이면 null(`''` 는 늘 명령이 있다).
/// brew 의 ruby·php·dotnet 은 패치 버전까지는 고를 수 없다.
List<List<String>>? macosCommands(String tool, String version) {
  final major = version.split('.').first;
  return switch (tool) {
    'node' => [
        ['brew', 'install', 'node@$major'],
        ['brew', 'link', '--overwrite', '--force', 'node@$major'],
      ],
    'java' => [
        ['brew', 'install', 'openjdk@$major'],
      ],
    'python' => [
        ['brew', 'install', 'python@$version'],
      ],
    'go' => [
        ['brew', 'install', 'go'],
      ],
    'git' => [
        ['brew', 'install', 'git'],
      ],
    'docker' => [
        ['brew', 'install', '--cask', 'docker'],
      ],
    'dart' when version.isEmpty => [
        ['brew', 'install', 'dart-sdk'],
      ],
    'dart' => int.parse(major) >= 3 ? _versioned('dart@$version', tap: 'dart-lang/dart') : null,
    'pnpm' => [
        version.isEmpty ? ['brew', 'install', 'pnpm'] : ['npm', 'install', '-g', 'pnpm@$version'],
      ],
    'yarn' when version.isEmpty => [
        ['brew', 'install', 'yarn'],
      ],
    'yarn' => major == '1' ? [['npm', 'install', '-g', 'yarn@$version']] : null,
    'rustc' || 'cargo' when version.isEmpty => [
        ['brew', 'install', 'rust'],
      ],
    'rustc' || 'cargo' => rustupCommands(version),
    'ruby' || 'php' => version.split('.').length < 3 ? _versioned('$tool@$version') : null,
    'dotnet' => version.split('.').length < 3 ? _versioned('dotnet@$major') : null,
    _ => null,
  };
}

/// 관리자 권한 안내 한 줄. brew 는 보통 묻지 않고, Docker Desktop 설치만 비밀번호를 물을 수 있다.
String? macosAdminNote(String tool) => tool == 'docker' ? '비밀번호를 묻는 시스템 창이 뜰 수 있어요.' : null;

/// brew 가 없을 때 안내.
GuideFix macosManagerGuide(String manager, String tool) => switch (manager) {
      'npm' => npmGuide(tool),
      'rustup' => rustupGuide(tool, const ['brew', 'install', 'rustup']),
      _ => _brewGuide(tool),
    };

GuideFix _brewGuide(String tool) => GuideFix(
      title: 'Homebrew가 필요해요',
      body: '$tool 을(를) 설치하려면 Homebrew(brew)가 있어야 해요. 포폴링이 대신 설치하지는 않아요. '
          '아래 공식 설치 명령을 터미널에 붙여 넣어 설치한 뒤 [다시 점검]을 눌러 주세요.',
      command: const ['/bin/bash', '-c', r'"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'],
      url: 'https://brew.sh',
    );
