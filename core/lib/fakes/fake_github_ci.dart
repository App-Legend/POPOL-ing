import '../contracts/github_ci.dart';
import '../models/github_ci.dart';

/// [GitHubCi] 의 가짜 구현. GitHub 에 연결하지 않는다.
///
/// [reports] 에 넣은 폴더는 그 결과를, 없는 폴더는 로그인했으면 빈 PR 목록을 돌려준다.
/// [loginFails] 를 정하면 다음 로그인이 그 이유로 실패한다(한 번만).
class FakeGitHubCi implements GitHubCi {
  FakeGitHubCi({this.user, Map<String, CiReport> reports = const {}, this.loginFails, this.canLogin = true, Map<int, List<CiJobLog>> jobLogs = const {}})
      : reports = {...reports},
        jobLogs = {...jobLogs};

  /// 로그인 상태이고 모든 폴더에 실패한 PR 하나와 도는 중인 PR 하나를 준다(데모 모드).
  factory FakeGitHubCi.withSamples() => FakeGitHubCi(user: 'demo-user', reports: const {}).._samples = true;

  String? user;
  final Map<String, CiReport> reports;
  LoginFailure? loginFails;

  /// PR 번호별 [failedJobLogs] 결과. 없으면 실패 단계마다 로그를 못 읽은 것으로 준다.
  final Map<int, List<CiJobLog>> jobLogs;

  @override
  final bool canLogin;

  /// [pullRequests] 를 부른 횟수(화면 테스트용).
  int pullCalls = 0;

  /// [cancelLogin] 을 부른 횟수(화면 테스트용).
  int cancelCalls = 0;

  /// 합친 PR 번호(화면 테스트용).
  final merged = <int>[];

  /// 정하면 CI 가 통과한 PR 의 합치기가 이 결과로 끝난다.
  MergeResult? mergeReply;

  var _samples = false;

  @override
  Future<String?> account() async => user;

  @override
  Future<DeviceLogin> startLogin() async => DeviceLogin(
        userCode: 'WDJB-MJHT',
        verificationUri: 'https://github.com/login/device',
        expiresAt: DateTime.now().add(const Duration(minutes: 15)),
        interval: Duration.zero,
        deviceCode: 'fake',
      );

  @override
  Future<String> finishLogin(DeviceLogin login) async {
    final fail = loginFails;
    if (fail != null) {
      loginFails = null;
      throw GitHubLoginFailed(fail);
    }
    return user = 'demo-user';
  }

  @override
  void cancelLogin() => cancelCalls++;

  @override
  Future<void> logout() async => user = null;

  @override
  Future<MergeResult> merge(String folder, PullCi pull) async {
    if (user == null) return const MergeResult(MergeOutcome.noAccess);
    if (pull.state != CiState.passed) return const MergeResult(MergeOutcome.blocked, message: 'CI가 통과한 PR만 합칠 수 있어요');
    if (pull.headSha.isEmpty) return const MergeResult(MergeOutcome.blocked, message: '확인한 커밋을 몰라 합칠 수 없어요');
    final reply = mergeReply ?? const MergeResult(MergeOutcome.merged);
    if (reply.outcome == MergeOutcome.merged) merged.add(pull.number);
    return reply;
  }

  @override
  Future<List<CiJobLog>> failedJobLogs(String folder, PullCi pull) async {
    if (_samples && pull.number == 12) return _sampleLogs;
    return jobLogs[pull.number] ??
        [for (final j in pull.jobs.where((j) => j.state == CiState.failed).take(5)) CiJobLog(job: j)];
  }

  @override
  Future<CiReport> pullRequests(String folder) async {
    pullCalls++;
    if (user == null) return const CiUnavailable(CiUnavailableReason.loggedOut);
    if (_samples) return _sample;
    return reports[folder] ?? const CiPulls([]);
  }
}

const _sample = CiPulls([
  PullCi(
    number: 12,
    title: '로그인 화면 추가',
    head: 'feat/login',
    base: 'dev',
    url: 'https://github.com/my-team/my-team-project/pull/12',
    state: CiState.failed,
    duration: Duration(minutes: 3, seconds: 12),
    jobs: [
      CiJob(name: 'analyze', state: CiState.passed, duration: Duration(seconds: 42), url: 'https://github.com/my-team/my-team-project/pull/12/checks'),
      CiJob(name: 'test (runner)', state: CiState.failed, duration: Duration(minutes: 2, seconds: 30), url: 'https://github.com/my-team/my-team-project/pull/12/checks'),
    ],
  ),
  PullCi(
    number: 11,
    title: '주문 API 연결',
    head: 'feat/order-api',
    base: 'dev',
    url: 'https://github.com/my-team/my-team-project/pull/11',
    state: CiState.running,
    jobs: [
      CiJob(name: 'analyze', state: CiState.passed, duration: Duration(seconds: 38), url: 'https://github.com/my-team/my-team-project/pull/11/checks'),
      CiJob(name: 'test (runner)', state: CiState.running, url: 'https://github.com/my-team/my-team-project/pull/11/checks'),
    ],
  ),
]);

const _sampleLogs = [
  CiJobLog(
    job: CiJob(name: 'test (runner)', state: CiState.failed, duration: Duration(minutes: 2, seconds: 30), url: 'https://github.com/my-team/my-team-project/pull/12/checks'),
    annotations: [CiAnnotation(path: 'runner/test/login_test.dart', line: 42, message: "Expected: '로그인'  Actual: ''")],
    lines: [
      '00:12 +41: 로그인 화면 [로그인] 버튼을 보여 준다',
      '00:12 +41 -1: 로그인 화면 [로그인] 버튼을 보여 준다 [E]',
      '  Expected: exactly one matching candidate',
      '    Actual: _TextWidgetFinder:<Found 0 widgets with text "로그인": []>',
      '  package:flutter_test  expect',
      '  runner/test/login_test.dart 42:7  main.<fn>',
      '00:13 +52 -1: Some tests failed.',
      '##[error]Process completed with exit code 1.',
    ],
  ),
];
