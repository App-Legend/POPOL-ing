import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/testing.dart';
import 'package:popoling_project/src/file_project_repository.dart';

void main() {
  late Directory root;
  late File listFile;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('popoling_project_test');
    listFile = File('${root.path}/app/projects.json');
  });
  tearDown(() async {
    // Windows 는 폴더 감시를 끊은 뒤 핸들을 비동기로 닫아, 바로 지우면 잠깐 '사용 중'으로 실패한다.
    for (var i = 0;; i++) {
      try {
        return await root.delete(recursive: true);
      } on FileSystemException {
        if (i == 9) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  });

  Future<Directory> folder(String name) => Directory('${root.path}/$name').create();
  FileProjectRepository repo() => FileProjectRepository(() async => listFile);

  group('FileProjectRepository', () {
    projectRepositoryContract(() async => ProjectRepositoryFixture(
          repository: repo(),
          existingFolder: (await folder('My Team Project')).path,
          anotherFolder: (await folder('other')).path,
          missingFolder: '${root.path}/missing',
        ));
  });

  test('앱을 다시 열어도 등록 목록이 남아 있다', () async {
    final a = await repo().addProject((await folder('a')).path, name: '가');
    final b = await repo().addProject((await folder('b')).path);

    final reopened = await repo().listProjects();
    expect(reopened.map((p) => [p.id, p.name]), [[a.id, '가'], [b.id, 'b']]);
    expect(reopened.first.registeredAt, a.registeredAt);
  });

  test('삭제해도 폴더와 popoling.yaml 은 그대로 남는다', () async {
    final dir = await folder('keep');
    final yaml = File('${dir.path}/popoling.yaml');
    await yaml.writeAsString('version: 1\n');
    final r = repo();
    final project = await r.addProject(dir.path);

    await r.removeProject(project.id);

    expect(await dir.exists(), isTrue);
    expect(await yaml.readAsString(), 'version: 1\n');
  });

  test('popoling.yaml 이 있으면 읽어서 설정에 넣는다', () async {
    final dir = await folder('with-config');
    await File('${dir.path}/popoling.yaml').writeAsString('''
version: 1
about:
  summary: 동아리 예약
services:
  - id: web
    type: process
    command: ["npm", "run", "dev"]
''');
    final project = await repo().addProject(dir.path);

    expect(project.configIssues, isEmpty);
    expect(project.about.summary, '동아리 예약');
    expect(project.config!.services.single.id, 'web');
  });

  test('popoling.yaml 이 YAML 로 깨져 있으면 줄 번호와 함께 문제로 담고 등록은 된다', () async {
    final dir = await folder('broken');
    await File('${dir.path}/popoling.yaml').writeAsString('version: 1\nservices:\n  - id: web\n    command: ["npm", "dev"\n    type: process\n');
    final project = await repo().addProject(dir.path);

    expect(project.config, isNull);
    expect(project.configIssues.single.line, isNotNull);
    expect(project.configIssues.single.message, "목록을 닫는 ']' 가 없어요.");
    expect(await repo().listProjects(), hasLength(1));
  });

  test('순환 의존·중복 id 가 있으면 설정과 함께 줄 번호 붙은 문제로 담는다 (AT-10)', () async {
    final dir = await folder('cycle');
    await File('${dir.path}/popoling.yaml').writeAsString('''
version: 1
services:
  - id: a
    type: process
    command: ["python", "-V"]
    dependsOn: [b]
  - id: b
    type: process
    command: ["python", "-V"]
    dependsOn: [a]
  - id: a
    type: process
    command: ["python", "-V"]
''');
    final project = await repo().addProject(dir.path);

    expect(project.config, isNotNull);
    expect(project.configIssues.map((i) => (i.path, i.line)), [
      ('services[2].id', 11),
      ('services[0].dependsOn', 6),
      ('services[1].dependsOn', 10),
    ]);
    expect(project.configIssues.last.message, contains('a → b → a'));
  });

  test('popoling.yaml 형식이 틀리면 core 가 찾은 문제를 그대로 담는다', () async {
    final dir = await folder('bad-format');
    await File('${dir.path}/popoling.yaml').writeAsString('version: 99\n');
    final project = await repo().addProject(dir.path);

    expect(project.config, isNull);
    expect(project.configIssues, isNotEmpty);
  });

  group('앱 밖에서 바뀐 popoling.yaml (FR-13)', () {
    Future<(FileProjectRepository, Project, File)> setUpProject() async {
      final dir = await folder('sync');
      final yaml = File('${dir.path}/popoling.yaml');
      await yaml.writeAsString('version: 1\nabout:\n  summary: 예전 설명 # 주석\n');
      final r = repo();
      return (r, await r.addProject(dir.path), yaml);
    }

    test('바뀌면 새 설정을 알리고, [다시 불러오기] 전까지 목록은 예전 값이다', () async {
      final (r, p, yaml) = await setUpProject();
      final changed = r.watchOutsideChanges(p.id).first.timeout(const Duration(seconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 300)); // 폴더를 지켜보기 시작할 때까지
      await yaml.writeAsString('version: 1\nabout:\n  summary: 새 설명\n');

      expect((await changed).about.summary, '새 설명');
      expect((await r.getProject(p.id)).about.summary, '예전 설명');
    });

    test('듣기 전에 이미 바뀌어 있어도 알린다', () async {
      final (r, p, yaml) = await setUpProject();
      await yaml.writeAsString('version: 1\nabout:\n  summary: 새 설명\n');
      final changed = await r.watchOutsideChanges(p.id).first.timeout(const Duration(seconds: 10));
      expect(changed.about.summary, '새 설명');
    });

    test('앱이 저장한 변경은 알리지 않는다', () async {
      final (r, p, _) = await setUpProject();
      final events = <Project>[];
      final sub = r.watchOutsideChanges(p.id).listen(events.add);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final a = p.about;
      await r.updateProject(p.copyWith(config: p.config!.copyWith(about: About(summary: a.summary, memo: '메모'))));
      await Future<void>.delayed(const Duration(seconds: 1)); // 파일 변경 알림이 늦게 와도 기다린다
      await sub.cancel();
      expect(events, isEmpty);
    });

    test('다시 불러오면 목록과 지켜보는 화면에 새 값이 간다', () async {
      final (r, p, yaml) = await setUpProject();
      final lists = <List<Project>>[];
      final sub = r.watchProjects().listen(lists.add);
      await yaml.writeAsString('version: 1\nabout:\n  summary: 새 설명\n');

      final reloaded = await r.reloadConfig(p.id);
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(reloaded.about.summary, '새 설명');
      expect((await r.getProject(p.id)).about.summary, '새 설명');
      expect(lists.last.single.about.summary, '새 설명');
    });
  });

  test('목록 파일이 깨져 있으면 덮어쓰지 않고 알린다', () async {
    await listFile.parent.create(recursive: true);
    await listFile.writeAsString('{망가진 파일');

    await expectLater(repo().listProjects(), throwsA(isA<PopolingException>()));
    await expectLater(repo().addProject((await folder('x')).path), throwsA(isA<PopolingException>()));
    expect(await listFile.readAsString(), '{망가진 파일');
  });

  test('한글만 있는 폴더 이름이면 ID 는 project 로 시작한다', () async {
    final project = await repo().addProject((await folder('내프로젝트')).path);
    expect(project.id, 'project');
    expect(project.name, '내프로젝트');
  });

  test('수정한 이름과 설정을 popoling.yaml 에 저장한다', () async {
    final dir = await folder('edit-me');
    await File('${dir.path}/popoling.yaml').writeAsString('version: 1\nname: 최초\n');
    final r = repo();
    final project = await r.addProject(dir.path, name: '첫 이름');

    final changed = project.copyWith(name: '바뀐 이름');
    await r.updateProject(changed);

    final yaml = File('${dir.path}/popoling.yaml');
    expect(await yaml.exists(), isTrue);
    final content = await yaml.readAsString();
    expect(content, contains('name: 최초')); // 설정 값(수정 전)은 그대로 남고
  });

  test('같은 폴터를 경로 모양만 바꿔도 두 번 등록되지 않는다 (#250)', () async {
    final dir = await folder('Dup');
    final r = repo();
    await r.addProject(dir.path);

    // 끝에 구분자가 붙은 경로
    expect(() => r.addProject('${dir.path}/'), throwsA(isA<ProjectAlreadyRegisteredException>()));
    // Windows 는 \ 와 / 를 같이 쓴다. macOS 에서는 \ 가 글자 하나라 다른 폴터가 돼서 FolderNotFoundException
    if (Platform.isWindows) {
      expect(() => r.addProject(dir.path.replaceAll('/', r'\')), throwsA(isA<ProjectAlreadyRegisteredException>()));
    }
  });

  test('대소문자만 다른 경로는 파일 시스템 규칙을 따른다 (#250)', () async {
    final dir = await folder('CaseCheck');
    final r = repo();
    await r.addProject(dir.path);

    final swapped = dir.path.replaceAll('CaseCheck', 'casecheck');
    final exists = await Directory(swapped).exists(); // APFS·NTFS 기본은 대소문자를 구분하지 않는다
    if (!exists) {
      // 대소문자를 구분하는 파일 시스템이면 다른 폴터라 등록되는 게 맞다
      await Directory(swapped).create();
      expect(await r.addProject(swapped), isA<Project>());
      return;
    }
    expect(() => r.addProject(swapped), throwsA(isA<ProjectAlreadyRegisteredException>()), reason: '대소문자만 다르고 실제로는 같은 폴터다');
  });

  test('설정이 없는 프로젝트는 popoling.yaml 을 만들지 않는다', () async {
    final dir = await folder('no-config');
    final r = repo();
    final project = await r.addProject(dir.path);

    final changed = project.copyWith(name: '바뀐 이름');
    await r.updateProject(changed);

    final yaml = File('${dir.path}/popoling.yaml');
    expect(await yaml.exists(), isFalse);
  });

  test('한 칸만 고쳐도 주석·한 줄 목록·BOM 이 그대로 남는다 (#251)', () async {
    final dir = await folder('keep-format');
    final yaml = File('${dir.path}/popoling.yaml');
    // BOM 은 파일 맨 앞 바이트라서 문자열이 아니라 바이트로 직접 붙여 쓴다
    await yaml.writeAsBytes([
      0xEF, 0xBB, 0xBF,
      ...utf8.encode('''
# 우리 팀 프로젝트 설정
version: 1
name: 한글 프로젝트
services:
  - id: api   # 백엔드
    type: process
    command: [node, server.js]
    ports: [8080]
'''),
    ]);
    final r = repo();
    final project = await r.addProject(dir.path);

    final services = project.config!.services;
    final api = services.first as ProcessService;
    final changed = project.copyWith(
      config: project.config!.copyWith(
        services: [
          ProcessService(id: api.id, command: api.command, cwd: api.cwd, env: api.env, envFile: api.envFile, ports: const [9090], stopTimeout: api.stopTimeout),
        ],
      ),
    );
    await r.updateProject(changed);

    // Dart 의 readAsString 은 BOM 을 자동으로 벗겨내므로 바이트로 확인한다
    final bytes = await yaml.readAsBytes();
    expect(bytes.take(3).toList(), [0xEF, 0xBB, 0xBF], reason: 'BOM 이 사라지면 안 된다');
    final content = await yaml.readAsString();
    expect(content, contains('# 우리 팀 프로젝트 설정'));
    expect(content, contains('# 백엔드'), reason: '안 고친 항목의 주석이 사라지면 안 된다');
    expect(content, contains('command: [node, server.js]'), reason: '안 고친 한 줄 목록이 여러 줄로 바뀌면 안 된다');
    expect(content, contains('ports: [9090]'), reason: '고친 칸만 바뀌어야 한다');
  });

  test('항목을 추가·삭제해도 다른 항목의 주석은 건드리지 않는다 (#251)', () async {
    final dir = await folder('keep-comments');
    final yaml = File('${dir.path}/popoling.yaml');
    await yaml.writeAsString('''version: 1
services:
  - id: api   # 백엔드
    type: process
    command: [node, server.js]
  - id: web   # 프론트엔드
    type: process
    command: [npm, run, dev]
''');
    final r = repo();
    final project = await r.addProject(dir.path);
    final services = project.config!.services;

    // web 을 지운다
    await r.updateProject(project.copyWith(config: project.config!.copyWith(services: [services.first])));
    var content = await yaml.readAsString();
    expect(content, contains('# 백엔드'), reason: '지운 항목이 아닌 다른 항목의 주석은 남는다');
    expect(content, isNot(contains('web')));

    // 다시 web 을 추가한다
    await r.updateProject(project.copyWith(config: project.config!.copyWith(services: services)));
    content = await yaml.readAsString();
    expect(content, contains('# 백엔드'), reason: '항목을 추가핏 api 주석은 그대로다');
  });

  test('검사를 지우거나 고쳐도 남은 검사의 주석·한 줄 모양은 그대로다 (#308)', () async {
    final dir = await folder('checks');
    final yaml = File('${dir.path}/popoling.yaml');
    await yaml.writeAsString('version: 1\n'
        'checks:\n'
        '  # 화면\n'
        '  - name: web\n'
        '    url: http://localhost:5173 # 개발 서버\n'
        '  - name: api\n'
        '    url: http://localhost:8080/health\n'
        '  - { name: db, port: 5432 } # 디비\n');
    final r = repo();
    final project = await r.addProject(dir.path);
    final checks = project.config!.checks;

    final removed = await r.updateProject(project.copyWith(config: project.config!.copyWith(checks: [checks[0], checks[2]])));
    var content = await yaml.readAsString();
    expect(content, isNot(contains('8080')));
    expect(content, contains('# 화면'));
    expect(content, contains('# 개발 서버'));
    expect(content, contains('{ name: db, port: 5432 } # 디비'));

    await r.updateProject(removed.copyWith(config: removed.config!.copyWith(checks: [])));
    content = await yaml.readAsString();
    expect(content, isNot(contains('checks')));
  });

  test('항목 순서가 바뀌면 파일 순서도 바뀐다 (#251)', () async {
    final dir = await folder('reorder');
    final yaml = File('${dir.path}/popoling.yaml');
    await yaml.writeAsString('''version: 1
services:
  - id: api   # 백엔드
    type: process
    command: [node, server.js]
  - id: web   # 프론트엔드
    type: process
    command: [npm, run, dev]
''');
    final r = repo();
    final project = await r.addProject(dir.path);
    final services = project.config!.services;

    // web 을 앞에 옮긴다
    await r.updateProject(project.copyWith(config: project.config!.copyWith(services: [services[1], services[0]])));

    final content = await yaml.readAsString();
    expect(content.indexOf('id: web'), lessThan(content.indexOf('id: api')), reason: '순서가 바뀌어야 한다');
    expect(content, contains('# 백엔드'), reason: '옮기지 않은 항목의 주석은 남는다');
  });

  test('새 파일로 저장하고 다시 읽으면 같다 (stack·services·따옴표·역슬래시·여러 줄 메모)', () async {
    final dir = await folder('new-file');
    final r = repo();
    final project = await r.addProject(dir.path);

    final changed = project.copyWith(
      config: ProjectConfig(
        about: const About(
          summary: '새 파일 테스트',
          stack: ['Dart', 'Flutter'],
          links: {'repo': 'https://example.com/r'},
          memo: '첫 줄\n둘째 줄',
        ),
        services: const [
          ProcessService(id: 'api', command: ['./gradlew', 'bootRun'], cwd: './backend'),
        ],
      ),
    );
    await r.updateProject(changed);

    final yaml = File('${dir.path}/popoling.yaml');
    expect(await yaml.exists(), isTrue);
    final content = await yaml.readAsString();
    expect(content, contains('stack:'));
    expect(content, contains('services:'));

    final reread = await repo().getProject(project.id); // 메모리가 아니라 파일에서 다시 읽는다
    expect(reread.about.summary, '새 파일 테스트');
    expect(reread.about.memo, '첫 줄\n둘째 줄');
    expect(reread.about.stack, ['Dart', 'Flutter']);
    expect(reread.config!.services.single.id, 'api');
  });

  test('설정을 저장하고 다시 읽으면 같다 (about·services·따옴표·역슬래시)', () async {
    final dir = await folder('roundtrip');
    final r = repo();

    // 중첩된 about, services, 따옴표, Windows 경로 역슬래시 포함
    const yamlContent = '''version: 1
about:
  summary: "테스트 프로젝트"
  memo: "메모: \\"인용\\"과 경로 C:\\\\Users\\\\name"
  stack: ["Dart", "Flutter"]
services:
  - id: api
    type: process
    command: ["./gradlew", "bootRun"]
    cwd: ".\\\\backend"
''';
    await File('${dir.path}/popoling.yaml').writeAsString(yamlContent);

    // 등록해서 설정을 읽는다
    final project = await r.addProject(dir.path);
    expect(project.config, isNotNull);
    expect(project.about.summary, '테스트 프로젝트');
    expect(project.about.memo, contains('인용'));
    expect(project.config!.services, isNotEmpty);

    // 같은 설정으로 업데이트하면 저장된다
    await r.updateProject(project);

    // 다시 읽어서 비교한다 (새 저장소로 읽어 파일 내용을 검증한다)
    final reread = await repo().getProject(project.id);
    expect(reread.about.summary, project.about.summary);
    expect(reread.about.memo, project.about.memo);
    expect(reread.config!.services.length, project.config!.services.length);
    expect(reread.config!.services[0].id, 'api');
  });

  test('popoling.yaml 형식이 틀린 프로젝트는 저장하지 않고 파일을 그대로 둔다', () async {
    final dir = await folder('broken');
    const original = 'version: 1\nservices:\n  - id: web\n    type: proces\n    command: [npm, run, dev]\n';
    await File('${dir.path}/popoling.yaml').writeAsString(original);
    final r = repo();
    final project = await r.addProject(dir.path);
    expect(project.config, isNull);

    // 설정 화면이 하듯 메모만 든 새 설정으로 저장을 시도한다
    final changed = project.copyWith(config: const ProjectConfig(about: About(memo: '메모')));
    await expectLater(r.updateProject(changed), throwsA(isA<PopolingException>()));

    expect(await File('${dir.path}/popoling.yaml').readAsString(), original);
  });

  test('메모만 바꾸면 주석·한 줄 목록·모르는 값은 그대로 두고 메모만 고친다', () async {
    final dir = await folder('keep-comments');
    const original = '''# 우리 팀 설정
version: 1
about:
  summary: 동아리 예약 # 화면 이름
  memo: 옛 메모
services:
  - id: api
    type: process
    command: [./gradlew, bootRun] # 백엔드
''';
    await File('${dir.path}/popoling.yaml').writeAsString(original);
    final r = repo();
    final project = await r.addProject(dir.path);

    final c = project.config!;
    await r.updateProject(project.copyWith(
      config: c.copyWith(about: About(summary: c.about.summary, stack: c.about.stack, links: c.about.links, memo: '새 메모')),
    ));

    final content = await File('${dir.path}/popoling.yaml').readAsString();
    expect(content, original.replaceFirst('옛 메모', '새 메모'));
    expect((await repo().getProject(project.id)).about.memo, '새 메모');
  });

  test('메모를 지우면 memo 줄만 빠진다', () async {
    final dir = await folder('clear-memo');
    await File('${dir.path}/popoling.yaml').writeAsString('version: 1\nabout:\n  summary: 요약\n  memo: 지울 메모\n');
    final r = repo();
    final project = await r.addProject(dir.path);

    final c = project.config!;
    await r.updateProject(project.copyWith(config: c.copyWith(about: About(summary: c.about.summary))));

    final reread = await repo().getProject(project.id);
    expect(reread.about.memo, isNull);
    expect(reread.about.summary, '요약');
  });
}
