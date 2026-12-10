import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/port_owner/macos_port_owner.dart';
import 'package:popoling_checks/src/port_owner/port_owner_lookup.dart';
import 'package:popoling_checks/src/port_owner/windows_port_owner.dart';
import 'package:popoling_checks/src/system_port_probe.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/testing.dart';

void main() {
  late ServerSocket server;
  late int freePort;

  setUp(() async {
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((client) => client.destroy());
    freePort = await _freePort();
  });
  tearDown(() => server.close());

  group('SystemPortProbe (이 컴퓨터)', () {
    portProbeContract(() async => PortProbeFixture(probe: SystemPortProbe(), freePort: freePort, busyPort: server.port));

    test('내가 연 포트의 주인은 이 테스트 프로세스다', () async {
      final usage = await SystemPortProbe().whoUses(server.port) as PortInUse;
      if (!Platform.isWindows && !Platform.isMacOS) return markTestSkipped('PID 찾기는 macOS·Windows 만');
      expect(usage.pid, pid);
      expect(usage.processName, isNotNull);
    });

    test('OS 명령으로 모르면 직접 열어 보고, PID 없이 사용 중이라고 답한다', () async {
      final probe = SystemPortProbe(owners: _Unknown());
      final busy = await probe.whoUses(server.port);
      expect(busy, isA<PortInUse>());
      expect((busy as PortInUse).pid, isNull);
      expect(await probe.whoUses(freePort), isA<PortFree>());
    });

    test('OS 명령으로 모를 때 IPv6 로만 연 포트도 사용 중이라고 답한다', () async {
      final v6 = await ServerSocket.bind(InternetAddress.loopbackIPv6, 0, v6Only: true);
      addTearDown(v6.close);
      expect(await SystemPortProbe(owners: _Unknown()).whoUses(v6.port), isA<PortInUse>());
    });
  });

  group('connect', () {
    final probe = SystemPortProbe();

    test('host 를 주면 그 주소로 연결하고 대상에 적는다', () async {
      final result = await probe.connect(server.port, host: '127.0.0.1');
      expect((result.ok, result.target), (true, '127.0.0.1:${server.port}'));
    });

    test('충분히 기다리면 비어 있는 포트는 연결 거부다', () async {
      // Windows 는 거부를 약 2초 뒤에 알려서 기본 대기 시간으로는 응답 없음이 될 수 있다.
      final result = await probe.connect(freePort, timeout: const Duration(seconds: 5));
      expect(result.failureReason, '연결 거부');
    });

    test('없는 주소는 주소를 찾을 수 없음', () async {
      final result = await probe.connect(80, host: 'no-such-host.invalid');
      expect((result.ok, result.failureReason), (false, '주소를 찾을 수 없음'));
    });
  });

  group('Windows 출력 읽기', () {
    const netstat = '''
활성 연결

  프로토콜  로컬 주소              외부 주소              상태            PID
  TCP    0.0.0.0:135            0.0.0.0:0              LISTENING       1180
  TCP    127.0.0.1:3306         127.0.0.1:52000        ESTABLISHED     9999
  TCP    127.0.0.1:52000        127.0.0.1:3306         ESTABLISHED     8888
  TCP    0.0.0.0:3306           0.0.0.0:0              LISTENING       4321
  TCP    [::]:5173              [::]:0                 LISTENING       777
''';

    test('netstat 에서 LISTEN 줄의 PID 만 찾는다 (상태 이름이 한국어여도)', () {
      expect(listeningPids(netstat, 3306), [4321]);
      expect(listeningPids(netstat, 5173), [777]);
      expect(listeningPids(netstat, 52000), isEmpty, reason: '연결된 쪽 포트는 LISTEN 이 아니다');
      expect(listeningPids(netstat.replaceAll('LISTENING', '수신 대기'), 135), [1180]);
    });

    test('tasklist 의 첫 칸이 프로그램 이름, 못 찾으면 null', () {
      expect(tasklistName('"node.exe","4321","Console","1","45,000 K"\r\n'), 'node.exe');
      expect(tasklistName('정보: 지정된 조건에 맞는 작업이 없습니다.\r\n'), isNull);
    });

    test('netstat·tasklist 결과로 PortInUse, 없으면 PortFree, 명령이 실패하면 모름', () async {
      final owner = WindowsPortOwner(run: (exe, args) async => switch (exe) {
            'netstat' => ProcessResult(0, 0, args.last == 'TCP' ? netstat : '', ''),
            _ => ProcessResult(0, 0, '"mysqld.exe","4321","Services","0","1 K"', ''),
          });
      final usage = await owner.find(3306) as PortInUse;
      expect((usage.pid, usage.processName), (4321, 'mysqld.exe'));
      expect(await owner.find(8080), isA<PortFree>());

      final broken = WindowsPortOwner(run: (exe, args) async => throw const ProcessException('netstat', []));
      expect(await broken.find(3306), isNull);
    });
  });

  group('Docker 가 듣는 포트는 PID 를 넘기지 않는다(#237)', () {
    // Docker 를 끄면 다른 컨테이너까지 함께 꺼진다. PID 가 없으면 어느 화면도 종료 버튼을 만들지 않는다.
    const names = {22004: 'com.docker.backend.exe', 8924: 'postgres.exe', 4036: 'wslrelay.exe', 11: 'node.exe', 12: 'java.exe'};
    String line(String address, int pid) => '  TCP    $address    0.0.0.0:0    LISTENING    $pid\n';
    WindowsPortOwner windows(String v4, [String v6 = '']) => WindowsPortOwner(run: (exe, args) async {
          if (exe == 'netstat') return ProcessResult(0, 0, args.last == 'TCP' ? v4 : v6, '');
          final pid = int.parse(args[1].split(' ').last);
          return ProcessResult(0, 0, '"${names[pid]}","$pid","Services","0","1 K"', '');
        });
    Future<(int?, String?)> owner(PortOwnerLookup lookup, int port) async {
      final usage = await lookup.find(port) as PortInUse;
      return (usage.pid, usage.processName);
    }

    test('Docker 혼자 듣는다', () async {
      expect(await owner(windows(line('127.0.0.1:54329', 22004)), 54329), (null, 'com.docker.backend.exe'));
      expect(await owner(windows('', line('[::1]:5433', 4036)), 5433), (null, 'wslrelay.exe'));
    });

    test('다른 프로그램과 같이 들으면 어느 쪽이 먼저 나와도 PID 를 넘기지 않는다', () async {
      final docker = line('0.0.0.0:5432', 22004);
      final postgres = line('0.0.0.0:5432', 8924);
      const both = (null, 'com.docker.backend.exe, postgres.exe'); // 화면이 둘 다 적게 이름을 모두 넘긴다
      expect(await owner(windows(docker + postgres), 5432), both);
      expect(await owner(windows(postgres + docker), 5432), both);
      expect(await owner(windows(postgres, line('[::]:5432', 22004)), 5432), both);
    });

    test('Docker 가 없으면 지금처럼 먼저 나온 PID', () async {
      expect(await owner(windows(line('0.0.0.0:3000', 11) + line('127.0.0.1:3000', 12)), 3000), (11, 'node.exe'));
    });

    test('macOS: 잘린 이름(com.docke)·vpnkit 도 Docker 로 본다', () async {
      MacosPortOwner mac(String out) => MacosPortOwner(run: (exe, args) async => ProcessResult(0, 0, out, ''));
      expect(await owner(mac('p1\ncpostgres\np2\nccom.docke\n'), 5432), (null, 'com.docke, postgres'));
      expect(await owner(mac('p3\ncvpnkit-bridge\n'), 5432), (null, 'vpnkit-bridge'));
      expect(await owner(mac('p4\ncnode\np5\ncjava\n'), 3000), (4, 'node'));
    });

    test('확인 창을 띄운 사이 Docker 가 같이 듣게 되면 끄지 않는다', () async {
      final kills = <int>[];
      final probe = SystemPortProbe(
        owners: windows(line('0.0.0.0:5432', 8924) + line('0.0.0.0:5432', 22004)),
        kill: (pid, {required force}) async => kills.add(pid),
      );
      await probe.endProcess(const PortInUse(5432, pid: 8924, processName: 'postgres.exe'));
      expect(kills, isEmpty);
    });
  });

  group('endProcess', () {
    const java = PortInUse(8080, pid: 99, processName: 'java');
    late _Scripted owners;
    late List<(int, bool)> kills;
    SystemPortProbe probe({void Function()? onKill}) => SystemPortProbe(
          owners: owners,
          waitFor: const Duration(milliseconds: 300),
          kill: (pid, {required force}) async {
            kills.add((pid, force));
            onKill?.call();
          },
        );
    setUp(() {
      owners = _Scripted(java);
      kills = [];
    });

    test('주인이 그대로면 신호를 보내고, 포트가 비면 PortFree', () async {
      final after = await probe(onKill: () => owners.now = const PortFree(8080)).endProcess(java);
      expect(after, isA<PortFree>());
      expect(kills, [(99, false)]);
    });

    test('확인 창을 띄운 사이 주인이 바뀌었으면 끄지 않는다', () async {
      owners.now = const PortInUse(8080, pid: 123, processName: 'node');
      final after = await probe().endProcess(java) as PortInUse;
      expect(after.pid, 123);
      expect(kills, isEmpty);
    });

    test('안 꺼지면 같은 PID 를 돌려주고, force 면 강제 신호', () async {
      final p = probe();
      expect((await p.endProcess(java) as PortInUse).pid, 99);
      await p.endProcess(java, force: true);
      expect(kills, [(99, false), (99, true)]);
    });

    test('PID 를 모르면 ArgumentError', () async {
      await expectLater(probe().endProcess(const PortInUse(8080)), throwsArgumentError);
    });
  });

  group('macOS 출력 읽기', () {
    test('lsof -F pc 에서 첫 프로세스의 PID·이름', () {
      final usage = lsofOwner('p4321\ncnode\np5555\ncother\n', 5173)!;
      expect((usage.port, usage.pid, usage.processName), (5173, 4321, 'node'));
      expect(lsofOwner('', 5173), isNull);
    });

    test('lsof 가 못 찾으면 PortFree 가 아니라 모름(남의 계정 프로세스는 안 보여서)', () async {
      final owner = MacosPortOwner(run: (exe, args) async => ProcessResult(0, 1, '', ''));
      expect(await owner.find(5173), isNull);
    });
  });
}

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

class _Unknown implements PortOwnerLookup {
  @override
  Future<PortUsage?> find(int port) async => null;
}

class _Scripted implements PortOwnerLookup {
  _Scripted(this.now);

  PortUsage now;

  @override
  Future<PortUsage?> find(int port) async => now;
}
