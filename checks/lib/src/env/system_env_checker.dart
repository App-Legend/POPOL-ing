import 'dart:async';
import 'dart:io';

import 'package:popoling_core/contracts.dart';

import '../port_owner/port_owner_lookup.dart';
import 'cli_location.dart';
import 'version.dart';
import 'windows_cli.dart';

export '../port_owner/port_owner_lookup.dart' show RunProcess;

/// 명령 이름과 인자로 실제 실행할 `[실행 파일, ...인자]` 를 정한다. 못 찾으면 null(미설치).
/// 실행하면 안 되는 경로면 [FormatException].
typedef ResolveCli = List<String>? Function(String cli, List<String> args);

/// 명령 파일의 위치(설치 위치 칸). 못 찾으면 null.
typedef LocateCli = String? Function(String cli);

/// 환경 점검(FR-07)의 진짜 구현. `requires` 의 명령을 실제로 실행해 버전을 읽는다.
///
/// - 버전은 `<명령> --version` 의 출력(stdout·stderr)에서 처음 나오는 `x.y(.z)` 로 읽는다.
///   출력 방식이 다른 도구만 [_versionArgs] 에 따로 적는다.
/// - 명령 이름은 [_safeName] 만 실행한다. popoling.yaml 은 남이 만든 것일 수 있어서.
/// - 도구는 [cliTimeout], Docker 는 [timeout] 안에 답이 없으면 점검 실패로 본다(Docker 는 켜지는 중일 수 있어 꺼짐으로 보지 않는다).
class SystemEnvChecker implements EnvChecker {
  SystemEnvChecker({
    RunProcess run = runProcess,
    ResolveCli? resolve,
    LocateCli? locate,
    this.timeout = const Duration(seconds: 10),
    this.cliTimeout = const Duration(seconds: 30),
    Map<String, String>? environment,
    bool Function(String path)? dirExists,
    String? Function(String path)? readText,
    bool? isMacOS,
  })
      // ignore: prefer_initializing_formals, 이름 있는 매개변수는 _ 로 시작할 수 없다
      : _run = run,
        _resolve = resolve ?? resolveCliForPlatform,
        _locate = locate ?? locateCliForPlatform,
        _environment = environment ?? Platform.environment,
        _dirExists = dirExists ?? ((p) => Directory(p).existsSync()),
        _readText = readText ?? _readFileOrNull,
        _isMacOS = isMacOS ?? Platform.isMacOS;

  final RunProcess _run;
  final ResolveCli _resolve;
  final LocateCli _locate;
  final Map<String, String> _environment;
  final bool Function(String path) _dirExists;
  final String? Function(String path) _readText;
  final bool _isMacOS;

  static String? _readFileOrNull(String path) {
    try {
      return File(path).readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  /// Docker 를 기다리는 시간. [전체 실행] 전에도 쓰여서 짧게 둔다.
  final Duration timeout;

  /// 도구의 버전 명령을 기다리는 시간. 처음 실행이 느린 도구(flutter 등)가 있어 더 길다.
  final Duration cliTimeout;

  static final _safeName = RegExp(r'^[A-Za-z0-9._-]+$');

  /// `--version` 이 아닌 도구. java 는 `-version` 으로 stderr 에, go 는 `version` 으로 답한다.
  static const _versionArgs = {
    'java': ['-version'],
    'go': ['version'],
  };

  /// 이 이름이 없으면 대신 시도할 이름. `python` 은 macOS 에서 `python3` 로만 설치돼 있는 경우가 많다.
  static const _fallbacks = {'python': 'python3'};

  /// 출력에서 읽은 버전. Java 8 까지는 `1.8.0_381` 처럼 앞에 `1.` 이 붙어서 떼어 낸다(그대로 두면 `>=8` 을 못 넘는다).
  static String? _foundVersion(String cli, String text) {
    final v = readVersion(text);
    return cli == 'java' && v != null && v.startsWith('1.') ? v.substring(2) : v;
  }

  @override
  Future<List<EnvCheckResult>> check(List<Requirement> requires) async =>
      List.unmodifiable(await Future.wait([for (final r in requires) _check(r)]));

  Future<EnvCheckResult> _check(Requirement requirement) async {
    try {
      return switch (requirement) {
        CliRequirement() => await _cli(requirement),
        DockerRequirement() => await _docker(requirement),
        SdkRequirement() => await _sdk(requirement),
      };
    } on Object catch (e) {
      // 약속: 점검 중 문제는 예외 대신 결과로 돌려준다.
      return EnvCheckResult(requirement: requirement, status: EnvStatus.checkFailed, message: '점검하다 문제가 생겼어요: $e');
    }
  }

  Future<EnvCheckResult> _cli(CliRequirement r) async {
    // 실제로 실행한 명령. python 은 맥·리눅스에서 python3 로만 있을 수 있다.
    var ran = r.cli;
    EnvCheckResult result(EnvStatus status, {String? found, String? message}) => EnvCheckResult(
          requirement: r,
          status: status,
          foundVersion: found,
          message: message,
          installPath: status == EnvStatus.notInstalled ? null : _where(ran),
        );
    final cli = r.cli;

    if (!_safeName.hasMatch(cli) || cli.startsWith('.')) {
      return result(EnvStatus.checkFailed, message: '명령 이름에는 영문·숫자·. - _ 만 쓸 수 있어요: "$cli"');
    }
    var output = await _call(cli, _versionArgs[cli] ?? const ['--version'], limit: cliTimeout);
    if (output is _NotFound && _fallbacks[cli] != null) {
      ran = _fallbacks[cli]!;
      output = await _call(ran, _versionArgs[cli] ?? const ['--version'], limit: cliTimeout);
    }
    switch (output) {
      case _NotFound():
        return result(EnvStatus.notInstalled, message: '$cli 명령을 찾을 수 없어요. 설치했다면 PATH 에 들어 있는지 확인해 주세요.');
      case _Failed(:final message):
        return result(EnvStatus.checkFailed, message: message);
      case _Output(:final text, :final exitCode):
        final found = _foundVersion(cli, text);
        // 실패로 끝났고 버전도 없으면 설치됐다고 볼 수 없다(예: Java 가 없는 macOS 의 /usr/bin/java).
        if (exitCode != 0 && found == null) {
          final said = text.split('\n').map((l) => l.trim()).firstWhere((l) => l.isNotEmpty, orElse: () => '');
          return result(EnvStatus.checkFailed, message: '$cli 가 실패했어요(종료 코드 $exitCode)${said.isEmpty ? '' : ': $said'}');
        }
        final range = r.version;
        if (range == null) return result(EnvStatus.passed, found: found);
        if (versionAllows(range, '0') == null) return result(EnvStatus.checkFailed, found: found, message: '버전 조건을 읽을 수 없어요: $range');
        if (found == null) return result(EnvStatus.checkFailed, message: '$cli 버전을 읽지 못했어요.');
        return versionAllows(range, found)!
            ? result(EnvStatus.passed, found: found)
            : result(EnvStatus.versionMismatch, found: found, message: '$range 이 필요한데 지금은 $found 이에요.');
    }
  }

  Future<EnvCheckResult> _docker(DockerRequirement r) async {
    final output = await _call('docker', const ['version', '--format', '{{.Server.Version}}'], limit: timeout, requireSuccess: true);
    return switch (output) {
      _NotFound() => EnvCheckResult(
          requirement: r, status: EnvStatus.notInstalled, message: 'docker 명령을 찾을 수 없어요. Docker Desktop 을 설치해 주세요.'),
      _Failed(timedOut: true) => EnvCheckResult(
          requirement: r,
          status: EnvStatus.checkFailed,
          message: 'Docker 가 ${timeout.inSeconds}초 안에 답하지 않았어요. 켜지는 중일 수 있어요. 잠시 뒤 [환경 다시 점검]을 눌러 주세요.',
          installPath: _where('docker')),
      _Failed() => EnvCheckResult(
          requirement: r,
          status: EnvStatus.daemonNotRunning,
          message: 'Docker 가 꺼져 있어요. Docker Desktop 을 실행해 주세요.',
          installPath: _where('docker')),
      _Output(:final text) => EnvCheckResult(
          requirement: r, status: EnvStatus.passed, foundVersion: readVersion(text) ?? text.trim(), installPath: _where('docker')),
    };
  }

  /// 개발 키트. Android SDK 는 폴더를, Xcode 는 `xcodebuild -version` 을 본다(#306).
  Future<EnvCheckResult> _sdk(SdkRequirement r) async => switch (r.kind) {
        SdkRequirement.android => _androidSdk(r),
        SdkRequirement.xcode => await _xcode(r),
        _ => EnvCheckResult(requirement: r, status: EnvStatus.checkFailed, message: '알 수 없는 개발 키트예요: ${r.kind}'),
      };

  EnvCheckResult _androidSdk(SdkRequirement r) {
    final sep = Platform.pathSeparator;
    final home = _environment['HOME'] ?? _environment['USERPROFILE'];
    final local = _environment['LOCALAPPDATA'];
    // Flutter 와 같은 순서: 환경 변수 → Android Studio 가 기본으로 까는 곳.
    final named = [
      for (final key in const ['ANDROID_HOME', 'ANDROID_SDK_ROOT']) if (_environment[key]?.trim() case final v? when v.isNotEmpty) v,
    ];
    final candidates = [
      ...named,
      if (local != null && local.isNotEmpty) '$local${sep}Android${sep}Sdk',
      if (home != null && home.isNotEmpty) ...['$home${sep}Library${sep}Android${sep}sdk', '$home${sep}Android${sep}Sdk'],
    ];
    var empty = false;
    for (final dir in candidates) {
      if (!_dirExists(dir)) continue;
      // Android Studio 를 지워도 SDK 폴더는 남을 수 있다. 빌드에 꼭 쓰는 platform-tools 까지 본다.
      if (!_dirExists('$dir${sep}platform-tools')) {
        empty = true;
        continue;
      }
      final props = _readText('$dir${sep}platform-tools${sep}source.properties');
      final revision = props == null ? null : RegExp(r'^Pkg\.Revision=(.+)$', multiLine: true).firstMatch(props)?.group(1)?.trim();
      return EnvCheckResult(requirement: r, status: EnvStatus.passed, foundVersion: revision, installPath: dir);
    }
    return EnvCheckResult(
      requirement: r,
      status: EnvStatus.notInstalled,
      message: empty
          ? 'SDK 폴더는 있지만 platform-tools 가 없어요. Android Studio 의 SDK Manager 에서 설치해 주세요.'
          : named.isEmpty
          ? 'Android SDK 폴더를 찾지 못했어요. Android Studio 를 설치하거나 ANDROID_HOME 을 SDK 폴더로 정해 주세요.'
          : 'ANDROID_HOME 이 가리키는 폴더가 없어요. 폴더 위치를 다시 확인해 주세요.',
    );
  }

  Future<EnvCheckResult> _xcode(SdkRequirement r) async {
    // Xcode 는 맥에만 있다. 윈도우에서는 확인할 게 없어서 막지 않는다.
    if (!_isMacOS) return EnvCheckResult(requirement: r, status: EnvStatus.passed, message: 'Xcode 는 macOS 에서만 확인해요.');
    final output = await _call('xcodebuild', const ['-version'], limit: cliTimeout);
    switch (output) {
      case _NotFound():
        return EnvCheckResult(requirement: r, status: EnvStatus.notInstalled, message: 'Xcode 를 찾을 수 없어요. App Store 에서 Xcode 를 설치해 주세요.');
      case _Failed(:final message):
        return EnvCheckResult(requirement: r, status: EnvStatus.checkFailed, message: message);
      case _Output(:final text, :final exitCode):
        final found = readVersion(text);
        // 명령줄 도구만 있으면 xcodebuild 가 있어도 Xcode 앱이 없어 실패한다.
        if (exitCode != 0 || found == null) {
          return EnvCheckResult(requirement: r, status: EnvStatus.notInstalled, message: 'Xcode 앱이 설치돼 있지 않아요. App Store 에서 Xcode 를 설치해 주세요.');
        }
        return EnvCheckResult(requirement: r, status: EnvStatus.passed, foundVersion: found, installPath: _where('xcodebuild'));
    }
  }

  /// 설치 위치. 찾다가 문제가 생겨도 점검은 계속한다.
  String? _where(String cli) {
    if (!_safeName.hasMatch(cli) || cli.startsWith('.')) return null;
    try {
      return _locate(cli);
    } on Object {
      return null;
    }
  }

  /// [cli] 를 [args] 로 실행한다. [requireSuccess] 면 종료 코드가 0 이 아닐 때 [_Failed].
  Future<_CallResult> _call(String cli, List<String> args, {required Duration limit, bool requireSuccess = false}) async {
    final List<String>? command;
    try {
      command = _resolve(cli, args);
    } on FormatException catch (e) {
      return _Failed(e.message);
    }
    if (command == null) return const _NotFound();
    try {
      // shortcut: 시간을 넘긴 명령은 기다리지 않을 뿐 끝까지 죽이지는 않는다. 버전 명령은 금방 끝나서.
      final r = await _run(command.first, command.sublist(1)).timeout(limit);
      if (requireSuccess && r.exitCode != 0) return _Failed('${r.stderr}'.trim());
      return _Output('${r.stdout}\n${r.stderr}', r.exitCode);
    } on ProcessException {
      return const _NotFound();
    } on TimeoutException {
      return _Failed('$cli 가 ${limit.inSeconds}초 안에 답하지 않았어요. [환경 다시 점검]을 눌러 보고, 계속 그러면 터미널에서 한 번 실행해 주세요.', timedOut: true);
    }
  }

}

/// 이 OS 에서 [cli] 를 [args] 로 실행할 `[실행 파일, ...인자]`. 못 찾으면 null(미설치).
/// Windows 에서 경로가 안전하지 않은 `.cmd`·`.bat` 이면 [FormatException].
List<String>? resolveCliForPlatform(String cli, List<String> args) {
  if (!Platform.isWindows) return [cli, ...args]; // macOS 는 Process.run 이 PATH 에서 찾고, 없으면 ProcessException
  final env = Platform.environment;
  return resolveWindowsCli(
    cli,
    args,
    path: env['PATH'] ?? env['Path'] ?? '',
    pathExt: env['PATHEXT'] ?? '.COM;.EXE;.BAT;.CMD',
    comSpec: env['ComSpec'] ?? env['COMSPEC'] ?? r'C:\Windows\System32\cmd.exe',
    exists: (f) => File(f).existsSync(),
  );
}

sealed class _CallResult {
  const _CallResult();
}

class _NotFound extends _CallResult {
  const _NotFound();
}

class _Failed extends _CallResult {
  const _Failed(this.message, {this.timedOut = false});
  final String message;
  final bool timedOut;
}

class _Output extends _CallResult {
  const _Output(this.text, this.exitCode);
  final String text;
  final int exitCode;
}
