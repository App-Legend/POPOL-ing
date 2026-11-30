import '../models/github_ci.dart';

/// GitHub 로그인과 PR 의 CI 결과(FR-20).
///
/// - 진짜 구현: A (`runner/`)
/// - 쓰는 곳: A(Git 탭 'PR과 CI', AI-05 원인 분석 #97, PR 합치기)
///
/// 지켜야 할 약속. `package:popoling_core/testing.dart` 의 [gitHubCiContract] 로 확인한다.
/// - 로그인은 OAuth 디바이스 로그인이고 권한은 `repo` 다(기획서 §16의 9번).
/// - 토큰은 OS 보안 저장소에만 둔다. 화면·로그·예외 메시지에 넣지 않는다.
/// - [pullRequests] 는 연결 실패·권한 없음도 예외 대신 [CiUnavailable] 로 돌려준다.
/// - 내 컴퓨터의 저장소는 바꾸지 않는다(원격 주소만 읽는다). 합치기는 GitHub 에서만 한다.
abstract interface class GitHubCi {
  /// 로그인할 수 있는가. OAuth 앱을 등록하기 전(Client ID 없음)이면 false 다.
  bool get canLogin;

  /// 로그인한 GitHub 이름. 로그인하지 않았으면 null.
  Future<String?> account();

  /// 디바이스 로그인을 시작한다. 화면은 받은 코드를 보여 준다.
  Future<DeviceLogin> startLogin();

  /// 사용자가 브라우저에서 [허용]할 때까지 기다렸다가 GitHub 이름을 돌려준다.
  /// 거절·만료·[cancelLogin]·연결 실패는 [GitHubLoginFailed] 로 끝나고 로그인되지 않는다.
  Future<String> finishLogin(DeviceLogin login);

  /// 기다리던 [finishLogin] 을 `cancelled` 로 끝낸다.
  void cancelLogin();

  /// 저장한 토큰을 지운다.
  Future<void> logout();

  /// [folder] 저장소의 열린 PR(최근순 최대 10개)과 CI 결과.
  Future<CiReport> pullRequests(String folder);

  /// [pull] 의 실패한 단계(최대 5개)마다 오류 표시와 로그 끝부분(AI-05, #97). 통과·도는 중 단계는 읽지 않는다.
  /// 예외 대신 읽지 못한 칸을 비워(`lines: null`) 돌려준다. 토큰은 넣지 않는다.
  Future<List<CiJobLog>> failedJobLogs(String folder, PullCi pull);

  /// [pull] 을 GitHub 에서 합친다(FR-20, AT-32). 확인 창은 부르는 쪽이 띄운다.
  /// CI 가 통과하지 않았거나 [PullCi.headSha] 를 모르는 PR 은 GitHub 에 묻지 않고 [MergeOutcome.blocked]. [PullCi.headSha] 를 함께 보내
  /// 그 사이 새 커밋이 올라왔으면 [MergeOutcome.changed]. 내 컴퓨터 저장소는 바꾸지 않는다. 예외 대신 결과로 돌려준다.
  Future<MergeResult> merge(String folder, PullCi pull);
}
