import 'package:flutter_test/flutter_test.dart';

import '../contracts/github_ci.dart';
import '../models/github_ci.dart';

/// [gitHubCiContract] 가 테스트마다 받는 준비물.
/// 진짜 구현 테스트에서는 `HttpServer.bind` 로 띄운 가짜 GitHub 와 GitHub 원격을 가진 임시 저장소를 쓴다.
class GitHubCiFixture {
  GitHubCiFixture({required this.ci, required this.folder, required this.denyNextLogin, required this.passedPull});

  /// 로그인하지 않은 상태로 만든 구현.
  final GitHubCi ci;

  /// 원격이 GitHub 인 저장소 폴더.
  final String folder;

  /// 다음 로그인에서 사용자가 [허용] 대신 거절한 것처럼 꾸민다.
  final Future<void> Function() denyNextLogin;

  /// [folder] 저장소의 CI 가 통과한 열린 PR(합치면 GitHub 가 받아 주는 것).
  final PullCi passedPull;
}

/// [GitHubCi] 구현이 계약을 지키는지 확인하는 테스트 묶음. [setUp] 은 테스트마다 불린다.
void gitHubCiContract(Future<GitHubCiFixture> Function() setUp) {
  test('로그인 전에는 account 가 null 이고 PR 은 loggedOut', () async {
    final f = await setUp();
    expect(await f.ci.account(), isNull);
    expect(await f.ci.pullRequests(f.folder),
        isA<CiUnavailable>().having((r) => r.reason, 'reason', CiUnavailableReason.loggedOut));
  });

  test('로그인하면 이름이 생기고 PR 결과를 돌려준다', () async {
    final f = await setUp();
    final name = await f.ci.finishLogin(await f.ci.startLogin());
    expect(await f.ci.account(), name);
    expect(await f.ci.pullRequests(f.folder), isA<CiPulls>());
  });

  test('거절하면 GitHubLoginFailed(denied) 이고 로그인되지 않는다', () async {
    final f = await setUp();
    await f.denyNextLogin();
    await expectLater(f.ci.finishLogin(await f.ci.startLogin()),
        throwsA(isA<GitHubLoginFailed>().having((e) => e.reason, 'reason', LoginFailure.denied)));
    expect(await f.ci.account(), isNull);
  });

  test('로그아웃하면 다시 loggedOut', () async {
    final f = await setUp();
    await f.ci.finishLogin(await f.ci.startLogin());
    await f.ci.logout();
    expect(await f.ci.account(), isNull);
    expect(await f.ci.pullRequests(f.folder),
        isA<CiUnavailable>().having((r) => r.reason, 'reason', CiUnavailableReason.loggedOut));
  });

  test('합치기: 로그인 전이면 noAccess, CI 가 통과하지 않은 PR 은 blocked 이고 GitHub 에 요청하지 않는다', () async {
    final f = await setUp();
    expect((await f.ci.merge(f.folder, f.passedPull)).outcome, MergeOutcome.noAccess);
    await f.ci.finishLogin(await f.ci.startLogin());
    final failed = PullCi(number: f.passedPull.number, title: 't', head: 'h', base: 'b', url: 'u', state: CiState.failed, headSha: f.passedPull.headSha);
    expect((await f.ci.merge(f.folder, failed)).outcome, MergeOutcome.blocked);
  });

  test('합치기: 로그인했고 CI 가 통과한 PR 은 merged', () async {
    final f = await setUp();
    await f.ci.finishLogin(await f.ci.startLogin());
    expect((await f.ci.merge(f.folder, f.passedPull)).outcome, MergeOutcome.merged);
  });

  test('CI 가 통과한 PR 은 failedJobLogs 가 비어 있다', () async {
    final f = await setUp();
    await f.ci.finishLogin(await f.ci.startLogin());
    expect(await f.ci.failedJobLogs(f.folder, f.passedPull), isEmpty);
  });
}
