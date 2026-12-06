@Timeout(Duration(minutes: 5)) // 실제 Docker 테스트는 처음에 이미지를 받는다.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_compose/src/docker_cli.dart';
import 'package:popoling_compose/src/docker_item_launcher.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/testing.dart';

void main() {
  group('DockerItemLauncher (실제 Docker)', () {
    late bool dockerRunning;
    setUpAll(() async => dockerRunning = await DockerCli().daemonRunning());

    itemLauncherContract(() async {
      final folder = await Directory.systemTemp.createTemp('popoling-compose-test');
      addTearDown(() => folder.delete(recursive: true));
      final port = await _freePort();
      File('${folder.path}/docker-compose.yml').writeAsStringSync('''
services:
  web:
    image: nginx:alpine
    ports: ["$port:80"]
''');
      const compose = ComposeService(id: 'web', file: './docker-compose.yml', services: ['web']);
      const process = ProcessService(id: 'api', command: ['echo', 'hi']);
      const remoteUp = RemoteService(id: 'storage', ready: HttpReady(url: 'https://storage.example.com/health'));
      const remoteDown = RemoteService(id: 'old-api', ready: PortReady(port: 3306, host: 'db.example.com'));

      final repo = FakeProjectRepository(existingFolders: [folder.path])
        ..addFolder(folder.path,
            config: const ProjectConfig(services: [compose, process, remoteUp, remoteDown]));
      final project = await repo.addProject(folder.path);
      if (dockerRunning) {
        // 중지는 컨테이너를 지우지 않으므로(#257) 이 테스트가 만든 컨테이너·볼륨은 여기서 치운다. 폴더를 지우기 전에 돈다.
        addTearDown(() => Process.run(
            'docker', ['compose', '-p', 'popoling-${project.id}', '-f', '${folder.path}/docker-compose.yml', 'down', '-v']));
      }

      return ItemLauncherFixture(
        launcher: DockerItemLauncher(
          projects: () => repo,
          http: () => FakeHttpProbe(responses: {'https://storage.example.com/health': 200}),
          ports: () => FakePortProbe(),
        ),
        projectId: project.id,
        compose: compose,
        composePort: port,
        process: process,
        remoteUp: remoteUp,
        remoteDown: remoteDown,
        dockerRunning: dockerRunning,
      );
    });
  });

  group('DockerItemLauncher 중지 뒤 데이터(실제 Docker, #257)', () {
    late bool dockerRunning;
    setUpAll(() async => dockerRunning = await DockerCli().daemonRunning());

    test('이름 없는 볼륨의 데이터는 멈췄다 다시 시작해도 남는다', () async {
      if (!dockerRunning) return markTestSkipped('Docker 가 꺼져 있는 환경');
      final folder = await Directory.systemTemp.createTemp('popoling-keep-data');
      File('${folder.path}${Platform.pathSeparator}docker-compose.yml').writeAsStringSync('services:\n  r:\n    image: redis:alpine\n');
      const item = ComposeService(id: 'r', file: './docker-compose.yml', services: ['r']);
      final repo = FakeProjectRepository(existingFolders: [folder.path])..addFolder(folder.path, config: const ProjectConfig(services: [item]));
      final project = await repo.addProject(folder.path);
      final launcher = DockerItemLauncher(projects: () => repo, http: () => FakeHttpProbe(), ports: () => FakePortProbe());
      final compose = ['compose', '-p', 'popoling-${project.id}', '-f', '${folder.path}${Platform.pathSeparator}docker-compose.yml'];
      addTearDown(() async {
        await Process.run('docker', [...compose, 'down', '-v']); // 이 테스트가 만든 컨테이너·볼륨만 지운다
        await folder.delete(recursive: true);
      });

      await launcher.start(project.id, item);
      await Process.run('docker', [...compose, 'exec', '-T', 'r', 'sh', '-c', 'echo hello > /data/mine.txt']);
      await launcher.stop(project.id, item);
      expect(((await launcher.status(project.id, item)) as ComposeStatus).containers, isEmpty);

      await launcher.start(project.id, item);
      final read = await Process.run('docker', [...compose, 'exec', '-T', 'r', 'cat', '/data/mine.txt']);
      expect('${read.stdout}'.trim(), 'hello');
    });
  });

  group('DockerItemLauncher 가 넘기는 명령', () {
    late _RecordingDocker docker;
    late DockerItemLauncher launcher;
    late FakeProjectRepository repo;
    const db = ComposeService(id: 'db', file: './docker-compose.yml', services: ['mysql']);
    const whole = ComposeService(id: 'all', file: './docker-compose.yml');
    const backend = ComposeService(id: 'backend', file: './docker-compose.yml', services: ['backend']);

    setUp(() async {
      docker = _RecordingDocker();
      repo = FakeProjectRepository(existingFolders: ['/projects/shop'])
        ..addFolder('/projects/shop', config: const ProjectConfig(services: [db, whole, backend]));
      await repo.addProject('/projects/shop');
      launcher = DockerItemLauncher(
        projects: () => repo,
        http: () => FakeHttpProbe(),
        ports: () => FakePortProbe(),
        docker: docker.cli,
      );
    });

    test('Compose 는 항상 -p popoling-<프로젝트ID> 와 프로젝트 폴더 안의 compose 파일로 부른다', () async {
      await launcher.start('shop', db);
      final up = docker.calls.firstWhere((c) => c.contains('up'));
      expect(up.sublist(0, 3), ['compose', '-p', 'popoling-shop']);
      expect(up[4], endsWith('docker-compose.yml'));
      expect(up.sublist(5), ['up', '-d', 'mysql']);
    });

    List<String> composeCall(String sub) => docker.calls.firstWhere((c) => c.first == 'compose' && c[5] == sub);

    test('멈출 때는 이 항목의 서비스만 멈추고, 컨테이너와 볼륨은 지우지 않는다(#257)', () async {
      await launcher.stop('shop', db);
      // 컨테이너를 지우면 이름 없는 볼륨(DB 데이터)을 다시 이어받지 못한다. 멈추기만 하면 다시 시작할 때 그대로 쓴다.
      expect(composeCall('stop').sublist(5), ['stop', 'mysql']);
      expect(docker.calls.where((c) => c.first == 'compose' && const ['rm', 'down'].contains(c[5])), isEmpty);
    });

    test('services 를 비운 항목은 compose 파일의 서비스 목록을 읽어 그것만 멈춘다', () async {
      docker.stdout['config'] = 'mysql\nredis\n';
      await launcher.stop('shop', whole);
      expect(composeCall('stop').sublist(5), ['stop', 'mysql', 'redis']);
    });

    String psRows(Map<String, String> states) =>
        [for (final MapEntry(:key, :value) in states.entries) '{"Service":"$key","Name":"popoling-shop-$key-1","State":"$value"}'].join('\n');

    test('상태에는 떠 있는 컨테이너만 담는다: 멈춘 컨테이너는 남아 있어도 없는 것으로 본다', () async {
      docker.stdout['ps'] = psRows({'mysql': 'exited', 'redis': 'created', 'web': 'dead'});
      expect(((await launcher.status('shop', whole)) as ComposeStatus).containers, isEmpty);
    });

    test('상태에는 실행 중·재시작 중·일시 정지 컨테이너를 담는다', () async {
      docker.stdout['ps'] = psRows({'mysql': 'running', 'redis': 'restarting', 'web': 'paused', 'old': 'exited'});
      final status = (await launcher.status('shop', whole)) as ComposeStatus;
      expect(status.containers.map((c) => c.service), ['mysql', 'redis', 'web']);
    });

    test('시작한 직후 돌려주는 상태도 떠 있는 컨테이너만 담는다', () async {
      docker.stdout['ps'] = psRows({'mysql': 'running', 'old': 'exited'});
      final status = (await launcher.start('shop', db)) as ComposeStatus;
      expect(status.containers.map((c) => c.service), ['mysql']);
    });

    test('needsBuild: build 서비스 이미지가 없으면 true, 있으면 false', () async {
      docker.stdout['config'] = '{"services":{"backend":{"build":{"context":"./backend"}}}}';
      docker.failOn['image'] = 'Error: No such image: popoling-shop-backend';
      expect(await launcher.needsBuild('shop', backend), isTrue);
      expect(composeCall('config').sublist(5), ['config', '--format', 'json']);
      expect(docker.calls.last, ['image', 'inspect', 'popoling-shop-backend']);
      docker.failOn.remove('image');
      expect(await launcher.needsBuild('shop', backend), isFalse);
    });

    test('needsBuild: 받기만 하는 서비스는 inspect 를 부르지 않고 false', () async {
      docker.stdout['config'] = '{"services":{"mysql":{"image":"mysql:8"}}}';
      expect(await launcher.needsBuild('shop', db), isFalse);
      expect(docker.calls.where((c) => c.first == 'image'), isEmpty);
    });

    test('needsBuild: services 를 비운 항목은 파일 전체에서 build 서비스를 본다', () async {
      docker.stdout['config'] = '{"services":{"mysql":{"image":"mysql:8"},"backend":{"build":{"context":"./backend"}}}}';
      docker.failOn['image'] = 'No such image';
      expect(await launcher.needsBuild('shop', whole), isTrue);
      expect(docker.calls.where((c) => c.first == 'image').single, ['image', 'inspect', 'popoling-shop-backend']);
    });

    test('needsBuild: config 출력을 읽지 못하면 PopolingException(FormatException 이 새지 않는다)', () async {
      docker.stdout['config'] = 'not json';
      await expectLater(launcher.needsBuild('shop', backend), throwsA(isA<PopolingException>()));
    });

    test('needsBuild: Docker 가 꺼져 있으면 DockerNotRunningException', () async {
      docker.daemon = false;
      await expectLater(launcher.needsBuild('shop', backend), throwsA(isA<DockerNotRunningException>()));
    });

    test('rebuildAndStart 는 up -d --build 와 이 항목의 서비스만', () async {
      await launcher.rebuildAndStart('shop', db);
      expect(composeCall('up').sublist(5), ['up', '-d', '--build', 'mysql']);
    });

    test('빌드가 깨지면 ImageBuildException, 오류 줄만 담는다', () async {
      docker.failOn['up'] = '#5 [backend 4/6] RUN ./gradlew build\n'
          'ERROR [backend 4/6] RUN ./gradlew build\n'
          'failed to solve: process "/bin/sh -c ./gradlew build" did not complete successfully: exit code: 1';
      await expectLater(
          launcher.start('shop', db),
          throwsA(isA<ImageBuildException>().having((e) => e.errorLines, 'errorLines', [
            'ERROR [backend 4/6] RUN ./gradlew build',
            'failed to solve: process "/bin/sh -c ./gradlew build" did not complete successfully: exit code: 1',
          ])));
    });

    test('다시 빌드에서 깨져도 ImageBuildException', () async {
      docker.failOn['up'] = 'failed to solve: dockerfile parse error on line 3';
      await expectLater(launcher.rebuildAndStart('shop', db), throwsA(isA<ImageBuildException>()));
    });

    test('이미지를 못 받으면 ImagePullException', () async {
      docker.failOn['up'] = 'Error response from daemon: pull access denied for nope/x, repository does not exist';
      await expectLater(launcher.start('shop', db), throwsA(isA<ImagePullException>()));
    });

    test('그 밖의 실패는 일반 ComposeCommandException(하위 타입 아님)', () async {
      docker.failOn['up'] = 'yaml: line 3: mapping values are not allowed here';
      await expectLater(
          launcher.start('shop', db),
          throwsA(predicate((e) => e is ComposeCommandException && e is! ImageBuildException && e is! ImagePullException)));
    });

    test('멈출 때 실패는 문구가 비슷해도 나누지 않는다', () async {
      docker.failOn['stop'] = 'failed to solve: something';
      await expectLater(launcher.stop('shop', db), throwsA(predicate((e) => e is ComposeCommandException && e is! ImageBuildException)));
    });

    test('빌드 오류 줄의 .env 값은 가린다', () async {
      final dir = await Directory.systemTemp.createTemp('popoling-build-');
      addTearDown(() => dir.delete(recursive: true));
      File('${dir.path}${Platform.pathSeparator}.env').writeAsStringSync('SECRET=hunter22\n');
      repo.addFolder(dir.path, config: const ProjectConfig(services: [db]));
      final id = (await repo.addProject(dir.path)).id;
      docker.failOn['up'] = 'ERROR [api 3/5] RUN echo hunter22';
      await expectLater(
          launcher.start(id, db),
          throwsA(isA<ImageBuildException>()
              .having((e) => e.errorLines, 'errorLines', ['ERROR [api 3/5] RUN echo ****'])
              .having((e) => e.output, 'output', isNot(contains('hunter22')))));
    });

    test('compose 파일이 프로젝트 폴더 밖이면 거절하고 docker 를 부르지 않는다', () async {
      const escape = ComposeService(id: 'x', file: '../other/docker-compose.yml');
      await expectLater(launcher.start('shop', escape), throwsA(isA<PopolingException>()));
      expect(docker.calls.where((c) => c.contains('up')), isEmpty);
    });

    test('compose 명령이 실패하면 ComposeCommandException, 출력은 남긴다', () async {
      docker.failOn['up'] = 'no such image: mysql:99';
      await expectLater(
        launcher.start('shop', db),
        throwsA(isA<ComposeCommandException>()
            .having((e) => e.exitCode, 'exitCode', 1)
            .having((e) => e.output, 'output', contains('no such image'))),
      );
    });

    test('Docker 가 꺼져 있으면 compose 명령 전에 DockerNotRunningException', () async {
      docker.daemon = false;
      await expectLater(launcher.start('shop', db), throwsA(isA<DockerNotRunningException>()));
      expect(docker.calls.where((c) => c.first == 'compose'), isEmpty);
    });

    test('포트 주인은 popoling- 프로젝트의 컨테이너만 보고, 서비스 이름으로 항목을 찾는다', () async {
      docker.stdout['ps'] = 'shop\tmysql\t0.0.0.0:3306->3306/tcp\n'
          'popoling-shop\tmysql\t0.0.0.0:3306->3306/tcp, [::]:3306->3306/tcp\n'
          'popoling-shop\tredis\t0.0.0.0:6379->6379/tcp\n';
      expect(await launcher.composeOwnerOf(3306), const ItemRef(projectId: 'shop', serviceId: 'db'));
      expect(await launcher.composeOwnerOf(6379), const ItemRef(projectId: 'shop', serviceId: 'all'));
      expect(await launcher.composeOwnerOf(8080), isNull);
    });
  });

  group('출력 읽기', () {
    const row = '{"Service":"mysql","Name":"popoling-shop-mysql-1","State":"running","Health":"healthy",'
        '"ExitCode":0,"Publishers":[{"PublishedPort":3306},{"PublishedPort":3306},{"PublishedPort":0}]}';

    test('ps json 은 한 줄에 하나 형식과 배열 형식을 모두 읽는다', () {
      for (final out in ['$row\n$row\n', '[$row]']) {
        final c = parseComposePs(out).first;
        expect((c.service, c.state, c.health, c.exitCode), ('mysql', ContainerState.running, ContainerHealth.healthy, null));
        expect(c.ports, [3306]);
      }
      expect(parseComposePs(''), isEmpty);
    });

    test('buildImages 는 build 있는 서비스만, image 가 있으면 그 이름, 없으면 <프로젝트>-<서비스>', () {
      const json = '{"services":{"db":{"image":"mysql:8"},'
          '"backend":{"build":{"context":"./backend"}},'
          '"web":{"build":{"context":"./web"},"image":"my/web:dev"}}}';
      expect(buildImages(json, 'popoling-shop', const []), {'backend': 'popoling-shop-backend', 'web': 'my/web:dev'});
      expect(buildImages(json, 'popoling-shop', const ['db']), isEmpty);
      expect(buildImages(json, 'popoling-shop', const ['backend']), {'backend': 'popoling-shop-backend'});
    });

    test('.env 값은 4글자 이상만 가린다', () {
      expect(maskSecrets('pw=hunter2 user=ab', ['hunter2', 'ab']), 'pw=**** user=ab');
    });
  });
}

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

/// 실제로 실행하지 않고 docker 인자를 기록한다. [stdout]·[failOn] 은 첫 compose 하위 명령(또는 `ps`)으로 찾는다.
class _RecordingDocker {
  final calls = <List<String>>[];
  final stdout = <String, String>{};
  final failOn = <String, String>{};
  var daemon = true;

  late final cli = DockerCli(run: (exe, args, {workingDirectory}) async {
    if (args.first == 'version') return ProcessResult(0, daemon ? 0 : 1, '', '');
    calls.add(args);
    final sub = args.first == 'compose' ? args[5] : args.first;
    final fail = failOn[sub];
    return ProcessResult(0, fail == null ? 0 : 1, stdout[sub] ?? '', fail ?? '');
  });
}
