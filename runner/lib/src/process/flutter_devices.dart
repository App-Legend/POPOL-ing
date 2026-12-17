import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:popoling_core/contracts.dart';

import 'windows_command.dart';

/// 모바일 앱을 띄울 곳 하나. [off] 면 아직 꺼진 에뮬레이터라 먼저 켜야 한다([id] 는 에뮬레이터 이름).
typedef MobileTarget = ({String id, String name, String platform, bool emulator, bool off});

/// `flutter run` 이 띄울 휴대폰·에뮬레이터를 찾고 켠다.
class FlutterDevices {
  FlutterDevices({
    this.run,
    this.environment,
    this.poll = const Duration(seconds: 2),
    this.bootTimeout = const Duration(minutes: 3),
  });

  /// 명령 실행. 테스트에서 바꿔 끼운다.
  final Future<ProcessResult> Function(List<String> command)? run;
  final Future<Map<String, String>> Function()? environment;
  final Duration poll;
  final Duration bootTimeout;

  /// [command] 를 [folder] 에서 띄우기 전에 기기를 정해야 하는가: 기기 지정 없는 `flutter run` 이고,
  /// Android·iOS 용 앱(이 컴퓨터용 폴더가 같이 있어도 된다. 그때는 [hasDesktop] 으로 목록에 이 컴퓨터를 더한다). 웹용 폴더가 같이 있으면 [hasWeb] 으로 브라우저도 목록에 더한다.
  static bool applies(List<String> command, String folder) {
    final name = command.first.replaceAll(r'\', '/').split('/').last.toLowerCase();
    if ((name != 'flutter' && name != 'flutter.bat') || !command.contains('run')) return false;
    if (command.any((a) => a.startsWith('-d') || a.startsWith('--device-id'))) return false;
    bool has(String dir) => Directory('$folder${Platform.pathSeparator}$dir').existsSync();
    return has('android') || has('ios');
  }

  /// [folder] 에 이 컴퓨터(macOS·Windows)용 폴더가 있는가.
  static bool hasDesktop(String folder) => Directory('$folder${Platform.pathSeparator}${Platform.operatingSystem}').existsSync();

  /// [folder] 에 웹용 폴더가 있는가.
  static bool hasWeb(String folder) => Directory('$folder${Platform.pathSeparator}web').existsSync();

  /// 띄울 수 있는 곳: 연결된 휴대폰, 켜진 에뮬레이터, 이 컴퓨터([desktop] 일 때만), 브라우저([web] 일 때만), 꺼진 에뮬레이터 순서.
  /// 에뮬레이터가 이미 켜진 쪽(android·ios)의 꺼진 목록은 뺀다(같은 것이 두 번 보일 수 있다).
  Future<List<MobileTarget>> targets({bool desktop = false, bool web = false}) async {
    final on = await connected();
    final running = {for (final d in on) if (d.emulator) d.platform};
    return [
      for (final d in on) if (!d.emulator && d.platform != 'desktop' && d.platform != 'web') d,
      for (final d in on) if (d.emulator) d,
      if (desktop) for (final d in on) if (d.platform == 'desktop') d,
      if (web) for (final d in on) if (d.platform == 'web') d,
      for (final e in await _emulators()) if (!running.contains(e.platform)) e,
    ];
  }

  /// 지난번 기기 [last] 를 지금 목록 [now] 에서 찾는다. 그때 켠 에뮬레이터는 지금 켜져 있는 같은 쪽 에뮬레이터다.
  /// 없으면(휴대폰을 뽑음 등) null 이라 다시 묻는다.
  static MobileTarget? again(MobileTarget? last, List<MobileTarget> now) {
    if (last == null) return null;
    return now.where((t) => t.id == last.id).firstOrNull ??
        (last.off ? now.where((t) => t.emulator && !t.off && t.platform == last.platform).firstOrNull : null);
  }

  /// 지금 연결됐거나 켜진 Android·iOS 기기와 이 컴퓨터·브라우저.
  Future<List<MobileTarget>> connected() async {
    final out = await _run(['flutter', 'devices', '--machine']);
    final start = out.indexOf('['); // 앞에 갱신 안내 같은 글이 붙을 수 있다
    if (start < 0) return const [];
    try {
      return [
        for (final d in jsonDecode(out.substring(start, out.lastIndexOf(']') + 1)) as List)
          if (d case {'id': final String id, 'name': final String name, 'targetPlatform': final String platform}
              when (platform.startsWith('android') || platform.startsWith('ios') || platform.startsWith('darwin') || platform.startsWith('windows') ||
                      (platform.startsWith('web') && id != 'web-server')) &&
                  d['isSupported'] != false)
            (
              id: id,
              name: name,
              platform: platform.startsWith('ios') ? 'ios' : platform.startsWith('android') ? 'android' : platform.startsWith('web') ? 'web' : 'desktop',
              emulator: d['emulator'] == true,
              off: false,
            ),
      ];
    } on FormatException {
      return const [];
    }
  }

  /// `flutter emulators` 의 `id • 이름 • 만든 곳 • android|ios` 줄.
  Future<List<MobileTarget>> _emulators() async => [
        for (final line in const LineSplitter().convert(await _run(['flutter', 'emulators'])))
          if (line.split('•').map((c) => c.trim()).toList() case [final id, final name, _, final platform]
              when platform == 'android' || platform == 'ios')
            (id: id, name: name, platform: platform, emulator: true, off: true),
      ];

  /// [target] 을 쓸 수 있게 해서 `-d` 에 넣을 기기 ID 를 돌려준다. 꺼진 에뮬레이터는 켜고 부팅을 기다린다.
  /// [cancelled] 가 true 가 되면 null. 켜지 못하면 [PopolingException].
  Future<String?> ready(MobileTarget target, {required bool Function() cancelled}) async {
    if (!target.off) return target.id;
    await _run(['flutter', 'emulators', '--launch', target.id]);
    final until = DateTime.now().add(bootTimeout);
    while (DateTime.now().isBefore(until)) {
      if (cancelled()) return null;
      for (final d in await connected()) {
        if (d.emulator && d.platform == target.platform && await _booted(d)) return d.id;
      }
      await Future<void>.delayed(poll);
    }
    throw PopolingException('${target.name} 켜기 실패 · 직접 켠 뒤 다시 시작');
  }

  /// Android 는 목록에 보여도 부팅 중일 수 있다. adb 가 없으면 보이는 것으로 충분하다고 본다.
  Future<bool> _booted(MobileTarget d) async {
    if (d.platform != 'android') return true;
    final out = await _run(['adb', '-s', d.id, 'shell', 'getprop', 'sys.boot_completed']);
    return out.trim() == '1'; // 부팅 중에는 빈 값이다
  }

  /// 표준 출력. 실행하지 못하면 빈 글.
  Future<String> _run(List<String> command) async {
    try {
      final r = await (run ?? _system)(command).timeout(const Duration(seconds: 60));
      return '${r.stdout}';
    } on ProcessException {
      return command.first == 'adb' ? '1' : '';
    } on TimeoutException {
      return '';
    }
  }

  Future<ProcessResult> _system(List<String> command) async {
    final env = await environment?.call() ?? const <String, String>{};
    if (!Platform.isWindows) return Process.run(command.first, command.sublist(1), environment: env);
    final all = Platform.environment;
    final resolved = resolveWindowsCommand(command,
        path: all['PATH'] ?? all['Path'] ?? '',
        pathExt: all['PATHEXT'] ?? '.COM;.EXE;.BAT;.CMD',
        comSpec: all['ComSpec'] ?? 'cmd.exe',
        exists: (f) => File(f).existsSync());
    return switch (resolved) {
      // flutter 는 UTF-8 로 쓴다. 기본(시스템 코드 페이지)으로 읽으면 `flutter emulators` 의 `•` 가 깨져 꺼진 에뮬레이터를 못 찾는다.
      RunCommand(:final executable, :final arguments) =>
        Process.run(executable, arguments, environment: env, stdoutEncoding: utf8, stderrEncoding: utf8),
      RefuseCommand(:final message) => throw ProcessException(command.first, command.sublist(1), message),
    };
  }
}
