/// 환경 점검 결과 한 줄을 고칠 방법(#88, FR-07, AT-29): 앱이 실행할 명령([RunFix]) 또는 안내([GuideFix]).
///
/// 화면과 실행은 [fixFor] 만 본다. OS별 명령표는 `fix_recipe_macos.dart`·`fix_recipe_windows.dart` 에만 둔다.
library;

import 'dart:io';

import 'package:popoling_core/models.dart';

import 'fix_recipe_macos.dart';
import 'fix_recipe_windows.dart';
import 'fix_version.dart';

enum FixOs { macos, windows }

/// 이 컴퓨터의 OS. 지원 OS 는 macOS·Windows 뿐이라 나머지는 macOS 로 본다.
FixOs get currentFixOs => Platform.isWindows ? FixOs.windows : FixOs.macos;

sealed class FixPlan {
  const FixPlan();
}

/// 앱이 확인 창을 거쳐 실행한다. [commands] 는 차례로 실행할 인자 배열.
final class RunFix extends FixPlan {
  const RunFix({required this.tool, required this.install, required this.version, required this.commands, this.adminNote});

  final String tool;

  /// 설치하기(true) 또는 버전 바꾸기(false).
  final bool install;

  /// 설치할 버전. 빈 문자열이면 버전 없이(최신).
  final String version;
  final List<List<String>> commands;

  /// 관리자 권한을 물을 수 있으면 그 안내 한 줄.
  final String? adminNote;
}

/// 앱은 실행하지 않고 안내만 한다. [command] 는 [복사]로 줄 명령(없을 수 있다).
final class GuideFix extends FixPlan {
  const GuideFix({required this.title, required this.body, this.command, this.commands, this.url});

  final String title;
  final String body;

  /// [복사]로 줄 한 줄 명령.
  final List<String>? command;

  /// 여러 줄을 차례로 실행해야 할 때. [command] 대신 쓴다.
  final List<List<String>>? commands;
  final String? url;

  /// 안내 창에 보여 줄 명령들.
  List<List<String>> get lines => commands ?? [?command];
}

/// 화면에 보여 주고 복사할 한 줄. 실행은 언제나 인자 배열로 한다.
String commandLine(List<String> command) => command.join(' ');

/// rust 의 특정 버전 설치(두 OS 가 같다).
List<List<String>> rustupCommands(String version) => [
      ['rustup', 'toolchain', 'install', version],
      ['rustup', 'default', version],
    ];

/// 버전을 정한 pnpm·yarn 설치에 npm 이 없을 때.
GuideFix npmGuide(String tool) => GuideFix(
      title: 'Node.js(npm)가 필요해요',
      body: '필요한 버전의 $tool 을(를) 설치하려면 npm이 있어야 해요. Node.js를 설치한 뒤 포폴링을 다시 켜고 [다시 점검]을 눌러 주세요.',
      url: 'https://nodejs.org',
    );

/// 버전을 정한 rust 설치에 rustup 이 없을 때. [command] 는 rustup 설치 명령.
GuideFix rustupGuide(String tool, List<String>? command) => GuideFix(
      title: 'rustup이 필요해요',
      body: '필요한 버전의 $tool 을(를) 설치하려면 rustup이 있어야 해요. rustup을 설치하고 PATH에 잡히는지 확인한 뒤 '
          '포폴링을 다시 켜고 [다시 점검]을 눌러 주세요.',
      command: command,
      url: 'https://rustup.rs',
    );

/// 명령 한 줄로 설치하기 어려워 공식 안내만 주는 도구(#307): 이름 → (화면 이름, 주소).
const _guideOnly = {
  'flutter': ('Flutter', 'https://docs.flutter.dev/get-started/install'),
  'gradle': ('Gradle', 'https://gradle.org/install/'),
  'mvn': ('Maven', 'https://maven.apache.org/install.html'),
  'composer': ('Composer', 'https://getcomposer.org/download/'),
  SdkRequirement.android: ('Android SDK', 'https://developer.android.com/studio'),
  SdkRequirement.xcode: ('Xcode', 'https://apps.apple.com/app/xcode/id497799835'),
};

/// [tool] 의 공식 설치 안내. 모르는 도구면 null.
GuideFix? installGuideFor(String tool) {
  final found = _guideOnly[tool];
  if (found == null) return null;
  final (label, url) = found;
  return GuideFix(
    title: '$label 설치 안내',
    body: '$label 은(는) 포폴링이 대신 설치하지 않아요. 공식 안내를 따라 설치한 뒤 포폴링을 다시 켜고 [다시 점검]을 눌러 주세요.',
    url: url,
  );
}

/// [r] 을 고칠 방법. 고칠 게 없거나(맞음·확인 못 함·Docker 꺼짐) 표에 없는 도구면 null.
///
/// [has] 는 도구 관리자(brew·winget·nvm)가 이 컴퓨터에 있는지.
FixPlan? fixFor(EnvCheckResult r, {required FixOs os, required bool Function(String cli) has}) {
  if (r.status != EnvStatus.notInstalled && r.status != EnvStatus.versionMismatch) return null;
  final (tool, range) = switch (r.requirement) {
    CliRequirement(:final cli, :final version) => (cli, version),
    DockerRequirement() => ('docker', null),
    SdkRequirement(:final kind) => (kind, null),
  };
  final install = r.status == EnvStatus.notInstalled;
  List<List<String>>? commands(String v) => switch (os) {
        FixOs.macos => macosCommands(tool, v),
        FixOs.windows => windowsCommands(tool, v),
      };
  if (commands('') == null) return null; // 표에 없는 도구

  final version = pickVersion(tool, range);
  final cmds = version == null ? null : commands(version);
  if (version == null || cmds == null) {
    return GuideFix(
      title: '$tool 을(를) 직접 설치해 주세요',
      body: '필요한 버전($range)에 맞는 버전을 포폴링이 고를 수 없어요. 필요한 버전을 직접 골라 설치한 뒤 [다시 점검]을 눌러 주세요.',
    );
  }
  final label = version.isEmpty ? tool : '$tool $version';

  // rustup 으로 깐 rust 가 낮으면 rustup 을 다시 설치해도 그대로다. 최신으로 올리는 명령을 안내한다.
  if (!install && version.isEmpty && (tool == 'rustc' || tool == 'cargo') && has('rustup')) {
    return GuideFix(
      title: '$tool 을(를) 업데이트해 주세요',
      body: '포폴링이 $tool 버전을 대신 바꾸지는 않아요. 아래 명령을 터미널에 붙여 넣어 업데이트해 주세요.',
      command: const ['rustup', 'update', 'stable'],
    );
  }

  // node 가 아닌 도구의 버전은 앱이 바꾸지 않는다. 어느 버전이 쓰일지는 PATH·JAVA_HOME 순서로 정해져서다.
  if (!install && tool != 'node') {
    return GuideFix(
      title: '$label을(를) 설치해 주세요',
      body: '포폴링이 $tool 버전을 대신 바꾸지는 않아요. 아래 명령을 터미널에 붙여 넣어 설치해 주세요. '
          '설치한 뒤에도 예전 버전이 잡히면 PATH에서 새 버전이 앞에 오도록 바꿔야 해요.',
      command: cmds.length == 1 ? cmds.single : null,
      commands: cmds.length > 1 ? cmds : null,
    );
  }

  final manager = switch (os) { FixOs.macos => macosManager(tool, version), FixOs.windows => windowsManager(tool, version) };
  if (!has(manager)) {
    return switch (os) {
      FixOs.macos => macosManagerGuide(manager, tool),
      FixOs.windows => windowsManagerGuide(manager, tool, has),
    };
  }
  return RunFix(
    tool: tool,
    install: install,
    version: version,
    commands: cmds,
    adminNote: switch (os) { FixOs.macos => macosAdminNote(tool), FixOs.windows => windowsAdminNote(tool) },
  );
}
