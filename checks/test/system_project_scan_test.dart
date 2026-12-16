import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/scan/system_project_scan.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/testing.dart';

void main() {
  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('project_scan_test'));
  tearDown(() => temp.delete(recursive: true));

  Future<Directory> folder(String name) => Directory('${temp.path}/$name').create();

  Future<void> write(Directory dir, Map<String, String> files) async {
    for (final MapEntry(key: path, value: text) in files.entries) {
      final file = File('${dir.path}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }
  }

  Future<ScanReport> scanOf(Directory dir, {int maxFiles = 20000}) async {
    final repo = FakeProjectRepository(existingFolders: [dir.path]);
    final project = await repo.addProject(dir.path);
    return SystemProjectScan(projects: () => repo, maxFiles: maxFiles).scan(project.id);
  }

  group('계약', () {
    projectScanContract(() async {
      final sample = await folder('sample');
      final bare = await folder('bare');
      await ProjectScanSample.write(sample);
      await ProjectScanSample.write(bare, gitignore: false);
      final repo = FakeProjectRepository(existingFolders: [sample.path, bare.path]);
      final a = await repo.addProject(sample.path);
      final b = await repo.addProject(bare.path);
      return ProjectScanFixture(
        scan: SystemProjectScan(projects: () => repo),
        sampleProjectId: a.id,
        noGitignoreProjectId: b.id,
      );
    });
  });

  group('AT-33 샘플', () {
    test('비밀값 줄은 1개, .env·node_modules 는 세지 않고 README 실행 방법이 있다', () async {
      final dir = await folder('shop');
      await ProjectScanSample.write(dir);
      final r = await scanOf(dir);

      expect(r.secretLines, const [SecretLine(path: 'config/application.yml', line: 5)]);
      expect(r.longFiles, isEmpty, reason: 'node_modules·build 의 700줄 파일은 .gitignore 로 빠진다');
      expect(r.filesToSend.map((f) => (f.path, f.reason)), [
        ('package.json', ScanFileReason.config),
        ('config/application.yml', ScanFileReason.config),
        ('src/main.js', ScanFileReason.entry),
      ]);
    });

    test('.gitignore 가 없어도 node_modules·build·.env 는 세지 않는다', () async {
      final dir = await folder('shop');
      await ProjectScanSample.write(dir, gitignore: false);
      final r = await scanOf(dir);

      expect(r.secretLines, const [SecretLine(path: 'config/application.yml', line: 5)]);
      expect(r.longFiles, isEmpty);
    });

    test('.gitignore 가 없어도 내려받은 폴더의 긴 파일은 보낼 파일로 고르지 않는다', () async {
      final dir = await folder('p');
      final long = List.filled(3000, 'x();').join('\n');
      const skipped = ['node_modules/lodash', 'build', 'dist', '.dart_tool', 'target', 'vendor/x', '.venv/lib',
        '__pycache__', '.next'];
      await write(dir, {'src/util.js': 'a();\nb();\n', for (final d in skipped) '$d/big.js': long});
      final r = await scanOf(dir);

      expect(r.filesToSend.map((f) => f.path), ['src/util.js']);
      expect(r.longFiles, isEmpty);
    });
  });

  group('세기', () {
    test('테스트 파일·CI·큰 파일·긴 파일', () async {
      final dir = await folder('p');
      await write(dir, {
        'test/widget_test.dart': 'void main() {}\n',
        'lib/a_test.dart': 'void main() {}\n',
        'src/app.test.js': '',
        'tests/test_api.py': '',
        'src/Foo.java': 'class Foo {}\n',
        '.github/workflows/ci.yml': 'on: push\n',
        'src/long.dart': '${List.filled(601, 'x;').join('\n')}\n',
        'src/short.dart': '${List.filled(600, 'x;').join('\n')}\n',
      });
      final big = File('${dir.path}/assets/video.bin');
      await big.parent.create(recursive: true);
      await big.writeAsBytes(List.filled(ScanReport.largeFileBytes + 1, 0));

      final r = await scanOf(dir);
      expect(r.testFileCount, 4);
      expect(r.hasCi, isTrue);
      expect(r.largeFiles, ['assets/video.bin']);
      expect(r.longFiles, ['src/long.dart']);
    });

    test('README 실행 방법은 제목이나 명령 블록으로 알아본다', () async {
      final heading = await folder('h');
      await write(heading, {'README.md': '# app\n\n## Getting Started\n앱을 켜요.\n'});
      final command = await folder('c');
      await write(command, {'README.md': '# app\n\n```sh\nflutter run\n```\n'});
      final none = await folder('n');
      await write(none, {'README.md': '# app\n\n소개만 있어요.\n'});

      expect((await scanOf(heading)).readmeHasRunSteps, isTrue);
      expect((await scanOf(command)).readmeHasRunSteps, isTrue);
      expect((await scanOf(none)).readmeHasRunSteps, isFalse);
    });

    test('.gitignore 에 .env 가 있는지', () async {
      final yes = await folder('y');
      await write(yes, {'.gitignore': '# 비밀값\n.env*\n'});
      final no = await folder('n');
      await write(no, {'.gitignore': 'build/\n'});

      expect((await scanOf(yes)).gitignoreHasEnv, isTrue);
      expect((await scanOf(no)).gitignoreHasEnv, isFalse);
    });

    test('하위 .gitignore 만 있어도 그 폴더의 .env 가 빠지면 true(#260)', () async {
      final dir = await folder('s');
      await write(dir, {'api/.gitignore': '.env\n', 'api/.env': 'A=1\n'});

      expect((await scanOf(dir)).gitignoreHasEnv, isTrue);
    });

    test('빠지지 않는 .env 가 하나라도 있으면 false(#260)', () async {
      final partly = await folder('q');
      await write(partly, {'api/.gitignore': '.env\n', 'api/.env': 'A=1\n', 'web/.env': 'B=2\n'});
      final revived = await folder('r');
      await write(revived, {'.gitignore': '.env\n', 'api/.gitignore': '!.env\n', 'api/.env': 'A=1\n'});

      expect((await scanOf(partly)).gitignoreHasEnv, isFalse);
      expect((await scanOf(revived)).gitignoreHasEnv, isFalse);
    });

    test('.env 가 아직 없으면 어느 .gitignore 든 .env 를 빼면 true(#260)', () async {
      final dir = await folder('f');
      await write(dir, {'api/.gitignore': '.env\n', 'api/main.py': 'print(1)\n'});

      expect((await scanOf(dir)).gitignoreHasEnv, isTrue);
    });

    Future<void> git(Directory dir, List<String> args) async {
      final r = await Process.run('git', args, workingDirectory: dir.path);
      expect(r.exitCode, 0, reason: '${r.stderr}');
    }

    test('.gitignore 에 적었어도 git 이 추적 중인 .env 는 알려 준다(#260)', () async {
      final dir = await folder('tracked');
      await write(dir, {'api/.env': 'A=1\n', '.env.example': 'A=\n', 'web/.env': 'B=2\n'});
      await git(dir, ['init', '-q']);
      await git(dir, ['add', 'api/.env', '.env.example']);
      await write(dir, {'.gitignore': '.env\n'});
      final r = await scanOf(dir);
      expect(r.trackedEnvFiles, ['api/.env']);
      expect(r.gitignoreHasEnv, isTrue);
    });

    test('저장소 안의 하위 폴더를 등록하면 그 폴더 안만 본다(#260)', () async {
      final repo = await folder('parent');
      await write(repo, {'.env': 'A=1\n', 'app/.env.local': 'B=2\n'});
      await git(repo, ['init', '-q']);
      await git(repo, ['add', '.']);
      expect((await scanOf(Directory('${repo.path}/app'))).trackedEnvFiles, ['.env.local']);
    });

    test('git 저장소가 아니면 추적 중인 .env 는 없다(#260)', () async {
      final dir = await folder('nogit');
      await write(dir, {'.env': 'A=1\n'});
      expect((await scanOf(dir)).trackedEnvFiles, isEmpty);
    });

    test('하위 폴더 .gitignore 와 ! 되살리기를 따른다', () async {
      final dir = await folder('p');
      await write(dir, {
        '.gitignore': '*.log\n!keep.log\n',
        'api/.gitignore': 'generated/\n',
        'api/generated/out.js': "const token = 'abcdefgh12345678';\n",
        'api/app.log': "password = 'secret-in-log'\n",
        'api/keep.log': "password = 'secret-kept'\n",
      });
      final r = await scanOf(dir);
      expect(r.secretLines.map((s) => s.path), ['api/keep.log']);
    });

    test('.env.example 같은 예시 파일은 센다(자리만 잡은 값은 비밀값 아님)', () async {
      final dir = await folder('p');
      await write(dir, {'.env.example': 'DB_PASSWORD=\nAPI_KEY=your-key-here\nSECRET=real-looking-value\n'});
      final r = await scanOf(dir);
      expect(r.secretLines, const [SecretLine(path: '.env.example', line: 3)]);
    });

    test('이름만 다른 비밀값 파일(.envrc·local.env·env.local 등)은 세지도 고르지도 않는다', () async {
      final dir = await folder('p');
      final text = 'export SECRET=real-looking-value\n${List.filled(700, '#').join('\n')}\n';
      await write(dir, {
        for (final name in const [
          '.envrc', '.envrc.local', 'local.env','Prod.ENV', 'env.local', 'env.development', 'env.production', 'env.staging',
          'env.test', 'env.dev', 'env.prod', 'api/docker.env',
        ])
          name: text,
      });
      final r = await scanOf(dir);
      expect(r.secretLines, isEmpty);
      expect(r.longFiles, isEmpty);
      expect(r.filesToSend, isEmpty);
    });

    test('이름이 비슷한 예시 파일과 코드 파일은 센다', () async {
      final dir = await folder('p');
      const names = [
        '.envrc.example', 'env.example', 'example.env', 'local.env.example', 'local.sample.env', 'src/env.ts',
        'src/environment.ts',
      ];
      await write(dir, {for (final name in names) name: "const SECRET = 'real-looking-value';\n"});
      final r = await scanOf(dir);
      expect(r.secretLines.map((s) => s.path).toSet(), names.toSet());
      expect(r.filesToSend.map((f) => f.path), containsAll(['src/env.ts', 'src/environment.ts']));
    });

    test('바이너리 파일은 내용을 읽지 않는다', () async {
      final dir = await folder('p');
      final f = File('${dir.path}/image.png');
      await f.writeAsBytes([0x89, 0x50, 0, 0, ...'password=hunter22'.codeUnits]);
      expect((await scanOf(dir)).secretLines, isEmpty);
    });

    test('폴더 밖을 가리키는 바로가기는 따라가지 않는다', () async {
      final outside = await folder('outside');
      await write(outside, {'secret.yml': 'password: outside-secret\n'});
      final dir = await folder('p');
      try {
        await Link('${dir.path}/linked').create(outside.path);
      } on FileSystemException {
        markTestSkipped('이 컴퓨터에서는 바로가기를 만들 권한이 없어요(Windows 개발자 모드 꺼짐)');
        return;
      }
      expect((await scanOf(dir)).secretLines, isEmpty);
    });

    test('폴더가 없으면 빈 결과', () async {
      final repo = FakeProjectRepository(existingFolders: ['${temp.path}/gone']);
      final project = await repo.addProject('${temp.path}/gone');
      final r = await SystemProjectScan(projects: () => repo).scan(project.id);
      expect(r.secretLines, isEmpty);
      expect(r.filesToSend, isEmpty);
    });

    test('maxFiles 를 넘으면 거기까지만 센다', () async {
      final dir = await folder('p');
      await write(dir, {for (var i = 0; i < 10; i++) 'src/f$i.js': "const token = 'abcdefgh1234567$i';\n"});
      final r = await scanOf(dir, maxFiles: 3);
      expect(r.secretLines, hasLength(3));
      expect(r.truncated, isTrue);
    });

    test('한도 안이면 다 훑었다고 답한다', () async {
      final dir = await folder('p');
      await write(dir, {for (var i = 0; i < 3; i++) 'src/f$i.js': '// $i\n'});
      final r = await scanOf(dir, maxFiles: 3);
      expect(r.truncated, isFalse);
    });
  });

  group('보낼 파일', () {
    test('설정 3개 → 시작 2개 → 줄이 많은 코드 파일, 5개까지', () async {
      final dir = await folder('p');
      await write(dir, {
        'package.json': '{}\n',
        'pubspec.yaml': 'name: a\n',
        'docker-compose.yml': 'services: {}\n',
        'popoling.yaml': 'version: 1\n',
        'tsconfig.json': '{}\n',
        'src/index.ts': 'a\n',
        'lib/main.dart': 'b\n',
        'tools/server.js': 'c\n',
        'src/big.ts': '${List.filled(50, 'x').join('\n')}\n',
        'src/small.ts': 'y\n',
        'package-lock.json': '{}\n',
        'test/a_test.dart': '${List.filled(500, 'x').join('\n')}\n',
      });
      final files = (await scanOf(dir)).filesToSend;
      expect(files.map((f) => f.path), ['popoling.yaml', 'package.json', 'pubspec.yaml', 'lib/main.dart', 'src/index.ts']);
      expect(files.map((f) => f.reason), [
        ScanFileReason.config, ScanFileReason.config, ScanFileReason.config,
        ScanFileReason.entry, ScanFileReason.entry,
      ]);
    });

    test('설정·시작 파일이 많아도 API 코드(컨트롤러·라우트) 자리를 남긴다 (AI-04 보안 질문)', () async {
      final dir = await folder('p');
      await write(dir, {
        'popoling.yaml': 'a\n',
        'package.json': '{}\n',
        'backend/pom.xml': '<p/>\n',
        'docker-compose.yml': 'a\n',
        'frontend/src/main.tsx': 'a\n',
        'backend/src/main/java/app/Application.java': 'b\n',
        'backend/src/main/java/app/user/UserController.java': '${List.filled(40, 'x').join('\n')}\n',
        'server/routes/users.js': '${List.filled(30, 'x').join('\n')}\n',
        'server/util/format.js': '${List.filled(300, 'x').join('\n')}\n',
      });
      final files = (await scanOf(dir)).filesToSend;
      expect(files.map((f) => f.path), [
        'popoling.yaml',
        'package.json',
        'frontend/src/main.tsx',
        'backend/src/main/java/app/user/UserController.java',
        'server/routes/users.js',
      ]);
    });

    test('점으로 이은 이름(users.controller.ts·auth.routes.js)과 DRF viewsets.py 도 API 코드로 본다', () async {
      final dir = await folder('p');
      await write(dir, {
        'popoling.yaml': 'a\n',
        'package.json': '{}\n',
        'requirements.txt': 'a\n',
        'src/main.ts': 'a\n',
        'src/app.ts': 'b\n',
        'src/users/users.controller.ts': '${List.filled(20, 'x').join('\n')}\n',
        'src/auth/auth.routes.js': '${List.filled(15, 'x').join('\n')}\n',
        'shop/viewsets.py': '${List.filled(10, 'x').join('\n')}\n',
        'src/util/format.ts': '${List.filled(300, 'x').join('\n')}\n',
      });
      final files = (await scanOf(dir)).filesToSend.map((f) => f.path).toList();
      expect(files, containsAll(['src/users/users.controller.ts', 'src/auth/auth.routes.js']));
      expect(files, isNot(contains('src/util/format.ts')));
    });

    test('웹 페이지만 있는 폴더는 index.html·style.css 도 보낸다 (#287)', () async {
      final dir = await folder('p');
      await write(dir, {'index.html': '<p>\n', 'style.css': 'p {}\n', 'script.js': 'a();\n', 'vendor.min.css': 'p{}\n'});
      final files = (await scanOf(dir)).filesToSend;
      expect(files.map((f) => (f.path, f.reason)), [
        ('index.html', ScanFileReason.entry),
        ('script.js', ScanFileReason.large),
        ('style.css', ScanFileReason.large),
      ]);
    });

    test('웹 파일은 코드가 쓰고 남은 자리에만 들어간다 (#287)', () async {
      final dir = await folder('p');
      final long = List.filled(300, 'p {}').join('\n');
      await write(dir, {
        'package.json': '{}\n',
        'index.html': '<p>\n',
        'src/index.css': long,
        'src/main.tsx': 'a\n',
        'src/App.tsx': 'b\n',
        'src/api.ts': 'c\n',
      });
      final files = (await scanOf(dir)).filesToSend;
      expect(files.map((f) => f.path), ['package.json', 'src/App.tsx', 'src/main.tsx', 'index.html', 'src/api.ts']);
    });

    test('시작 파일이 없으면 남은 자리를 설정 파일과 큰 코드 파일로 채운다', () async {
      final dir = await folder('p');
      await write(dir, {
        'package.json': '{}\n',
        'src/big.ts': '${List.filled(50, 'x').join('\n')}\n',
        'src/small.ts': 'y\n',
      });
      final files = (await scanOf(dir)).filesToSend;
      expect(files.map((f) => (f.path, f.reason)), [
        ('package.json', ScanFileReason.config),
        ('src/big.ts', ScanFileReason.large),
        ('src/small.ts', ScanFileReason.large),
      ]);
    });

    test('뽑힌 파일 내용은 원문 그대로 담는다', () async {
      final dir = await folder('p');
      await write(dir, {'package.json': '{"name": "p"}\n', 'src/main.dart': 'void main() {}\n'});
      final r = await scanOf(dir);

      expect({for (final f in r.filesToSend) f.path: f.text}, {
        'package.json': '{"name": "p"}\n',
        'src/main.dart': 'void main() {}\n',
      });
    });

    test('1,000줄 넘는 파일은 앞부분만 담는다', () async {
      final dir = await folder('p');
      await write(dir, {'src/main.js': List.generate(1500, (i) => 'line $i').join('\n')});
      final file = (await scanOf(dir)).filesToSend.single;
      expect(file.truncated, isTrue);
      expect(file.text.split('\n'), hasLength(ScanReport.maxLinesPerFile));
      expect(file.text.split('\n').last, 'line 999');
    });
  });
}
