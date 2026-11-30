import '../contracts/project_repository.dart';
import '../contracts/project_scan.dart';
import '../models/project_scan.dart';

/// [ProjectScan] 의 가짜 구현. 파일을 읽지 않고 [reports] 에 넣어 둔 결과를 돌려준다.
///
/// 넣어 두지 않은 프로젝트는 아무것도 없는 결과(비밀값 0, 테스트 0, 보낼 파일 없음)로 답한다.
/// ```dart
/// final scan = FakeProjectScan(projects, reports: {'shop': FakeProjectScan.at33Report('shop')});
/// ```
class FakeProjectScan implements ProjectScan {
  FakeProjectScan(this._projects, {Map<String, ScanReport> reports = const {}, DateTime Function()? clock})
      : reports = {...reports},
        _clock = clock ?? DateTime.now;

  final ProjectRepository _projects;
  final DateTime Function() _clock;

  /// 프로젝트 ID → 결과. 테스트 중에 바꿔도 된다.
  final Map<String, ScanReport> reports;

  @override
  Future<ScanReport> scan(String projectId) async {
    await _projects.getProject(projectId); // 없으면 ProjectNotFoundException
    return reports[projectId] ?? ScanReport(projectId: projectId, scannedAt: _clock());
  }

  /// AT-33 샘플(설정 파일에 DB 비밀번호, 테스트 없음)을 훑은 결과.
  /// `package:popoling_core/testing.dart` 의 `ProjectScanSample` 이 폴더에 쓰는 파일과 같다.
  ///
  /// [gitignore] 가 false 면 `.gitignore` 가 없는 같은 폴더다(`.env` 는 그래도 빠진다).
  static ScanReport at33Report(String projectId, {bool gitignore = true, DateTime? at}) => ScanReport(
        projectId: projectId,
        scannedAt: at ?? DateTime(2026, 11, 29, 15),
        secretLines: const [SecretLine(path: 'config/application.yml', line: 5)],
        gitignoreHasEnv: gitignore,
        readmeHasRunSteps: true,
        testFileCount: 0,
        hasCi: false,
        filesToSend: const [
          ScanFile(path: 'package.json', text: _packageJson, reason: ScanFileReason.config),
          ScanFile(path: 'config/application.yml', text: _applicationYml, reason: ScanFileReason.config),
          ScanFile(path: 'src/main.js', text: _mainJs, reason: ScanFileReason.entry),
        ],
      );

  /// 샘플 파일 내용. `ProjectScanSample` 이 폴더에 같은 내용을 쓴다.
  static const at33Files = {
    'package.json': _packageJson,
    'config/application.yml': _applicationYml,
    'src/main.js': _mainJs,
  };

  static const _packageJson = '{\n  "name": "shop",\n  "scripts": { "start": "node src/main.js" }\n}\n';
  static const _applicationYml = 'spring:\n  datasource:\n    url: jdbc:mysql://localhost:3306/shop\n    username: shop\n'
      '    password: s3cret-sample\n';
  static const _mainJs = "const express = require('express');\nexpress().listen(3000);\n";
}
