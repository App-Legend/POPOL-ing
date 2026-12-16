import 'dart:io';

import 'package:popoling_core/models.dart';
import 'package:popoling_core/shell_path.dart';

import 'macos_port_owner.dart';
import 'windows_port_owner.dart';

/// 외부 명령 실행. 테스트에서 기록된 출력으로 바꿔 끼운다.
typedef RunProcess = Future<ProcessResult> Function(String executable, List<String> arguments);

/// macOS 에서 아이콘으로 켠 앱은 PATH 가 짧아 `docker`·`brew` 를 못 찾는다. 터미널과 같은 PATH 로 실행한다(#362).
Future<ProcessResult> runProcess(String executable, List<String> arguments) async {
  final path = await loginShellPathOnce();
  return Process.run(executable, arguments, environment: path == null ? null : {'PATH': path});
}

/// 이 컴퓨터에서 TCP 포트를 열어 둔(LISTEN) 프로세스를 OS 명령으로 찾는다. OS별 코드는 이 폴더에만 둔다.
abstract interface class PortOwnerLookup {
  /// 지금 OS 에 맞는 구현. 지원하지 않는 OS 면 아무것도 모른다고 답한다.
  factory PortOwnerLookup.forPlatform({RunProcess run = runProcess}) {
    if (Platform.isWindows) return WindowsPortOwner(run: run);
    if (Platform.isMacOS) return MacosPortOwner(run: run);
    return const _Unknown();
  }

  /// - [PortInUse]: 주인을 찾았다(PID·이름).
  /// - [PortFree]: 모든 프로세스를 봤는데 아무도 안 쓴다.
  /// - null: 확실히 모른다(명령 실패, 권한 때문에 남의 프로세스가 안 보임). 부르는 쪽이 다른 방법으로 확인한다.
  Future<PortUsage?> find(int port);
}

/// 컨테이너가 연 포트를 대신 듣는 Docker 프로그램인가. 끄면 다른 컨테이너까지 함께 꺼지므로
/// 이런 프로그램이 듣는 포트는 PID 를 넘기지 않는다(PID 가 없으면 어느 화면도 종료 버튼을 만들지 않는다).
/// macOS `lsof` 는 이름을 `com.docke` 처럼 자를 수 있다. `wslrelay` 는 Windows 에서 WSL·Docker 의 포트를 이어 준다.
bool isDockerProxy(String? processName) {
  final name = processName?.toLowerCase() ?? '';
  return const ['com.docke', 'vpnkit', 'wslrelay'].any(name.startsWith);
}

/// 여러 프로그램의 이름을 [PortInUse.processName] 하나에 담을 때 사이에 두는 글자.
const listenerSeparator = ', ';

/// 한 포트를 듣는 [names] 중에 Docker 가 있으면 모두의 이름(Docker 먼저, 겹치지 않게). 없으면 null.
String? dockerListeners(Iterable<String?> names) {
  final known = {...names.nonNulls};
  if (!known.any(isDockerProxy)) return null;
  return [...known.where(isDockerProxy), ...known.where((n) => !isDockerProxy(n))].join(listenerSeparator);
}

class _Unknown implements PortOwnerLookup {
  const _Unknown();

  @override
  Future<PortUsage?> find(int port) async => null;
}
