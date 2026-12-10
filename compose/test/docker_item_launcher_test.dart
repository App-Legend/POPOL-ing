@Timeout(Duration(minutes: 5)) // 실제 Docker 테스트는 처음에 이미지를 받는다.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_compose/src/docker_cli.dart';
import 'package:popoling_compose/src/docker_item_launcher.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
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
      File('${folder.path}${Platform.pathSeparator}docker-compose.yml').writeAsStringSync('services:\n  r:\n    image: redis:alpine\n    volumes: ["/data"]\n');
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

  group('DockerItemLauncher 포트가 막혔다 풀린 뒤 데이터(실제 Docker, #257·#243)', () {
    late bool dockerRunning;
    setUpAll(() async => dockerRunning = await DockerCli().daemonRunning());

    test('다른 컨테이너가 포트를 잡아 시작이 거듭 실패해도, 포트를 비우고 켜면 데이터가 남아 있다', () async {
      if (!dockerRunning) return markTestSkipped('Docker 가 꺼져 있는 환경');
      final folder = await Directory.systemTemp.createTemp('popoling-port-data');
      final port = await _freePort();
      final file = '${folder.path}${Platform.pathSeparator}docker-compose.yml';
      // redis:alpine 은 이미지에 볼륨이 없어 직접 적는다(postgres·mysql 처럼 이름 없는 볼륨을 갖게).
      File(file).writeAsStringSync('services:\n  r:\n    image: redis:alpine\n    volumes: ["/data"]\n    ports: ["$port:6379"]\n');
      const item = ComposeService(id: 'r', file: './docker-compose.yml', services: ['r']);
      final repo = FakeProjectRepository(existingFolders: [folder.path])..addFolder(folder.path, config: const ProjectConfig(services: [item]));
      final project = await repo.addProject(folder.path);
      final launcher = DockerItemLauncher(projects: () => repo, http: () => FakeHttpProbe(), ports: () => FakePortProbe());
      final compose = ['compose', '-p', 'popoling-${project.id}', '-f', file];
      final blocker = 'popoling-test-blocker-$port';
      addTearDown(() async {
        // 이 테스트가 만든 컨테이너·볼륨만 지운다
        await Process.run('docker', ['rm', '--force', '-v', blocker]);
        await Process.run('docker', [...compose, 'down', '-v']);
        await folder.delete(recursive: true);
      });

      await launcher.start(project.id, item);
      await Process.run('docker', [...compose, 'exec', '-T', 'r', 'sh', '-c', 'echo hello > /data/mine.txt']);
      await launcher.stop(project.id, item);
      final run = await Process.run('docker', ['run', '-d', '--name', blocker, '-p', '$port:80', 'nginx:alpine']);
      expect(run.exitCode, 0, reason: '${run.stderr}');

      // 첫 번째는 Docker 가 오류를 내고, 두 번째는 오류 없이 포트만 안 열린 채 켜질 수 있다(#243). 둘 다 실패로 알려야 한다.
      for (var i = 0; i < 2; i++) {
        await expectLater(launcher.start(project.id, item), throwsA(isA<ComposeCommandException>()));
      }
      await Process.run('docker', ['rm', '--force', '-v', blocker]);

      final status = (await launcher.start(project.id, item)) as ComposeStatus;
      expect(status.containers.single.ports, [port]);
      final read = await Process.run('docker', [...compose, 'exec', '-T', 'r', 'cat', '/data/mine.txt']);
      expect('${read.stdout}'.trim(), 'hello');
    });
  });

  group('DockerItemLauncher 밖에서 켠 컨테이너(실제 Docker, #265)', () {
    late bool dockerRunning;
    setUpAll(() async => dockerRunning = await DockerCli().daemonRunning());

    test('터미널처럼 켠 compose 를 알아보고, 시작·중지해도 그대로 둔다', () async {
      if (!dockerRunning) return markTestSkipped('Docker 가 꺼져 있는 환경');
      final folder = await Directory.systemTemp.createTemp('popoling-밖에서-outside');
      final port = await _freePort();
      final file = '${folder.path}${Platform.pathSeparator}docker-compose.yml';
      File(file).writeAsStringSync('services:\n  r:\n    image: redis:alpine\n    ports: ["$port:6379"]\n');
      const item = ComposeService(id: 'r', file: './docker-compose.yml', services: ['r']);
      final repo = FakeProjectRepository(existingFolders: [folder.path])..addFolder(folder.path, config: const ProjectConfig(services: [item]));
      final project = await repo.addProject(folder.path);
      final launcher = DockerItemLauncher(projects: () => repo, http: () => FakeHttpProbe(), ports: () => FakePortProbe());
      final outside = ['compose', '-p', 'outside-test-$port', '-f', file];
      addTearDown(() async {
        await Process.run('docker', [...outside, 'down', '-v']); // 이 테스트가 만든 컨테이너·볼륨만 지운다
        await folder.delete(recursive: true);
      });
      final up = await Process.run('docker', [...outside, 'up', '-d'], workingDirectory: folder.path);
      expect(up.exitCode, 0, reason: '${up.stderr}');

      final started = (await launcher.start(project.id, item)) as ComposeStatus;
      expect(started.containers, isEmpty);
      expect(started.outside.single.ports, [port]);
      expect(await launcher.logs(project.id, item, tail: 1).first, isNotEmpty);
      await launcher.stop(project.id, item);
      expect(((await launcher.status(project.id, item)) as ComposeStatus).outside, hasLength(1));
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

    // Windows 의 Docker 가 실제로 남긴 문구(컨테이너 ID 는 줄였다).
    const allocated = ' Container popoling-shop-mysql-1  Starting\n'
        'Error response from daemon: failed to set up container networking: driver failed programming external connectivity '
        'on endpoint popoling-shop-mysql-1 (7c1e): Bind for 0.0.0.0:5432 failed: port is already allocated';

    Future<String> startMessage() async {
      try {
        await launcher.start('shop', db);
      } on ComposeCommandException catch (e) {
        return e.message;
      }
      fail('시작이 실패해야 해요');
    }

    test('포트를 다른 컨테이너가 쓰면 포트 번호와 컨테이너 이름을 알려 주고, 끄지 않는다', () async {
      docker.failOn['up'] = allocated;
      docker.stdout['ps'] = 'hur-postgres_db-1\thur\n';
      expect(await startMessage(),
          "5432 포트를 Docker 컨테이너 'hur-postgres_db-1'에서 쓰고 있어 시작하지 못했어요. 그 컨테이너를 끄거나 compose 파일의 포트를 바꾼 뒤 다시 시작해 주세요.");
      final lookup = docker.calls.last;
      expect(lookup.take(3), ['ps', '--filter', 'publish=5432']);
      expect(docker.calls.where((c) => c.any(const ['stop', 'kill', 'rm', 'down'].contains)), isEmpty);
    });

    test('포트를 포폴링의 다른 프로젝트가 쓰면 그 프로젝트에서 중지하라고 알려 준다', () async {
      docker.failOn['up'] = allocated;
      docker.stdout['ps'] = 'popoling-blog-db-1\tpopoling-blog\n';
      expect(await startMessage(),
          "5432 포트를 포폴링의 다른 프로젝트 'blog'에서 쓰고 있어 시작하지 못했어요. 그 프로젝트에서 중지한 뒤 다시 시작해 주세요.");
    });

    test('포트를 이 프로젝트의 컨테이너가 쓰면 포트가 겹치는지 보라고 알려 준다', () async {
      docker.failOn['up'] = allocated;
      docker.stdout['ps'] = 'popoling-shop-old-1\tpopoling-shop\n';
      expect(await startMessage(),
          "5432 포트를 이 프로젝트의 컨테이너 'popoling-shop-old-1'에서 쓰고 있어 시작하지 못했어요. compose 파일에서 포트가 겹치지 않는지 확인해 주세요.");
    });

    const unknownHolder = '5432 포트가 이미 쓰이고 있어 시작하지 못했어요. 그 포트를 쓰는 프로그램을 끄거나 compose 파일의 포트를 바꾼 뒤 다시 시작해 주세요.';

    test('포트를 쓰는 컨테이너가 안 보이면 누구라고 단정하지 않는다', () async {
      docker.failOn['up'] = allocated;
      expect(await startMessage(), unknownHolder);
    });

    test('누가 쓰는지 조회가 실패해도 포트 충돌 안내는 남는다', () async {
      docker.failOn['up'] = allocated;
      docker.failOn['ps'] = 'error during connect';
      expect(await startMessage(), unknownHolder);
    });

    test('모르는 실패는 Docker 가 보낸 오류 한 줄을 덧붙인다', () async {
      docker.failOn['up'] = ' Network popoling-shop_default  Creating\nError response from daemon: network xxx not found\n';
      expect(await startMessage(), 'Compose 를 시작하지 못했어요 (종료 코드 1).\nDocker: Error response from daemon: network xxx not found');
    });

    test('덧붙인 오류 줄은 .env 값을 가리고, 길면 자른다', () async {
      final dir = await Directory.systemTemp.createTemp('popoling-err-');
      addTearDown(() => dir.delete(recursive: true));
      File('${dir.path}${Platform.pathSeparator}.env').writeAsStringSync('SECRET=hunter22\n');
      repo.addFolder(dir.path, config: const ProjectConfig(services: [db]));
      final id = (await repo.addProject(dir.path)).id;
      docker.failOn['up'] = 'Error response from daemon: bad value hunter22 ${'x' * 400}';
      await expectLater(
          launcher.start(id, db),
          throwsA(isA<ComposeCommandException>().having(
              (e) => e.message, 'message', allOf(contains('bad value ****'), isNot(contains('hunter22')), endsWith('…'), hasLength(lessThan(260))))));
    });

    test('compose 설정 오류는 출력에 값이 찍혀 있어 원문을 붙이지 않는다', () async {
      // `docker compose` 가 실제로 내는 모양: 마지막 줄이 문제의 값 그대로다.
      docker.failOn['up'] = 'invalid interpolation format for services.web.environment.PASSWORD.\n'
          'You may need to escape any \$ with another \$.\n'
          'FAKEpw\${oops';
      expect(await startMessage(), 'Compose 를 시작하지 못했어요 (종료 코드 1).\ncompose 파일 설정을 확인해 주세요.');
    });

    test('덧붙인 오류 줄의 주소에 든 아이디·비밀번호는 가린다', () async {
      docker.failOn['up'] = 'Error response from daemon: Get "https://bob:FAKEpw@registry.example.com/v2/": EOF';
      expect(await startMessage(), endsWith('Docker: Error response from daemon: Get "https://****@registry.example.com/v2/": EOF'));
    });

    // #256: 가릴 `.env` 값은 Docker 가 실제로 읽는 파일에서 가져온다. compose 파일이 하위 폴더에 있으면
    // 그 폴더의 `.env` 를, 서비스에 `env_file:` 이 있으면 그 파일을 읽는다(프로젝트 맨 위 `.env` 만 보면 놓친다).
    const sub = ComposeService(id: 'db', file: './docker/docker-compose.yml', services: ['mysql']);
    final sep = Platform.pathSeparator;

    Future<({String id, Directory dir})> secretProject(Map<String, String> files, {ComposeService item = sub}) async {
      final dir = await Directory.systemTemp.createTemp('popoling-secret-');
      addTearDown(() => dir.delete(recursive: true));
      for (final MapEntry(:key, :value) in files.entries) {
        File('${dir.path}$sep$key')
          ..createSync(recursive: true)
          ..writeAsStringSync(value);
      }
      repo.addFolder(dir.path, config: ProjectConfig(services: [item]));
      return (id: (await repo.addProject(dir.path)).id, dir: dir);
    }

    String envFileConfig(List<String> paths) => jsonEncode({
          'services': {
            'mysql': {
              'env_file': [for (final p in paths) {'path': p}],
            },
          },
        });

    test('compose 파일 폴더의 .env 값도 시작 실패 안내에서 가린다', () async {
      final p = await secretProject({'docker/.env': 'DB_PASSWORD=hunter22\n'});
      docker.failOn['up'] = 'Error response from daemon: bad value hunter22';
      await expectLater(
          launcher.start(p.id, sub),
          throwsA(isA<ComposeCommandException>().having((e) => e.message, 'message', allOf(contains('bad value ****'), isNot(contains('hunter22'))))));
    });

    test('compose 파일 폴더의 .env 값은 이미지 빌드 오류 줄에서도 가린다', () async {
      final p = await secretProject({'docker/.env': 'DB_PASSWORD=hunter22\n'});
      docker.failOn['up'] = 'ERROR [api 3/5] RUN echo hunter22';
      await expectLater(
          launcher.start(p.id, sub),
          throwsA(isA<ImageBuildException>()
              .having((e) => e.errorLines, 'errorLines', ['ERROR [api 3/5] RUN echo ****'])
              .having((e) => e.output, 'output', isNot(contains('hunter22')))));
    });

    test('서비스의 env_file 값도 가린다', () async {
      final p = await secretProject({'api/.env': 'API_TOKEN=tok-abc-123456\n'});
      docker.stdout['config'] = envFileConfig(['${p.dir.path}${sep}api$sep.env']);
      docker.failOn['up'] = 'Error response from daemon: denied tok-abc-123456';
      await expectLater(
          launcher.start(p.id, sub),
          throwsA(isA<ComposeCommandException>().having((e) => e.message, 'message', allOf(contains('denied ****'), isNot(contains('tok-abc-123456'))))));
    });

    test('프로젝트 폴더 밖을 가리키는 env_file 은 읽지 않는다', () async {
      final outside = await Directory.systemTemp.createTemp('popoling-outside-');
      addTearDown(() => outside.delete(recursive: true));
      File('${outside.path}$sep.env').writeAsStringSync('OTHER_APP_KEY=outside-value-99\n');
      final p = await secretProject(const {});
      docker.stdout['config'] = envFileConfig(['${outside.path}$sep.env']);
      docker.failOn['up'] = 'Error response from daemon: leaked outside-value-99';
      await expectLater(
          launcher.start(p.id, sub),
          throwsA(isA<ComposeCommandException>().having((e) => e.message, 'message', contains('outside-value-99'))));
    });

    test('env_file 을 알아내지 못해도(config 실패) 맨 위 .env 와 compose 폴더 .env 는 가린다', () async {
      final p = await secretProject({'.env': 'ROOT_SECRET=rootpw-77\n', 'docker/.env': 'DB_PASSWORD=hunter22\n'});
      docker.failOn['config'] = 'invalid compose file';
      docker.failOn['up'] = 'Error response from daemon: rootpw-77 and hunter22';
      await expectLater(
          launcher.start(p.id, sub),
          throwsA(isA<ComposeCommandException>().having((e) => e.message, 'message', allOf(contains('**** and ****'), isNot(contains('hunter22'))))));
    });

    test('시작이 잘 되면 env_file 을 알아내려고 compose 설정을 더 읽지 않는다', () async {
      final p = await secretProject({'docker/.env': 'DB_PASSWORD=hunter22\n'});
      await launcher.start(p.id, sub);
      // 볼륨 이름을 터미널과 맞추려고 읽는 한 번(volume_override)만 있고, env_file 용으로 더 읽지 않는다
      expect(docker.calls.where((c) => c.contains('--no-env-resolution')), hasLength(1));
    });

    test('로그 줄의 .env 값도 가린다(compose 폴더 .env 와 env_file)', () async {
      final p = await secretProject({'docker/.env': 'DB_PASSWORD=hunter22\n', 'api/.env': 'API_TOKEN=tok-abc-123456\n'});
      docker.stdout['config'] = envFileConfig(['${p.dir.path}${sep}api$sep.env']);
      docker.logOutput = 'login hunter22\ntoken tok-abc-123456\nplain line\n';
      expect(await launcher.logs(p.id, sub).toList(), ['login ****', 'token ****', 'plain line']);
    });

    // 시작 뒤 포트 확인: compose 설정이 열라고 한 포트와 `docker compose ps` 가 알려 주는 실제로 연 포트를 견준다.
    String config(Map<String, ({List<int> ports, List<String> dependsOn})> services) => '{"services":{${[
          for (final MapEntry(:key, :value) in services.entries)
            '"$key":{${[
              if (value.ports.isNotEmpty)
                '"ports":[${[for (final p in value.ports) '{"target":80,"published":"$p","protocol":"tcp"}'].join(',')}]',
              if (value.dependsOn.isNotEmpty) '"depends_on":{${[for (final d in value.dependsOn) '"$d":{"condition":"service_started"}'].join(',')}}',
            ].join(',')}}',
        ].join(',')}}}';
    String psRow(String service, {String state = 'running', List<int> open = const []}) =>
        '{"Service":"$service","Name":"popoling-shop-$service-1","State":"$state","Health":"","ExitCode":0,"Publishers":'
        '[${[for (final p in open) '{"URL":"0.0.0.0","TargetPort":80,"PublishedPort":$p,"Protocol":"tcp"}', '{"URL":"","TargetPort":81,"PublishedPort":0,"Protocol":"tcp"}'].join(',')}]}';
    const mysqlWants = {'mysql': (ports: [3306], dependsOn: <String>[])};
    const portClosed = "mysql 서비스가 3306 포트를 열지 못했어요.";

    List<List<String>> composeCalls(Set<String> subs) =>
        [for (final c in docker.calls) if (c.length > 5 && c[0] == 'compose' && subs.contains(c[5])) c.sublist(5)];
    List<List<String>> removed() => composeCalls({'rm', 'down'});
    const recreate = ['up', '-d', '--force-recreate', '--no-deps', 'mysql'];
    const kept = '(컨테이너는 멈춰 뒀어요. 데이터는 남아 있어요.)';

    test('열라고 한 포트가 안 열렸으면 한 번 새로 만들어 보고, 그래도 안 열리면 멈추기만 하고 지우지 않는다', () async {
      docker.stdout['config'] = config(mysqlWants);
      docker.stdout['compose:ps'] = psRow('mysql');
      docker.stdout['ps'] = 'hur-postgres_db-1\thur\n';
      expect(
          await startMessage(),
          "$portClosed 그 포트를 Docker 컨테이너 'hur-postgres_db-1'에서 쓰고 있어요. "
          '그 컨테이너를 끄거나 compose 파일의 포트를 바꿔 포트를 비운 뒤 다시 시작해 주세요. $kept');
      // 컨테이너를 지우면 이름 없는 볼륨(DB 데이터)을 이어받지 못한다(#257). 새로 만들 때 볼륨을 새로 하는 -V 도 쓰지 않는다.
      expect(composeCalls({'up', 'stop'}), [['up', '-d', 'mysql'], recreate, ['stop', 'mysql']]);
      expect(removed(), isEmpty);
    });

    test('새로 만들어 포트가 열리면 성공하고 멈추지 않는다', () async {
      docker.stdout['config'] = config(mysqlWants);
      docker.stdout['compose:ps'] = psRow('mysql');
      docker.onCall = (args) {
        if (args.contains('--force-recreate')) docker.stdout['compose:ps'] = psRow('mysql', open: [3306]);
      };
      await launcher.start('shop', db);
      expect(composeCalls({'up', 'stop'}), [['up', '-d', 'mysql'], recreate]);
    });

    test('새로 만들기가 실패해도 성공으로 보지 않고 멈춘 뒤 안내한다', () async {
      docker.stdout['config'] = config(mysqlWants);
      docker.stdout['compose:ps'] = psRow('mysql');
      docker.onCall = (args) {
        if (args.contains('--force-recreate')) {
          docker.failOn['up'] = allocated;
          docker.stdout['compose:ps'] = psRow('mysql', state: 'created');
        }
      };
      expect(await startMessage(), startsWith(portClosed));
      expect(composeCalls({'stop'}), [['stop', 'mysql']]);
    });

    test('쓰는 쪽을 모르면 누구라고 단정하지 않는다', () async {
      docker.stdout['config'] = config(mysqlWants);
      docker.stdout['compose:ps'] = psRow('mysql');
      expect(
          await startMessage(),
          "$portClosed 그 포트를 쓰는 프로그램을 끄거나 compose 파일의 포트를 바꿔 포트를 비운 뒤 다시 시작해 주세요. $kept");
    });

    test('포트가 열렸으면 그대로 성공하고 아무것도 지우지 않는다', () async {
      docker.stdout['config'] = config(mysqlWants);
      docker.stdout['compose:ps'] = psRow('mysql', open: [3306]);
      await launcher.start('shop', db);
      expect(removed(), isEmpty);
    });

    test('함께 켜진 의존 서비스의 포트가 안 열려도 알린다(backend 를 켰는데 DB 가 문제)', () async {
      docker.stdout['config'] = config({
        'backend': (ports: <int>[], dependsOn: ['mysql']),
        'mysql': (ports: [3306], dependsOn: <String>[]),
      });
      docker.stdout['compose:ps'] = '${psRow('backend', open: [])}\n${psRow('mysql')}';
      await expectLater(launcher.start('shop', backend), throwsA(isA<ComposeCommandException>().having((e) => e.message, 'message', startsWith(portClosed))));
      expect(composeCalls({'stop'}), [['stop', 'mysql']]);
    });

    test('이 항목과 상관없는 서비스, 실행 중이 아닌 컨테이너는 보지 않는다', () async {
      docker.stdout['config'] = config({
        'backend': (ports: <int>[], dependsOn: <String>[]),
        'mysql': (ports: [3306], dependsOn: <String>[]),
        'redis': (ports: [6379], dependsOn: <String>[]),
      });
      // mysql 은 backend 와 상관없고, redis 는 멈춰 있다
      docker.stdout['compose:ps'] = '${psRow('mysql')}\n${psRow('redis', state: 'exited')}';
      await launcher.start('shop', backend);
      expect(removed(), isEmpty);
    });

    test('다시 빌드하고 시작해도 같은 확인을 한다', () async {
      docker.stdout['config'] = config(mysqlWants);
      docker.stdout['compose:ps'] = psRow('mysql');
      await expectLater(launcher.rebuildAndStart('shop', db), throwsA(isA<ComposeCommandException>()));
    });

    test('확인하지 못하면(설정·상태를 못 읽음) 시작을 실패로 만들지 않는다', () async {
      docker.failOn['config'] = 'boom';
      await launcher.start('shop', db);
      docker.failOn.remove('config');
      docker.stdout['config'] = 'not json';
      await launcher.start('shop', db);
      expect(removed(), isEmpty);
    });

    test('컨테이너를 멈추지 못해도 실패 안내는 나간다', () async {
      docker.stdout['config'] = config(mysqlWants);
      docker.stdout['compose:ps'] = psRow('mysql');
      docker.failOn['stop'] = 'cannot stop';
      expect(await startMessage(), startsWith(portClosed));
    });

    test('Docker 가 아무 말 없이 실패하면 일반 문구만', () async {
      docker.failOn['up'] = '';
      expect(await startMessage(), 'Compose 를 시작하지 못했어요 (종료 코드 1).');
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

    test('첫 후보의 프로젝트를 못 읽어도 다음 후보를 본다', () async {
      docker.stdout['ps'] = 'popoling-gone\tmysql\t0.0.0.0:3306->3306/tcp\n'
          'popoling-shop\tmysql\t0.0.0.0:3306->3306/tcp\n';
      expect(await launcher.composeOwnerOf(3306), const ItemRef(projectId: 'shop', serviceId: 'db'));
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

    test('busyPort: 이미 쓰이는 포트 오류에서만 번호를 꺼낸다', () {
      expect(busyPort('Bind for 0.0.0.0:5432 failed: port is already allocated'), 5432);
      expect(busyPort('Bind for [::]:80 failed: port is already allocated'), 80);
      expect(
          busyPort('ports are not available: exposing port TCP 0.0.0.0:5000 -> 0.0.0.0:0: listen tcp 0.0.0.0:5000: bind: address already in use'),
          5000);
      expect(
          busyPort('ports are not available: exposing port TCP 0.0.0.0:80 -> 127.0.0.1:0: listen tcp4 0.0.0.0:80: bind: '
              'Only one usage of each socket address (protocol/network address/port) is normally permitted.'),
          80);
      // Windows 가 예약한 포트는 누가 쓰는 것이 아니다.
      expect(
          busyPort('ports are not available: exposing port TCP 0.0.0.0:50000 -> 127.0.0.1:0: listen tcp4 0.0.0.0:50000: bind: '
              'An attempt was made to access a socket in a way forbidden by its access permissions.'),
          isNull);
      expect(busyPort('yaml: line 3: mapping values are not allowed here'), isNull);
    });

    test('envFilePaths: 서비스들의 env_file 경로를 모은다(글자·path 모양 모두, 읽지 못하면 빈 목록)', () {
      const json = '{"services":{"a":{"env_file":[{"path":"/p/api/.env"},{"path":"/p/x.env","required":false}]},'
          '"b":{"env_file":["/p/old.env"]},"c":{"image":"nginx"}}}';
      expect(envFilePaths(json), unorderedEquals(['/p/api/.env', '/p/x.env', '/p/old.env']));
      expect(envFilePaths('{"services":{"a":{"image":"nginx"}}}'), isEmpty);
      expect(envFilePaths('not json'), isEmpty);
    });

    test('wantedHostPorts: 정해진 PC 포트만 서비스별로 꺼낸다(PC 포트를 Docker 가 고르는 것은 뺀다)', () {
      const json = '{"services":{"a":{"ports":[{"target":80,"published":"5432"},{"target":80,"host_ip":"127.0.0.1","published":"8081"},'
          '{"target":80}]},"b":{}}}';
      expect(wantedHostPorts(json), {'a': {5432, 8081}});
      expect(wantedHostPorts('not json'), isEmpty);
      expect(wantedHostPorts(''), isEmpty);
    });

    test('withDependencies: 이 서비스들과 그것이 기다리는 서비스, 비우면 전부', () {
      const json = '{"services":{"web":{"depends_on":{"api":{}}},"api":{"depends_on":{"db":{}}},"db":{},"other":{}}}';
      expect(withDependencies(json, ['web']), {'web', 'api', 'db'});
      expect(withDependencies(json, ['db']), {'db'});
      expect(withDependencies(json, const []), {'web', 'api', 'db', 'other'});
      expect(withDependencies('not json', ['web']), {'web'});
    });

    test('.env 값은 4글자 이상만 가린다', () {
      expect(maskSecrets('pw=hunter2 user=ab', ['hunter2', 'ab']), 'pw=**** user=ab');
    });
  });
  group('DockerItemLauncher 밖에서 켠 컨테이너(#265)', () {
    late _RecordingDocker docker;
    late DockerItemLauncher launcher;
    late String file;
    const db = ComposeService(id: 'db', file: './docker-compose.yml', services: ['db']);
    const backend = ComposeService(id: 'backend', file: './docker-compose.yml', services: ['backend']);
    const config = '{"services":{"db":{"ports":[{"published":"5432"}]},'
        '"backend":{"depends_on":{"db":{}},"ports":[{"published":"8080"}]}}}';

    setUp(() async {
      final folder = await Directory.systemTemp.createTemp('popoling-outside');
      addTearDown(() => folder.delete(recursive: true));
      file = '${folder.path}${Platform.pathSeparator}docker-compose.yml';
      File(file).writeAsStringSync('services: {}');
      docker = _RecordingDocker()..stdout['compose:config'] = config;
      final repo = FakeProjectRepository(existingFolders: [folder.path])
        ..addFolder(folder.path, config: const ProjectConfig(services: [db, backend]));
      final project = await repo.addProject(folder.path);
      expect(project.id, isNotEmpty);
      launcher = DockerItemLauncher(
          projects: () => _OneProject(repo, project.id), http: () => FakeHttpProbe(), ports: () => FakePortProbe(), docker: docker.cli);
    });

    String row(String service, {String project = 'shop', String? files, String ports = '', String status = 'Up 1 minute'}) =>
        '$project\t$service\t${files ?? file}\t$ports\t$project-$service-1\trunning\t$status';
    const dbPorts = '0.0.0.0:5432->5432/tcp, [::]:5432->5432/tcp';
    bool upCalled() => docker.calls.any((c) => c.first == 'compose' && c[5] == 'up');

    test('같은 파일의 같은 서비스가 포트를 열고 있으면 새로 띄우지 않고 outside 로 알린다', () async {
      docker.stdout['ps'] = row('db', ports: dbPorts, status: 'Up 1 minute (healthy)');
      docker.stdout['compose:ps'] = '';
      final status = (await launcher.start('any', db)) as ComposeStatus;
      expect(status.containers, isEmpty);
      expect(status.outside.single.name, 'shop-db-1');
      expect(status.outside.single.health, ContainerHealth.healthy);
      expect(status.outsideHealthy, isTrue);
      expect(upCalled(), isFalse);
      expect(((await launcher.status('any', db)) as ComposeStatus).outside, hasLength(1));
      expect(await launcher.needsBuild('any', db), isFalse);
    });

    test('다른 compose 파일·다른 포트·포폴링이 띄운 것은 밖에서 켠 것으로 보지 않는다', () async {
      docker.stdout['compose:ps'] = '';
      for (final other in [
        row('db', files: '$file.other', ports: dbPorts),
        row('db', ports: '0.0.0.0:15432->5432/tcp'),
        row('db', project: 'popoling-other', ports: dbPorts),
      ]) {
        docker.stdout['ps'] = other;
        expect(((await launcher.status('any', db)) as ComposeStatus).outside, isEmpty, reason: other);
      }
    });

    test('config_files 에 여러 파일이 있어도 우리 파일이 들어 있으면 인정한다', () async {
      docker.stdout['ps'] = row('db', files: '$file,$file.override', ports: dbPorts);
      docker.stdout['compose:ps'] = '';
      expect(((await launcher.status('any', db)) as ComposeStatus).outside, hasLength(1));
    });

    test('필요한 db 만 밖에서 켜져 있으면 띄우지 않고 할 일을 알려 준다', () async {
      docker.stdout['ps'] = row('db', ports: dbPorts);
      docker.stdout['compose:ps'] = '';
      for (final start in [() => launcher.start('any', backend), () => launcher.rebuildAndStart('any', backend)]) {
        await expectLater(start(),
            throwsA(isA<ComposeCommandException>().having((e) => e.message, 'message', allOf(contains('db'), contains('backend')))));
      }
      expect(upCalled(), isFalse);
    });

    test('밖에서 켠 항목은 다시 빌드하지 않고 끄고 오라고 알려 준다', () async {
      docker.stdout['ps'] = row('db', ports: dbPorts);
      docker.stdout['compose:ps'] = '';
      await expectLater(launcher.rebuildAndStart('any', db), throwsA(isA<ComposeCommandException>()));
      expect(upCalled(), isFalse);
    });

    test('로그는 그 컨테이너의 docker logs 만 읽는다', () async {
      docker.stdout['ps'] = row('db', ports: dbPorts);
      docker.stdout['compose:ps'] = '';
      await launcher.logs('any', db, tail: 5).toList();
      expect(docker.started.single, ['logs', '--follow', '--tail', '5', 'shop-db-1']);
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
  void Function(List<String> args)? onCall;

  final started = <List<String>>[];

  /// `docker compose logs` 가 내보낼 출력.
  var logOutput = '';

  late final cli = DockerCli(run: (exe, args, {workingDirectory}) async {
    if (args.first == 'version') return ProcessResult(0, daemon ? 0 : 1, '', '');
    calls.add(args);
    onCall?.call(args);
    final sub = args.first == 'compose' ? args[5] : args.first;
    // `compose:ps` 처럼 적으면 `docker compose ps` 에만, `ps` 는 `docker ps` 와 `docker compose ps` 모두에 쓴다.
    String? pick(Map<String, String> m) => (args.first == 'compose' ? m['compose:$sub'] : null) ?? m[sub];
    final fail = pick(failOn);
    return ProcessResult(0, fail == null ? 0 : 1, pick(stdout) ?? '', fail ?? '');
  }, start: (exe, args, {workingDirectory}) async {
    calls.add(args);
    started.add(args);
    return _FakeProcess(logOutput);
  });
}

/// 등록된 프로젝트 하나를 어떤 id 로 물어도 돌려준다(임시 폴더 이름이 id 라서).
class _OneProject extends Fake implements ProjectRepository {
  _OneProject(this._repo, this._id);
  final FakeProjectRepository _repo;
  final String _id;
  @override
  Future<Project> getProject(String id) => _repo.getProject(_id);
}

/// `docker compose logs` 흉내. 출력 한 덩어리를 내보내고 끝난다.
class _FakeProcess implements Process {
  _FakeProcess(String output) : stdout = Stream.value(utf8.encode(output));

  @override
  final Stream<List<int>> stdout;

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
