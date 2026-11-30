import '../models/probe.dart';

/// 포트 확인(FR-06)과 TCP 연결 확인.
///
/// - 진짜 구현: C (`checks/`)
/// - 쓰는 곳: A(시작 전 포트 확인, `type: port` 준비 조건), D(QA 의 port 검사), C(원격 연결 FR-18)
///
/// 지켜야 할 약속. `package:popoling_core/testing.dart` 의 [portProbeContract] 로 확인한다.
/// - 포트 번호가 1~65535 밖이면 [ArgumentError]. 그 밖의 실패는 예외 대신 결과로 돌려준다.
/// - [whoUses]·[connect] 는 프로세스를 종료하지 않는다. 종료는 사용자가 확인 창에서 동의한 뒤 [endProcess] 로만 한다.
abstract interface class PortProbe {
  /// [connect] 의 기본 대기 시간.
  static const defaultTimeout = Duration(seconds: 2);

  /// 이 컴퓨터에서 [port] 를 누가 쓰는지. 시작 전에 부른다.
  Future<PortUsage> whoUses(int port);

  /// [host] 의 [port] 에 TCP 연결이 되는지. [host] 가 null 이면 이 컴퓨터(localhost).
  /// [timeout] 안에 연결되지 않으면 실패다.
  Future<ProbeResult> connect(int port, {String? host, Duration timeout = defaultTimeout});

  /// [usage] 의 외부 프로그램을 끈다(FR-06). 사용자가 확인 창에서 동의한 뒤에만 부른다.
  ///
  /// 끄기 직전에 [whoUses] 로 다시 보고 PID·이름이 [usage] 와 같을 때만 신호를 보낸다(PID 는 재사용된다).
  /// [force] 가 false 면 정상 종료(macOS SIGTERM, Windows `taskkill /PID`), true 면 강제 종료.
  /// 끈 뒤 잠깐 기다려 본 포트 상태를 돌려준다.
  /// - [PortFree]: 꺼졌다.
  /// - 같은 PID 의 [PortInUse]: 안 꺼졌다. 사용자에게 강제로 끌지 다시 묻는다.
  /// - 다른 [PortInUse]: 주인이 바뀌어 끄지 않았다.
  /// [usage] 의 PID 가 null 이면 [ArgumentError].
  Future<PortUsage> endProcess(PortInUse usage, {bool force = false});
}
