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
  const GuideFix({required this.title, required this.body, this.command, this.url});

  final String title;
  final String body;
  final List<String>? command;
  final String? url;
}

/// 화면에 보여 주고 복사할 한 줄. 실행은 언제나 인자 배열로 한다.
String commandLine(List<String> command) => command.join(' ');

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
  if (commands('0') == null) return null; // 표에 없는 도구

  final version = pickVersion(tool, range);
  if (version == null) {
    return GuideFix(
      title: '$tool 을(를) 직접 설치해 주세요',
      body: '필요한 버전($range)에 맞는 버전을 포폴링이 고를 수 없어요. 필요한 버전을 직접 골라 설치한 뒤 [다시 점검]을 눌러 주세요.',
    );
  }
  final cmds = commands(version)!;
  final label = version.isEmpty ? tool : '$tool $version';

  // node 가 아닌 도구의 버전은 앱이 바꾸지 않는다. 어느 버전이 쓰일지는 PATH·JAVA_HOME 순서로 정해져서다.
  if (!install && tool != 'node') {
    return GuideFix(
      title: '$label을(를) 설치해 주세요',
      body: '포폴링이 $tool 버전을 대신 바꾸지는 않아요. 아래 명령을 터미널에 붙여 넣어 설치해 주세요. '
          '설치한 뒤에도 예전 버전이 잡히면 PATH에서 새 버전이 앞에 오도록 바꿔야 해요.',
      command: cmds.length == 1 ? cmds.single : null,
    );
  }

  final manager = switch (os) { FixOs.macos => macosManager(tool), FixOs.windows => windowsManager(tool) };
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
