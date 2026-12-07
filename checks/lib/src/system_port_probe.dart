import 'dart:async';
import 'dart:io';

import 'package:popoling_core/contracts.dart';

import 'failure_reason.dart';
import 'port_owner/port_owner_lookup.dart';

/// [PortProbe] 진짜 구현.
///
/// [whoUses] 는 OS 명령으로 주인 PID·이름을 찾고(`port_owner/`), 그걸로 확실히 모르면
/// 직접 포트를 열어 보며 쓰는지만 확인한다(이때 PID·이름은 null).
/// 프로세스 종료는 사용자가 확인한 뒤 부르는 [endProcess] 에서만 한다.
class SystemPortProbe implements PortProbe {
  SystemPortProbe({PortOwnerLookup? owners, KillPid? kill, this.waitFor = const Duration(seconds: 5)})
      : _owners = owners ?? PortOwnerLookup.forPlatform(),
        _kill = kill ?? killPid;

  final PortOwnerLookup _owners;
  final KillPid _kill;

  /// 신호를 보낸 뒤 포트가 비기를 기다리는 시간.
  final Duration waitFor;

  @override
  Future<PortUsage> whoUses(int port) async {
    _checkPort(port);
    return await _owners.find(port) ?? await _tryBind(port);
  }

  @override
  Future<PortUsage> endProcess(PortInUse usage, {bool force = false}) async {
    final pid = usage.pid;
    if (pid == null) throw ArgumentError.value(pid, 'usage.pid', 'PID 를 모르면 끌 수 없어요');
    var now = await whoUses(usage.port);
    // 확인 창을 띄운 사이 주인이 바뀌었으면 끄지 않는다(PID 재사용)
    if (now is! PortInUse || now.pid != pid || now.processName != usage.processName) return now;
    await _kill(pid, force: force);
    final watch = Stopwatch()..start();
    while (watch.elapsed < waitFor) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      now = await whoUses(usage.port);
      if (now is! PortInUse || now.pid != pid) return now;
    }
    return now;
  }

  /// 루프백과 모든 주소(IPv4·IPv6)에 잠깐 열어 본다. 하나라도 이미 쓰고 있으면 실패한다.
  Future<PortUsage> _tryBind(int port) async {
    for (final address in [InternetAddress.loopbackIPv4, InternetAddress.anyIPv4]) {
      try {
        final server = await ServerSocket.bind(address, port);
        await server.close();
      } on SocketException {
        return PortInUse(port);
      }
    }
    for (final address in [InternetAddress.loopbackIPv6, InternetAddress.anyIPv6]) {
      // IPv6 가 없는 컴퓨터에서도 여는 데 실패하므로, 빈 포트로도 열리는 주소일 때만 사용 중으로 본다.
      if (!await _canBind(address, port) && await _canBind(address, 0)) return PortInUse(port);
    }
    return PortFree(port);
  }

  Future<bool> _canBind(InternetAddress address, int port) async {
    try {
      await (await ServerSocket.bind(address, port, v6Only: true)).close();
      return true;
    } on SocketException {
      return false;
    }
  }

  @override
  Future<ProbeResult> connect(int port, {String? host, Duration timeout = PortProbe.defaultTimeout}) async {
    _checkPort(port);
    final address = host ?? 'localhost';
    final target = '$address:$port';
    final watch = Stopwatch()..start();
    try {
      final socket = await Socket.connect(address, port, timeout: timeout);
      final elapsed = watch.elapsed;
      socket.destroy(); // 연결만 확인한다. 아무것도 보내지 않는다.
      return ProbeResult(target: target, ok: true, elapsed: elapsed);
    } on SocketException catch (e) {
      return ProbeResult(target: target, ok: false, failureReason: connectFailureReason(e, watch.elapsed, timeout));
    } on TimeoutException {
      return ProbeResult(target: target, ok: false, failureReason: timedOutReason(timeout));
    }
  }
}

/// [pid] 에 종료 신호를 보낸다. 테스트에서 바꿔 끼운다.
typedef KillPid = Future<void> Function(int pid, {required bool force});

/// macOS 는 SIGTERM/SIGKILL. Windows 의 `Process.killPid` 는 신호와 상관없이 강제 종료라서
/// 정상 종료는 `taskkill /PID`(창에 닫기 요청), 강제 종료만 `/F` 를 붙인다.
Future<void> killPid(int pid, {required bool force}) async {
  if (Platform.isWindows) {
    await Process.run('taskkill', ['/PID', '$pid', if (force) '/F']); // 실패해도 포트 상태로 판단한다
  } else {
    Process.killPid(pid, force ? ProcessSignal.sigkill : ProcessSignal.sigterm);
  }
}

void _checkPort(int port) {
  if (port < 1 || port > 65535) {
    throw ArgumentError.value(port, 'port', '포트 번호는 1~65535 사이여야 해요');
  }
}
