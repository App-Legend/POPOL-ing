import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';

import 'catalog_view.dart';

/// [실행 점검] 결과. [ok] 면 알림으로, 아니면 카드에 빨간 글로 보인다.
typedef StaleCheckResult = ({bool ok, String message});

/// 환경 점검에서 걸린 것 하나를 홈 카드에 보일 한 줄로. 예: `node 18 이상 필요, 지금 16.20.0`, `Docker 가 꺼져 있어요`
///
/// 오래된 카드에는 [실행 점검]만 있어서, 무엇이 막았는지 여기서 바로 보여야 한다(PR #114 리뷰).
String envProblemText(EnvCheckResult r) {
  final name = switch (r.requirement) {
    CliRequirement(:final cli) => cli,
    DockerRequirement() => 'Docker',
    SdkRequirement(:final kind) => kind == SdkRequirement.xcode ? 'Xcode' : 'Android SDK',
  };
  final want = switch (r.requirement) {
    CliRequirement(version: final v?) => v.startsWith('>=') ? '${v.substring(2)} 이상' : v,
    _ => null,
  };
  return switch (r.status) {
    EnvStatus.passed => '$name 통과',
    EnvStatus.notInstalled => '$name 설치 안 됨',
    EnvStatus.versionMismatch => [
        '$name ${want ?? ''}'.trim(),
        '필요, 지금 ${r.foundVersion ?? '알 수 없음'}',
      ].join(' '),
    EnvStatus.daemonNotRunning => '$name 꺼짐',
    EnvStatus.checkFailed => '$name 버전을 읽지 못했어요',
  };
}

/// 오래된 프로젝트 실행 점검(FR-17): 환경 점검 → 전체 실행 → 기본 QA 를 차례로 한다.
///
/// 앞 단계에서 문제가 나오면 거기서 멈춘다. 도구가 없는데 전체 실행부터 하면 실패만 쌓여서.
/// 버전을 읽지 못한 것(checkFailed)도 막는다. 확인 못 한 걸 통과로 치면 "지금도 실행돼요"가 틀릴 수 있어서.
/// 점검이 통과하면 실행한 항목은 그대로 둔다(사용자가 [전체 종료]로 끈다).
Future<StaleCheckResult> runStaleCheck(Project project, {required EnvChecker env, required Orchestrator runner, required QaRunner qa}) async {
  final requires = project.config?.requires ?? const <Requirement>[];
  if (requires.isNotEmpty) {
    final problems = [for (final r in await env.check(requires)) if (r.status != EnvStatus.passed) envProblemText(r)];
    if (problems.isNotEmpty) return (ok: false, message: '환경 점검에서 막혀 실행하지 않았어요: ${problems.join(' · ')}');
  }
  final problem = runProblemText(await runner.runAll(project.id), stopping: false);
  if (problem != null) return (ok: false, message: '실행 점검: $problem');
  final run = await qa.runChecks(project.id, trigger: QaTrigger.staleCheck);
  // 진짜 QaRunner 가 아직 없어 가짜면 결과에 "샘플"을 붙인다(로그 탭 헬스체크와 같게). 가짜 통과가 진짜처럼 보이지 않게.
  final health = qa is FakeQaRunner ? '헬스체크(샘플)' : '헬스체크';
  if (run.failed > 0) return (ok: false, message: '실행은 됐지만 $health ${run.failed}개가 실패했어요.');
  final setup = run.needsSetup > 0 ? ', ${run.needsSetup}개는 설정 필요' : '';
  if (run.passed == 0) return (ok: true, message: setup.isEmpty ? '지금도 실행돼요. 검사할 주소가 없어 $health는 건너뛰었어요.' : '지금도 실행돼요. $health는 ${run.needsSetup}개 모두 설정 필요.');
  return (ok: true, message: '지금도 실행돼요. $health ${run.passed}개 통과$setup.');
}
