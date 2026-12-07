import 'package:popoling_core/contracts.dart';

import 'code_check.dart';

/// C 의 규칙 검사([ProjectScan], #107)를 코드 점검 화면이 쓰는 모양([CodeCheckSource])으로 바꿔 준다.
///
/// - 같은 프로젝트는 한 번만 훑고, "앱이 확인" 줄·보낼 파일·가릴 줄이 그 한 번의 결과를 같이 쓴다
///   (보여 준 것과 보낸 것이 어긋나지 않게). 새로 훑으려면 [forget].
/// - 규칙 검사가 실패하면 예외 대신 빈 결과를 준다. 보낼 파일이 없으면 화면이 보내지 않는다.
class ProjectScanSource implements CodeCheckSource {
  ProjectScanSource(this._scan);

  final ProjectScan _scan;
  final _reports = <String, Future<ScanReport?>>{};

  Future<ScanReport?> _report(String projectId) => _reports[projectId] ??= _scan.scan(projectId).then<ScanReport?>((r) => r).catchError((Object _) => null);

  @override
  void forget(String projectId) => _reports.remove(projectId);

  @override
  Future<List<CodeCheckFile>> filesToSend(String projectId) async =>
      [for (final f in (await _report(projectId))?.filesToSend ?? const <ScanFile>[]) CodeCheckFile(f.path, f.text)];

  @override
  Future<Set<String>> hiddenLines(String projectId) async => {for (final s in (await _report(projectId))?.secretLines ?? const <SecretLine>[]) '$s'};

  @override
  Future<Map<CheckCriterion, List<String>>> appFindings(String projectId) async {
    final r = await _report(projectId);
    if (r == null) return {};
    String count(int n, String what, String unit) => n == 0 ? '$what 없음' : '$what $n$unit';
    String has(bool yes, String what) => '$what ${yes ? '있음' : '없음'}';
    return {
      CheckCriterion.config: [
        count(r.secretLines.length, '비밀값처럼 보이는 줄', '곳'),
        has(r.gitignoreHasEnv, '.gitignore에 .env'),
        if (r.trackedEnvFiles.isNotEmpty) 'git에 올라가고 있는 .env 파일 ${r.trackedEnvFiles.length}개',
      ],
      CheckCriterion.quality: [
        count(r.longFiles.length, '600줄 넘는 파일', '개'),
        count(r.largeFiles.length, '10MB 넘는 파일', '개'),
        if (r.truncated) '파일이 많아 2만 개까지만 봤어요',
      ],
      CheckCriterion.release: [has(r.readmeHasRunSteps, 'README 실행 방법'), '테스트 파일 ${r.testFileCount}개', has(r.hasCi, 'CI 설정')],
    };
  }
}
