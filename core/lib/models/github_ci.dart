/// GitHub 로그인과 PR 의 CI 결과(FR-20). `GitHubCi` 가 주고받는다.
library;

/// CI 결과. 화면에는 `통과`·`실패`·`도는 중`·`CI 없음` 글자와 함께 보인다.
enum CiState { passed, failed, running, none }

/// CI 의 단계 하나(GitHub check run, 예: `analyze`, `test (runner)`).
class CiJob {
  const CiJob({required this.name, required this.state, this.duration, required this.url, this.id});

  /// GitHub check run 번호. GitHub Actions 단계면 job 번호와 같아 로그를 읽을 때 쓴다. 모르면 null.
  final int? id;

  final String name;
  final CiState state;

  /// 끝나지 않았거나 시작 시각을 모르면 null.
  final Duration? duration;

  /// GitHub 에서 이 단계를 보는 주소.
  final String url;
}

/// GitHub 가 실패 단계에 붙인 오류 표시(annotation). 예: `runner/test/login_test.dart:42`
class CiAnnotation {
  const CiAnnotation({required this.path, this.line, required this.message});

  final String path;

  /// 줄 번호. 모르면 null.
  final int? line;
  final String message;
}

/// 실패한 단계 하나의 근거(AI-05 CI 원인 분석의 재료).
class CiJobLog {
  const CiJobLog({required this.job, this.annotations = const [], this.lines});

  final CiJob job;
  final List<CiAnnotation> annotations;

  /// 로그 끝부분(오류가 난 곳까지). 읽지 못했으면(GitHub Actions 가 아닌 CI, 연결 끊김 등) null.
  final List<String>? lines;
}

/// 열린 PR 하나와 그 CI 결과.
class PullCi {
  const PullCi({
    required this.number,
    required this.title,
    required this.head,
    required this.base,
    required this.url,
    required this.state,
    this.duration,
    this.jobs = const [],
    this.headSha = '',
  });

  final int number;
  final String title;

  /// 합칠 브랜치. 예: `feat/github-ci`
  final String head;

  /// 합쳐질 브랜치. 예: `dev`
  final String base;

  /// GitHub 에서 PR 을 보는 주소.
  final String url;

  /// 단계들로 계산한 전체 결과([ciStateOf]).
  final CiState state;

  /// 가장 이른 시작부터 가장 늦은 끝까지. 도는 중이거나 단계가 없으면 null.
  final Duration? duration;
  final List<CiJob> jobs;

  /// CI 를 돌린 커밋. 합칠 때 함께 보내, 그 사이 새 커밋이 올라왔으면 GitHub 가 거절하게 한다.
  final String headSha;
}

/// PR 합치기 결과.
enum MergeOutcome {
  /// GitHub 에서 합쳤다.
  merged,

  /// 합칠 수 없다(CI 미통과, 필요한 승인·브랜치 규칙, 초안, 충돌 등). [MergeResult.message] 에 이유.
  blocked,

  /// 화면에서 본 뒤 PR 에 새 커밋이 올라왔다. 다시 확인해야 한다.
  changed,

  /// 연동하지 않았거나 토큰이 만료됐다. 다시 연동해야 한다.
  noAccess,

  /// 합쳐졌는지 모른다(요청 뒤 연결이 끊김, GitHub 5xx). 목록을 다시 확인해야 한다.
  unknown,
}

class MergeResult {
  const MergeResult(this.outcome, {this.message});

  final MergeOutcome outcome;

  /// 화면에 그대로 보여 줄 수 있는 이유(GitHub 가 준 글 포함). 비밀값은 들어가지 않는다.
  final String? message;
}

/// 단계들의 결과로 PR 전체 결과를 정한다. 실패가 하나라도 있으면 실패, 도는 중이 있으면 도는 중,
/// 단계가 없으면 CI 없음, 모두 통과면 통과.
CiState ciStateOf(List<CiJob> jobs) {
  if (jobs.isEmpty) return CiState.none;
  if (jobs.any((j) => j.state == CiState.failed)) return CiState.failed;
  if (jobs.any((j) => j.state == CiState.running)) return CiState.running;
  return CiState.passed;
}

/// CI 결과를 볼 수 없는 이유.
enum CiUnavailableReason {
  /// 원격(origin)이 없거나 GitHub 주소가 아니다.
  notGitHub,

  /// GitHub 에 로그인하지 않았다.
  loggedOut,

  /// 로그인이 만료됐거나 이 저장소를 볼 권한이 없다.
  noAccess,

  /// 인터넷에 연결되지 않았다.
  offline,

  /// GitHub 요청 한도를 넘었다. 다시 로그인해도 풀리지 않고 시간이 지나면 풀린다.
  rateLimited,
}

/// `GitHubCi.pullRequests` 의 결과.
sealed class CiReport {
  const CiReport();
}

/// 열린 PR(최근순 최대 10개)과 CI 결과.
final class CiPulls extends CiReport {
  const CiPulls(this.pulls);

  final List<PullCi> pulls;
}

/// 결과를 볼 수 없다. 화면은 [reason] 에 맞는 안내를 한 줄 보여 준다.
final class CiUnavailable extends CiReport {
  const CiUnavailable(this.reason);

  final CiUnavailableReason reason;
}

/// 진행 중인 디바이스 로그인. 사용자는 [verificationUri] 에서 [userCode] 를 넣고 [허용]을 누른다.
class DeviceLogin {
  const DeviceLogin({
    required this.userCode,
    required this.verificationUri,
    required this.expiresAt,
    required this.interval,
    required this.deviceCode,
  });

  /// 화면에 보여 줄 코드. 예: `WDJB-MJHT`
  final String userCode;
  final String verificationUri;
  final DateTime expiresAt;

  /// 허용됐는지 다시 물어보는 간격.
  final Duration interval;

  /// 구현이 쓰는 값. 화면·로그에 보이지 않는다.
  final String deviceCode;

  @override
  String toString() => 'DeviceLogin($userCode)';
}

/// 로그인이 끝나지 못한 이유.
enum LoginFailure {
  denied,
  expired,
  cancelled,
  offline,

  /// GitHub 가 로그인 요청 자체를 받지 않았다(Device Flow 꺼짐, Client ID 틀림 등). [GitHubLoginFailed.code] 에 GitHub 의 오류 이름.
  rejected,
}

/// 로그인 실패. 메시지에 토큰이나 코드를 넣지 않는다.
class GitHubLoginFailed implements Exception {
  const GitHubLoginFailed(this.reason, {this.code});

  final LoginFailure reason;

  /// GitHub 가 준 오류 이름(예: `device_flow_disabled`). 원인을 찾기 쉽게 화면에 함께 보인다. 비밀값은 들어가지 않는다.
  final String? code;

  @override
  String toString() => 'GitHubLoginFailed(${reason.name}${code == null ? '' : ', $code'})';
}
