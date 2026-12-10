/// Windows: 도구 설치·버전 바꾸기 명령표(#88, FR-07). OS별 명령은 이 파일에만 둔다.
///
/// node 는 nvm-windows 로(winget 으로 깐 node 와 섞이면 PATH 가 꼬인다), 나머지는 winget 으로 설치한다.
/// 버전을 정한 pnpm·yarn 은 npm 으로, rust 는 rustup 으로 설치한다(winget 의 버전 번호로는 고를 수 없다).
/// winget 은 입력을 받을 수 없으니 약관 동의를 옵션으로 넘긴다. 관리자 권한은 nvm(`nvm use`)과
/// 설치 프로그램이 스스로 Windows 의 [예]/[아니요] 창을 띄워 받는다. 앱은 따로 권한을 요청하지 않는다.
/// 패키지 ID 는 2026-12 기준. 바뀌면 여기만 고친다.
library;

import '../env/version.dart';
import 'fix_recipe.dart';

const _accept = ['--accept-source-agreements', '--accept-package-agreements'];

List<String> _winget(String id, [String? version]) =>
    ['winget', 'install', '-e', '--id', id, if (version != null) ...['--version', version], ..._accept];

/// 주 버전마다 패키지가 따로인 도구. [idParts] 자리까지가 패키지 이름이고, 더 자세한 버전은 `--version` 으로 넘긴다.
List<String> _wingetNumbered(String prefix, String version, int idParts, {String suffix = ''}) {
  final parts = version.split('.');
  return _winget('$prefix.${parts.take(idParts).join('.')}', parts.length >= 3 ? '$version$suffix' : null);
}

/// [tool] 의 [version] 을 설치하려면 있어야 하는 도구 관리자 명령.
String windowsManager(String tool, String version) => switch (tool) {
      'node' => 'nvm',
      'pnpm' || 'yarn' when version.isNotEmpty => 'npm',
      'rustc' || 'cargo' when version.isNotEmpty => 'rustup',
      _ => 'winget',
    };

/// [tool] 의 [version] 을 설치하는 명령. 표에 없는 도구나 설치할 수 없는 버전이면 null(`''` 는 늘 명령이 있다).
List<List<String>>? windowsCommands(String tool, String version) => switch (tool) {
      'node' => [
          ['nvm', 'install', version],
          ['nvm', 'use', version],
        ],
      'java' => [_winget('EclipseAdoptium.Temurin.$version.JDK')],
      'python' => [_winget('Python.Python.$version')],
      'go' => [_winget('GoLang.Go')],
      'git' => [_winget('Git.Git')],
      'docker' => [_winget('Docker.DockerDesktop')],
      'dart' when version.isEmpty => [_winget('Google.DartSDK')],
      'dart' => versionAllows('>=3.5.4', version) == true ? [_winget('Google.DartSDK', version)] : null,
      'pnpm' => [version.isEmpty ? _winget('pnpm.pnpm') : ['npm', 'install', '-g', 'pnpm@$version']],
      'yarn' when version.isEmpty => [_winget('Yarn.Yarn')],
      'yarn' => version.split('.').first == '1' ? [['npm', 'install', '-g', 'yarn@$version']] : null,
      'rustc' || 'cargo' when version.isEmpty => [_winget('Rustlang.Rustup')],
      'rustc' || 'cargo' => rustupCommands(version),
      'ruby' => [_wingetNumbered('RubyInstallerTeam.Ruby', version, 2, suffix: '-1')],
      'php' => [_wingetNumbered('PHP.PHP', version, 2)],
      'dotnet' => [_wingetNumbered('Microsoft.DotNet.SDK', version, 1)],
      _ => null,
    };

/// 관리자 권한 안내 한 줄.
String windowsAdminNote(String tool) => switch (tool) {
      'node' => '버전을 바꿀 때 Windows가 관리자 권한을 물어요. [예]를 눌러 주세요.',
      'rustc' || 'cargo' => 'Rust로 빌드하려면 Visual Studio 빌드 도구도 필요해요.',
      _ => '설치 프로그램이 관리자 권한을 물을 수 있어요. [예]를 눌러 주세요.',
    };

/// 도구 관리자가 없을 때 안내. [has] 로 winget 이 있는지 보고 nvm-windows 설치 명령을 줄지 정한다.
GuideFix windowsManagerGuide(String manager, String tool, bool Function(String cli) has) => switch (manager) {
      'nvm' => GuideFix(
          title: 'nvm-windows가 필요해요',
          body: '$tool 을(를) 설치하거나 버전을 바꾸려면 nvm-windows가 있어야 해요. 포폴링이 대신 설치하지는 않아요. '
              '설치한 뒤 포폴링을 다시 켜고 [다시 점검]을 눌러 주세요.',
          command: has('winget') ? _winget('CoreyButler.NVMforWindows') : null,
          url: 'https://github.com/coreybutler/nvm-windows',
        ),
      'npm' => npmGuide(tool),
      'rustup' => rustupGuide(tool, has('winget') ? _winget('Rustlang.Rustup') : null),
      _ => GuideFix(
          title: 'winget(앱 설치 관리자)이 필요해요',
          body: '$tool 을(를) 설치하려면 winget이 있어야 해요. 포폴링이 대신 설치하지는 않아요. '
              'Microsoft Store에서 "앱 설치 관리자"를 설치한 뒤 [다시 점검]을 눌러 주세요.',
          url: 'https://learn.microsoft.com/windows/package-manager/winget/',
        ),
    };
