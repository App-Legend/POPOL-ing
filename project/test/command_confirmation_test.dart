import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_project/src/file_project_repository.dart';

void main() {
  late Directory root;
  late File listFile;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('command_confirm_test');
    listFile = File('${root.path}/projects.json');
  });
  tearDown(() => root.delete(recursive: true));

  FileProjectRepository repo() => FileProjectRepository(() async => listFile);

  test('프로젝트 추가 화면이 등록 전에 명령을 확인받으면 바로 실행할 수 있다', () async {
    final dir = await Directory('${root.path}/confirmed').create();
    await File('${dir.path}/popoling.yaml').writeAsString('''
version: 1
services:
  - id: web
    type: process
    command: ["npm", "run", "dev"]
''');
    final r = repo();
    final p = await r.addProject(dir.path);

    expect(p.configIssues.any((i) => i.isUnconfirmedCommands), false);
  });

  test('명령 확인 전 버전 projects.json을 읽으면 확인받지 않은 채로', () async {
    final dir = await Directory('${root.path}/old').create();
    await File('${dir.path}/popoling.yaml').writeAsString('''
version: 1
services:
  - id: api
    type: process
    command: ["python", "main.py"]
''');
    await listFile.parent.create(recursive: true);
    await listFile.writeAsString(jsonEncode([
      {'id': 'old', 'name': 'old', 'folderPath': dir.path, 'registeredAt': '2026-11-28T00:00:00.000Z'},
    ]));

    final r = repo();
    final p = (await r.listProjects()).single;

    expect(p.configIssues.any((i) => i.isUnconfirmedCommands), true);
  });

  test('confirmCommands를 부르면 unconfirmedCommands가 빠진다', () async {
    final dir = await Directory('${root.path}/toconfirm').create();
    await File('${dir.path}/popoling.yaml').writeAsString('''
version: 1
services:
  - id: web
    type: process
    command: ["npm", "start"]
''');
    await listFile.parent.create(recursive: true);
    await listFile.writeAsString(jsonEncode([
      {'id': 'toconfirm', 'name': 'toconfirm', 'folderPath': dir.path, 'registeredAt': '2026-11-29T00:00:00.000Z'},
    ]));
    final r = repo();
    final before = (await r.listProjects()).single;
    expect(before.configIssues.any((i) => i.isUnconfirmedCommands), true);

    final confirmed = await r.confirmCommands(before);

    expect(confirmed.configIssues.any((i) => i.isUnconfirmedCommands), false);
    expect((await r.getProject(before.id)).configIssues.any((i) => i.isUnconfirmedCommands), false);
  });

  test('확인한 뒤 밖에서 명령을 고치면 다시 확인받아야 한다', () async {
    final dir = await Directory('${root.path}/changed').create();
    final yaml = File('${dir.path}/popoling.yaml');
    await yaml.writeAsString('''
version: 1
services:
  - id: web
    type: process
    command: ["npm", "run", "dev"]
''');
    final r = repo();
    final added = await r.addProject(dir.path);
    expect(added.configIssues.any((i) => i.isUnconfirmedCommands), false);

    await yaml.writeAsString('''
version: 1
services:
  - id: web
    type: process
    command: ["npm", "run", "prod"]
''');
    final reloaded = await r.reloadConfig(added.id);

    expect(reloaded.configIssues.any((i) => i.isUnconfirmedCommands), true);
  });

  test('확인받은 명령이면 앱에서 메모를 저장해도 여전히 확인된 채로', () async {
    final dir = await Directory('${root.path}/memo').create();
    await File('${dir.path}/popoling.yaml').writeAsString('''
version: 1
services:
  - id: api
    type: process
    command: ["python", "main.py"]
''');
    final r = repo();
    final added = await r.addProject(dir.path);
    expect(added.configIssues.any((i) => i.isUnconfirmedCommands), false);

    final a = added.about;
    final config = added.config!.copyWith(about: About(summary: a.summary, stack: a.stack, links: a.links, memo: '새 메모'));
    final saved = await r.updateProject(added.copyWith(config: config));

    expect(saved.configIssues.any((i) => i.isUnconfirmedCommands), false);
  });

  test('확인받지 않은 채면 앱에서 메모를 저장해도 여전히 미확인', () async {
    final dir = await Directory('${root.path}/unconfirmed').create();
    await File('${dir.path}/popoling.yaml').writeAsString('''
version: 1
services:
  - id: web
    type: process
    command: ["npm", "start"]
''');
    await listFile.parent.create(recursive: true);
    await listFile.writeAsString(jsonEncode([
      {'id': 'unconfirmed', 'name': 'unconfirmed', 'folderPath': dir.path, 'registeredAt': '2026-11-29T00:00:00.000Z'},
    ]));
    final r = repo();
    final before = (await r.listProjects()).single;
    expect(before.configIssues.any((i) => i.isUnconfirmedCommands), true);

    final config = before.config!.copyWith(about: const About(memo: '메모'));
    final saved = await r.updateProject(before.copyWith(config: config));

    expect(saved.configIssues.any((i) => i.isUnconfirmedCommands), true);
  });

  test('그사이 명령이 바뀌었으면 confirmCommands가 실패한다', () async {
    final dir = await Directory('${root.path}/race').create();
    final yaml = File('${dir.path}/popoling.yaml');
    await yaml.writeAsString('''
version: 1
services:
  - id: web
    type: process
    command: ["npm", "run", "dev"]
''');
    await listFile.parent.create(recursive: true);
    await listFile.writeAsString(jsonEncode([
      {'id': 'race', 'name': 'race', 'folderPath': dir.path, 'registeredAt': '2026-11-29T00:00:00.000Z'},
    ]));
    final r = repo();
    final seen = (await r.listProjects()).single;

    await yaml.writeAsString('''
version: 1
services:
  - id: web
    type: process
    command: ["npm", "run", "prod"]
''');
    await r.reloadConfig(seen.id);

    await expectLater(r.confirmCommands(seen), throwsA(isA<PopolingException>()));
  });
}
