import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_compose/src/docker_cli.dart';
import 'package:popoling_compose/src/docker_item_launcher.dart';
import 'package:popoling_compose/src/env_refs.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';

void main() {
  group('.env 읽기·바꾸기', () {
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('popoling-env-refs'));
    tearDown(() => folder.deleteSync(recursive: true));

    test('이름=값, 주석·따옴표·export', () {
      File('${folder.path}/.env').writeAsStringSync('# 주석\nAPI_TOKEN="abc 123"\nexport DB_HOST=db.example.com\nEMPTY=\n');
      expect(readEnvMap('${folder.path}/.env'), {'API_TOKEN': 'abc 123', 'DB_HOST': 'db.example.com', 'EMPTY': ''});
      expect(readEnvMap('${folder.path}/없음.env'), isEmpty);
    });

    test('값 뒤 주석과 닫는 따옴표 뒤 글은 값이 아니다(#192)', () {
      File('${folder.path}/.env').writeAsStringSync([
        'DB_PASSWORD=hunter22 # 로컬용',
        'API_KEY="a b" # 따옴표 뒤 주석',
        "NAME='x y'   # 홑따옴표",
        'export TOKEN=tok-123\t# 탭 주석',
        'HASH=abc#def',
        'QUOTED_HASH="p#q r"',
        '  SPACED = v1  ',
      ].join('\n'));
      expect(readEnvMap('${folder.path}/.env'), {
        'DB_PASSWORD': 'hunter22',
        'API_KEY': 'a b',
        'NAME': 'x y',
        'TOKEN': 'tok-123',
        'HASH': 'abc#def',
        'QUOTED_HASH': 'p#q r',
        'SPACED': 'v1',
      });
    });

    test('가릴 값 목록도 같은 규칙이고 빈 값은 뺀다(#192)', () {
      File('${folder.path}/.env').writeAsStringSync('A=hunter22 # x\nB="a b" # y\nC=\nD=  # 빈 값\n# E=skip\n');
      expect(readEnvValues('${folder.path}/.env'), unorderedEquals(['hunter22', 'a b']));
      expect(readEnvValues('${folder.path}/없음.env'), isEmpty);
    });

    test('주석이 붙은 비밀값은 로그에서 가려진다(#192)', () {
      File('${folder.path}/.env').writeAsStringSync('DB_PASSWORD=hunter22 # 로컬용\n');
      expect(maskSecrets('connect pw=hunter22 ok', readEnvValues('${folder.path}/.env')), 'connect pw=**** ok');
    });

    test('바꾸고, 없거나 빈 이름은 알려 준다', () {
      final r = expandEnvRefs(r'https://x.dev/h?token=${A}&k=${B}&e=${E}', {'A': 'aaa', 'E': ''});
      expect(r.text, r'https://x.dev/h?token=aaa&k=${B}&e=${E}');
      expect(r.used, {'A': 'aaa'});
      expect(r.missing, ['B', 'E']);
    });

    test('결과 글에서 값을 다시 이름으로', () {
      expect(hideEnvValues('GET https://x.dev/h?token=aaa', {'A': 'aaa'}), r'GET https://x.dev/h?token=${A}');
    });
  });

  group('원격 항목 확인에서 .env 참조(FR-18)', () {
    late Directory folder;
    late FakeProjectRepository repo;
    late String projectId;
    const http = RemoteService(id: 'api', ready: HttpReady(url: r'https://api.example.com/health?token=${API_TOKEN}'));
    const port = RemoteService(id: 'db', ready: PortReady(port: 5432, host: r'${DB_HOST}'));

    setUp(() async {
      folder = Directory.systemTemp.createTempSync('popoling-remote-env');
      repo = FakeProjectRepository(existingFolders: [folder.path])
        ..addFolder(folder.path, config: const ProjectConfig(services: [http, port]));
      projectId = (await repo.addProject(folder.path)).id;
    });
    tearDown(() => folder.deleteSync(recursive: true));

    DockerItemLauncher launcher({Map<String, int> responses = const {}}) => DockerItemLauncher(
          projects: () => repo,
          http: () => FakeHttpProbe(responses: responses),
          ports: () => FakePortProbe(reachableRemotes: {'db.internal:5432'}),
        );

    String id() => projectId;

    test('.env 값으로 바꿔 요청하고, 결과에는 값 대신 이름만 남긴다', () async {
      File('${folder.path}/.env').writeAsStringSync('API_TOKEN=s3cr3t-value\n');
      final status = await launcher(responses: {'https://api.example.com/health?token=s3cr3t-value': 200}).start(id(), http) as RemoteStatus;
      expect(status.connected, isTrue);
      expect(status.probe.target, isNot(contains('s3cr3t-value')));
      expect(status.probe.target, contains(r'${API_TOKEN}'));
    });

    test('.env 에 이름이 없으면 요청하지 않고 연결 안 됨과 무엇이 없는지', () async {
      final status = await launcher(responses: {'https://api.example.com/health?token=': 200}).start(id(), http) as RemoteStatus;
      expect(status.connected, isFalse);
      expect(status.probe.failureReason, contains('API_TOKEN'));
      expect(status.probe.failureReason, contains('.env'));
    });

    test('port 확인의 host 도 바꾼다', () async {
      File('${folder.path}/.env').writeAsStringSync('DB_HOST=db.internal\n');
      final status = await launcher().start(id(), port) as RemoteStatus;
      expect(status.connected, isTrue);
      expect(status.probe.target, isNot(contains('db.internal')));
    });

    test(r'${…} 가 없는 주소는 예전처럼 그대로', () async {
      const plain = RemoteService(id: 'p', ready: HttpReady(url: 'https://plain.example.com/'));
      final status = await launcher(responses: {'https://plain.example.com/': 200}).start(id(), plain) as RemoteStatus;
      expect(status.connected, isTrue);
    });
  });
}
