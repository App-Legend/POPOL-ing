import 'package:popoling_core/contracts.dart';

import 'code_check.dart';

/// C 의 규칙 검사([ProjectScan], #107)를 코드 점검 화면이 쓰는 모양([CodeCheckSource])으로 바꿔 준다.
///
/// - 같은 프로젝트는 한 번만 훑고, "앱이 확인" 줄·보낼 파일·가릴 줄이 그 한 번의 결과를 같이 쓴다
///   (보여 준 것과 보낸 것이 어긋나지 않게). 새로 훑으려면 [forget].
/// - 규칙 검사가 실패하면 예외 대신 빈 결과를 준다. 보낼 파일이 없으면 화면이 보내지 않는다.
class ProjectScanSource implements CodeCheckSource {
  // 비공개 이름 있는 매개변수(`{this._extras}`)는 팀 CI 의 Flutter 가 아직 모를 수 있어 일반 초기화로 쓴다
  // ignore: prefer_initializing_formals
  ProjectScanSource(this._scan, {Future<CheckExtras> Function(String projectId)? extras}) : _extras = extras;

  final ProjectScan _scan;
  final Future<CheckExtras> Function(String projectId)? _extras;
  final _reports = <String, Future<ScanReport?>>{};

  Future<ScanReport?> _report(String projectId) => _reports[projectId] ??= _scan.scan(projectId).then<ScanReport?>((r) => r).catchError((Object _) => null);

  @override
  void forget(String projectId) => _reports.remove(projectId);

  @override
  Future<List<CodeCheckFile>> filesToSend(String projectId) async =>
      [for (final f in (await _report(projectId))?.filesToSend ?? const <ScanFile>[]) CodeCheckFile(f.path, f.text)];

  @override
  Future<Set<String>> hiddenLines(String projectId) async => {for (final s in (await _report(projectId))?.secretLines ?? const <SecretLine>[]) '$s'};

  /// 앱이 세는 것이 있는 기준([CheckCriterion.appChecks])의 "앱이 확인" 줄과 그 상태(기획서 §2 상태 규칙, 12/08·12/09).
  ///
  /// 비밀값처럼 보이는 줄·git 이 추적 중인 `.env` 는 위험, `.gitignore`에 `.env` 없음·10MB 넘는 파일·README 실행 방법/테스트/CI 없음은 주의.
  /// 600줄 넘는 파일은 세지 않는다(12/09).
  @override
  Future<Map<CheckCriterion, List<AppFinding>>> appFindings(String projectId) async {
    final r = await _report(projectId);
    if (r == null) return {};
    AppFinding count(int n, String what, String unit, CheckLevel ifAny) =>
        n == 0 ? AppFinding('$what 없음', CheckLevel.good) : AppFinding('$what $n$unit', ifAny);
    AppFinding has(bool yes, String what) => AppFinding('$what ${yes ? '있음' : '없음'}', yes ? CheckLevel.good : CheckLevel.caution);
    return {
      CheckCriterion.security: [
        count(r.secretLines.length, '비밀값처럼 보이는 줄', '곳', CheckLevel.danger),
        has(r.gitignoreHasEnv, '.gitignore에 .env'),
        if (r.trackedEnvFiles.isNotEmpty) AppFinding('git에 올라가고 있는 .env 파일 ${r.trackedEnvFiles.length}개', CheckLevel.danger),
      ],
      CheckCriterion.memory: [
        count(r.largeFiles.length, '10MB 넘는 파일', '개', CheckLevel.caution),
        if (r.truncated) const AppFinding('파일이 많아 2만 개까지만 봤어요', CheckLevel.good),
      ],
      CheckCriterion.docs: [
        has(r.readmeHasRunSteps, 'README 실행 방법'),
        AppFinding('테스트 파일 ${r.testFileCount}개', r.testFileCount == 0 ? CheckLevel.caution : CheckLevel.good),
        has(r.hasCi, 'CI 설정'),
      ],
    };
  }

  /// README·앱이 아는 실행 정보는 `CheckExtrasBuilder.build` 가 만든다. 만드는 쪽이 없거나 실패하면 빈 재료.
  /// 커밋은 규칙 검사(ScanReport)에 아직 칸이 없어 빈 값이다. C 와 정한 뒤 잇는다.
  @override
  Future<CheckExtras> extras(String projectId) async {
    try {
      return await _extras?.call(projectId) ?? const CheckExtras();
    } on Object {
      return const CheckExtras();
    }
  }
}
