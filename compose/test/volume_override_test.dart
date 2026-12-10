import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_compose/src/docker_cli.dart';
import 'package:popoling_compose/src/volume_override.dart';

/// docker 를 실행하지 않고 `compose config` 가 알려 줄 볼륨과 지금 있는 볼륨(`volume inspect`)만 흉내 낸다.
class _FakeDocker {
  Map<String, Object?> volumes = {};
  final existing = <String>{};
  bool configFails = false;
  int configCalls = 0;

  late final cli = DockerCli(run: (exe, args, {workingDirectory}) async {
    if (args.first == 'volume') return ProcessResult(0, existing.contains(args.last) ? 0 : 1, '', '');
    configCalls++;
    if (configFails) return ProcessResult(0, 1, '', 'invalid compose file');
    return ProcessResult(0, 0, jsonEncode({'volumes': volumes}), '');
  });
}

void main() {
  late _FakeDocker docker;
  late String file;
  setUp(() {
    docker = _FakeDocker();
    // 읽은 볼륨은 compose 파일 경로마다 저장하니 테스트마다 다른 경로를 쓴다
    file = '/fake/${DateTime.now().microsecondsSinceEpoch}/docker-compose.yml';
  });

  Future<Map<String, dynamic>?> override({bool refresh = false, String id = 'p1'}) async {
    final path = await volumeOverrideFile(docker.cli, composeFile: file, folder: '/fake', projectId: id, refresh: refresh);
    if (path == null) return null;
    addTearDown(() => File(path).existsSync() ? File(path).deleteSync() : null);
    return (jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>)['volumes'] as Map<String, dynamic>;
  }

  test('있는 볼륨은 external 로 가리키고, 없는 볼륨은 이름만 적는다', () async {
    docker.volumes = {'a': {'name': 'shop_a'}, 'b': {'name': 'shop_b'}};
    docker.existing.add('shop_a');
    expect(await override(), {'a': {'name': 'shop_a', 'external': true}, 'b': {'name': 'shop_b'}});
  });

  test('이미 external 인 볼륨은 건드리지 않는다', () async {
    docker.volumes = {'a': {'name': 'shop_a', 'external': true}, 'b': {'name': 'shop_b'}};
    expect(await override(), {'b': {'name': 'shop_b'}});
  });

  test('볼륨이 없으면 덮어쓰지 않는다(null)', () async {
    docker.volumes = {};
    expect(await override(), isNull);
  });

  test('compose config 가 실패해도 시작을 막지 않고 덮어쓰지 않는다(null)', () async {
    docker.configFails = true;
    expect(await override(), isNull);
  });

  test('시작할 때(refresh) 다시 읽어서, 그 사이 compose 에 더한 볼륨도 덮어쓴다', () async {
    docker.volumes = {'a': {'name': 'shop_a'}};
    expect((await override())!.keys, ['a']);
    docker.volumes = {'a': {'name': 'shop_a'}, 'b': {'name': 'shop_b'}};
    expect((await override())!.keys, ['a'], reason: '멈추기·상태 확인은 마지막으로 읽은 것을 쓴다');
    expect((await override(refresh: true))!.keys, ['a', 'b'], reason: '같은 파일이 있어도 내용이 다르면 다시 쓴다');
  });

  test('external 로 가리킨 볼륨을 나중에 지웠으면 시작할 때 external 을 뺀다', () async {
    docker.volumes = {'a': {'name': 'shop_a'}};
    docker.existing.add('shop_a');
    expect(await override(), {'a': {'name': 'shop_a', 'external': true}});
    docker.existing.remove('shop_a');
    expect(await override(refresh: true), {'a': {'name': 'shop_a'}});
  });

  test('refresh 가 아니면 compose 설정을 다시 읽지 않는다', () async {
    docker.volumes = {'a': {'name': 'shop_a'}};
    await override();
    await override();
    expect(docker.configCalls, 1);
    await override(refresh: true);
    expect(docker.configCalls, 2);
  });

  test('파일 이름은 실행마다 같고, 임시 파일이 지워졌으면 다시 쓴다', () async {
    docker.volumes = {'a': {'name': 'shop_a'}};
    final first = await volumeOverrideFile(docker.cli, composeFile: file, folder: '/fake', projectId: 'p1');
    final again = await volumeOverrideFile(docker.cli, composeFile: file, folder: '/fake', projectId: 'p1', refresh: true);
    expect(again, first);
    addTearDown(() => File(first!).existsSync() ? File(first).deleteSync() : null);
    File(first!).deleteSync();
    expect(await volumeOverrideFile(docker.cli, composeFile: file, folder: '/fake', projectId: 'p1'), first);
    expect(File(first).existsSync(), true);
  });
}
