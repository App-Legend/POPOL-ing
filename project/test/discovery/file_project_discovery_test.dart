import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_project/src/discovery/file_project_discovery.dart';
import 'package:popoling_project/src/file_project_repository.dart';

import 'helpers.dart';

void main() {
  late Directory home;
  setUp(() async => home = await Directory.systemTemp.createTemp('popoling_home'));
  tearDown(() => home.delete(recursive: true));

  FileProjectDiscovery discovery([List<String> registered = const []]) =>
      FileProjectDiscovery(FakeProjectRepository(existingFolders: registered));

  Future<List<String>> names(FileProjectDiscovery d) async => [for (final p in await d.discover([home.path]).toList()) p.name]..sort();

  test('AT-37: a(package.json)·b(compose)·c(.git) 3건, node_modules 안은 없음', () async {
    await writeFiles(home, {
      'dev/a/package.json': '{}',
      'dev/b/docker-compose.yml': 'services: {}',
      'dev/c/.git/HEAD': 'ref',
      'dev/node_modules/x/package.json': '{}',
      'Library/y/package.json': '{}',
      '.hidden/z/package.json': '{}',
    });
    expect(await names(discovery()), ['a', 'b', 'c']);
  });

  test('프로젝트 폴더 안으로는 더 내려가지 않는다', () async {
    await writeFiles(home, {'a/package.json': '{}', 'a/sub/package.json': '{}'});
    expect(await names(discovery()), ['a']);
  });

  test('찾은 근거를 markers 에 담는다', () async {
    await writeFiles(home, {'a/package.json': '{}', 'a/.git/HEAD': ''});
    final p = (await discovery().discover([home.path]).toList()).single;
    expect(p.markers, containsAll(['.git', 'package.json']));
    expect(p.folderPath, '${home.path}${Platform.pathSeparator}a');
  });

  test('이미 등록된 폴더는 registeredId 를 채운다', () async {
    await writeFiles(home, {'a/package.json': '{}'});
    final repo = FakeProjectRepository(existingFolders: ['${home.path}${Platform.pathSeparator}a']);
    final added = await repo.addProject('${home.path}${Platform.pathSeparator}a');
    final p = (await FileProjectDiscovery(repo).discover([home.path]).toList()).single;
    expect(p.registeredId, added.id);
  });

  test('등록할 때 경로 모양이 달랐어도 "이미 등록됨" 으로 안다 (#250)', () async {
    await writeFiles(home, {'a/package.json': '{}'});
    final listFile = File('${home.path}/projects.json');
    final repo = FileProjectRepository(() async => listFile);
    // 끝에 구분자가 붙은 경로로 등록했다
    final added = await repo.addProject('${home.path}/a/'.replaceAll('/', Platform.pathSeparator));
    final p = (await FileProjectDiscovery(repo).discover([home.path]).toList()).single;
    expect(p.registeredId, added.id);
  });

  test('깊이 7 에 있는 프로젝트는 찾지 않는다', () async {
    await writeFiles(home, {'1/2/3/4/5/6/package.json': '{}', '1/2/3/4/5/6/7/package.json': '{}', 'x/1/2/3/4/5/6/package.json': '{}'});
    // 홈 기준 6단계 폴더까지 본다: 1/2/3/4/5/6 은 찾고, x/1/2/3/4/5/6 (7단계)는 못 찾는다
    expect(await names(discovery()), ['6']);
  });

  test('심볼릭 링크는 따라가지 않는다', () async {
    await writeFiles(home, {'real/a/package.json': '{}'});
    await Link('${home.path}/loop').create(home.path);
    await Link('${home.path}/alias').create('${home.path}/real');
    expect(await names(discovery()), ['a']);
  });

  test('구독을 취소하면 더 내보내지 않는다', () async {
    await writeFiles(home, {for (var i = 0; i < 20; i++) 'p$i/package.json': '{}'});
    final got = <String>[];
    late final StreamSubscription<Object?> sub;
    sub = discovery().discover([home.path]).listen((p) {
      got.add(p.name);
      if (got.length == 3) sub.cancel();
    });
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(got.length, 3);
  });
}
