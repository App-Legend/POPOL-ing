import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_compose/src/docker_item_launcher.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';

void main() {
  group('remoteFailureReason', () {
    test('확인 기능의 짧은 이유를 다음에 할 일이 담긴 문장으로 바꾼다', () {
      expect(remoteFailureReason('연결 거부'), '원격 서버가 연결을 받지 않아요(연결 거부). 서버가 켜져 있는지, 주소와 포트가 맞는지 확인해 주세요.');
      expect(remoteFailureReason('주소를 찾을 수 없음'), '원격 서버 주소를 찾을 수 없어요. 주소가 맞는지, 인터넷에 연결돼 있는지 확인해 주세요.');
      expect(remoteFailureReason('응답 없음 (5초 안에 답이 없음)'),
          '원격 서버가 답하지 않아요(응답 없음 (5초 안에 답이 없음)). 서버가 켜져 있는지, 인터넷·VPN 연결을 확인해 주세요.');
      expect(remoteFailureReason('기대 200, 받은 503'), '원격 서버가 예상과 다른 응답을 보냈어요(기대 200, 받은 503). 서버 상태를 확인해 주세요.');
    });

    test('모르는 이유는 괄호에 그대로 남기고, 없으면 일반 안내', () {
      expect(remoteFailureReason('연결 실패'), '원격 서버에 연결하지 못했어요(연결 실패). 서버가 켜져 있는지, 인터넷에 연결돼 있는지 확인해 주세요.');
      expect(remoteFailureReason(null), '원격 서버에 연결하지 못했어요. 서버가 켜져 있는지, 인터넷에 연결돼 있는지 확인해 주세요.');
    });
  });

  group('원격 항목 시작·상태', () {
    const portRemote = RemoteService(id: 'old-api', ready: PortReady(port: 3306, host: 'db.example.com'));
    const httpRemote = RemoteService(id: 'storage', ready: HttpReady(url: 'https://storage.example.com/health'));

    Future<(DockerItemLauncher, String)> launcherWith({Map<String, int> http = const {}, PortProbe? ports}) async {
      final repo = FakeProjectRepository(existingFolders: ['/projects/shop'])
        ..addFolder('/projects/shop', config: const ProjectConfig(services: [portRemote, httpRemote]));
      final project = await repo.addProject('/projects/shop');
      final launcher = DockerItemLauncher(
        projects: () => repo,
        http: () => FakeHttpProbe(responses: http),
        ports: () => ports ?? FakePortProbe(),
      );
      return (launcher, project.id);
    }

    test('연결 안 되면 쉬운 문장과 확인한 곳을 남긴다', () async {
      final (launcher, id) = await launcherWith();
      final status = await launcher.start(id, portRemote) as RemoteStatus;

      expect(status.connected, isFalse);
      expect(status.probe.target, 'db.example.com:3306');
      expect(status.probe.failureReason, startsWith('원격 서버가 연결을 받지 않아요(연결 거부).'));
    });

    test('원격 port 확인은 Windows 거부 재시도(약 2초)보다 길게 기다린다', () async {
      final ports = _TimeoutRecorder();
      final (launcher, id) = await launcherWith(ports: ports);
      await launcher.status(id, portRemote);
      expect(ports.timeouts, [DockerItemLauncher.remotePortTimeout]);
      expect(DockerItemLauncher.remotePortTimeout, greaterThan(const Duration(milliseconds: 2500)));
    });

    test('응답 코드가 다르면 코드도 그대로 남긴다', () async {
      final (launcher, id) = await launcherWith(http: {'https://storage.example.com/health': 503});
      final status = await launcher.status(id, httpRemote) as RemoteStatus;

      expect(status.probe.statusCode, 503);
      expect(status.probe.failureReason, contains('기대 200~399, 받은 503'));
    });

    test('연결되면 이유가 없다', () async {
      final (launcher, id) = await launcherWith(http: {'https://storage.example.com/health': 200});
      final status = await launcher.start(id, httpRemote) as RemoteStatus;

      expect(status.connected, isTrue);
      expect(status.probe.failureReason, isNull);
    });
  });
}

/// connect 에 넘긴 대기 시간을 기록한다.
class _TimeoutRecorder extends FakePortProbe {
  final timeouts = <Duration>[];

  @override
  Future<ProbeResult> connect(int port, {String? host, Duration timeout = PortProbe.defaultTimeout}) {
    timeouts.add(timeout);
    return super.connect(port, host: host, timeout: timeout);
  }
}
