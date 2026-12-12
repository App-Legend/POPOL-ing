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
    AppFinding count(int n, String what, String unit, CheckLevel ifAny, [String? why]) =>
        n == 0 ? AppFinding('$what 없음', CheckLevel.good) : AppFinding('$what $n$unit', ifAny, why: why);
    AppFinding has(bool yes, String what, [String? why]) => AppFinding('$what ${yes ? '있음' : '없음'}', yes ? CheckLevel.good : CheckLevel.caution, why: why);
    return {
      CheckCriterion.security: [
        count(r.secretLines.length, '비밀값처럼 보이는 줄', '곳', CheckLevel.danger,
            '코드에 비밀번호나 API 키가 그대로 적혀 있으면 GitHub에 올리는 순간 누구나 볼 수 있어요. 키가 노출되면 요금이 청구되거나 계정을 도용당할 수 있어요.'),
        has(r.gitignoreHasEnv, '.gitignore에 .env',
            '.env에는 키와 비밀번호가 들어 있어요. .gitignore에 적혀 있지 않으면 실수로 GitHub에 올라가기 쉬워요.'),
        if (r.trackedEnvFiles.isNotEmpty) AppFinding('git에 올라가고 있는 .env 파일 ${r.trackedEnvFiles.length}개', CheckLevel.danger,
              why: 'git이 이미 .env를 기록하고 있어서, GitHub에 올리면 그 안의 키가 공개돼요. 올린 뒤에 파일을 지워도 기록에 남으니 키를 새로 발급해야 해요.'),
      ],
      CheckCriterion.memory: [
        count(r.largeFiles.length, '10MB 넘는 파일', '개', CheckLevel.caution,
            '큰 파일은 저장소를 무겁게 하고, 코드가 읽거나 올릴 때 메모리를 많이 써서 앱이 느려질 수 있어요.'),
        if (r.truncated) const AppFinding('파일이 많아 2만 개까지만 봤어요', CheckLevel.good),
      ],
      CheckCriterion.docs: [
        has(r.readmeHasRunSteps, 'README 실행 방법', '실행 방법이 없으면 처음 보는 팀원이나 평가하는 사람이 앱을 어떻게 켜는지 몰라요.'),
        AppFinding('테스트 파일 ${r.testFileCount}개', r.testFileCount == 0 ? CheckLevel.caution : CheckLevel.good,
            why: '테스트가 없으면 코드를 고칠 때마다 다른 기능이 망가졌는지 사람이 직접 눌러 봐야 해요.'),
        has(r.hasCi, 'CI 설정', 'CI가 없으면 코드를 올릴 때 자동으로 확인해 주는 곳이 없어서, 깨진 코드가 그대로 합쳐질 수 있어요.'),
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
