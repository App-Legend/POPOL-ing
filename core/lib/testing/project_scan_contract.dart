import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../contracts/project_scan.dart';
import '../fakes/fake_project_scan.dart';
import '../models/errors.dart';
import '../models/project_scan.dart';

/// AT-33 샘플 폴더(설정 파일에 DB 비밀번호, 테스트 없음)를 쓴다. 진짜 구현의 약속 테스트 준비물로 쓴다.
///
/// 가짜의 [FakeProjectScan.at33Report] 가 이 폴더를 훑은 결과와 같다.
/// ```
/// .gitignore              node_modules/ · .env · build/      (gitignore: false 면 없음)
/// .env                    DB_PASSWORD=…                      ← 세지 않는다
/// README.md               ## 실행 방법 · npm start
/// package.json            설정 파일
/// config/application.yml  5번째 줄 password: …              ← 비밀값 줄
/// src/main.js             시작 파일
/// node_modules/big/index.js  password = … · 700줄            ← .gitignore 로 빠진다
/// build/out.js            700줄                               ← .gitignore 로 빠진다
/// ```
abstract final class ProjectScanSample {
  /// 어떤 결과에도 나오면 안 되는 경로.
  static const excludedPaths = {'.env', 'node_modules/big/index.js', 'build/out.js'};

  /// [gitignore] 가 false 면 `.gitignore` 를 쓰지 않는다. 그때 `node_modules`·`build` 는 셀 수 있지만 `.env` 는 여전히 빠진다.
  static Future<void> write(Directory folder, {bool gitignore = true}) async {
    final long = List.filled(700, 'x = 1;').join('\n');
    final files = {
      if (gitignore) '.gitignore': 'node_modules/\n.env\nbuild/\n',
      '.env': 'DB_PASSWORD=env-sample-secret\n',
      'README.md': '# shop\n\n## 실행 방법\n\n```\nnpm start\n```\n',
      ...FakeProjectScan.at33Files,
      'node_modules/big/index.js': "const password = 'module-secret';\n$long\n",
      'build/out.js': '$long\n',
    };
    for (final MapEntry(key: path, value: text) in files.entries) {
      final file = File('${folder.path}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }
  }
}

/// [projectScanContract] 가 테스트마다 받는 준비물.
class ProjectScanFixture {
  ProjectScanFixture({
    required this.scan,
    required this.sampleProjectId,
    required this.noGitignoreProjectId,
    this.unknownProjectId = 'no-such-project',
  });

  final ProjectScan scan;

  /// [ProjectScanSample.write] 로 만든 폴더의 프로젝트.
  final String sampleProjectId;

  /// `ProjectScanSample.write(folder, gitignore: false)` 로 만든 폴더의 프로젝트.
  final String noGitignoreProjectId;

  final String unknownProjectId;
}

/// [ProjectScan] 구현이 계약을 지키는지 확인하는 테스트 묶음. [setUp] 은 테스트마다 불린다.
void projectScanContract(Future<ProjectScanFixture> Function() setUp) {
  /// 결과에 나오는 모든 경로.
  Iterable<String> allPaths(ScanReport r) => [
        for (final s in r.secretLines) s.path,
        ...r.largeFiles,
        ...r.longFiles,
        for (final f in r.filesToSend) f.path,
      ];

  test('AT-33: 설정 파일의 비밀값 줄 위치와 테스트 파일 0개가 보인다', () async {
    final f = await setUp();
    final r = await f.scan.scan(f.sampleProjectId);

    expect(r.projectId, f.sampleProjectId);
    expect(r.secretLines, contains(const SecretLine(path: 'config/application.yml', line: 5)));
    expect(r.testFileCount, 0);
    expect(r.hasCi, isFalse);
    expect(r.readmeHasRunSteps, isTrue);
    expect(r.gitignoreHasEnv, isTrue);
  });

  test('.gitignore 에 적힌 것과 .env 는 어디에도 나오지 않는다', () async {
    final f = await setUp();
    final r = await f.scan.scan(f.sampleProjectId);

    for (final path in allPaths(r)) {
      expect(ProjectScanSample.excludedPaths, isNot(contains(path)), reason: path);
      expect(path.startsWith('.git/'), isFalse, reason: path);
    }
  });

  test('.gitignore 가 없어도 .env 는 세지도 고르지도 않는다', () async {
    final f = await setUp();
    final r = await f.scan.scan(f.noGitignoreProjectId);

    expect(r.gitignoreHasEnv, isFalse);
    expect(allPaths(r), isNot(contains('.env')));
    expect(r.secretLines, contains(const SecretLine(path: 'config/application.yml', line: 5)));
  });

  test('보낼 파일: 5개 이하, 설정 → 시작 → 큰 파일 순, 비밀값 든 설정 파일과 시작 파일이 들어 있다', () async {
    final f = await setUp();
    final files = (await f.scan.scan(f.sampleProjectId)).filesToSend;

    expect(files.length, lessThanOrEqualTo(ScanReport.maxFilesToSend));
    final reasons = [for (final file in files) file.reason.index];
    expect(reasons, [...reasons]..sort(), reason: '고른 이유 순서');
    final byPath = {for (final file in files) file.path: file};
    expect(byPath['config/application.yml']?.reason, ScanFileReason.config);
    expect(byPath['src/main.js']?.reason, ScanFileReason.entry);
    expect(byPath['src/main.js']?.text, FakeProjectScan.at33Files['src/main.js']);
    for (final file in files) {
      expect(file.text.split('\n').length, lessThanOrEqualTo(ScanReport.maxLinesPerFile + 1), reason: file.path);
    }
  });

  test('경로는 프로젝트 폴더 기준 상대 경로이고 / 로 잇는다', () async {
    final f = await setUp();
    for (final path in allPaths(await f.scan.scan(f.sampleProjectId))) {
      expect(path, isNot(contains(r'\')), reason: path);
      expect(path.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(path) || path.split('/').contains('..'), isFalse,
          reason: path);
    }
  });

  test('없는 프로젝트면 ProjectNotFoundException', () async {
    final f = await setUp();
    await expectLater(f.scan.scan(f.unknownProjectId), throwsA(isA<ProjectNotFoundException>()));
  });
}
