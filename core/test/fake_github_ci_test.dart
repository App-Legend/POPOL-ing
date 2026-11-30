import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/testing.dart';

CiJob job(CiState s) => CiJob(name: 'j', state: s, url: 'https://github.com/a/b');

void main() {
  group('FakeGitHubCi', () {
    gitHubCiContract(() async {
      final ci = FakeGitHubCi();
      return GitHubCiFixture(
        ci: ci,
        folder: '/repo',
        denyNextLogin: () async => ci.loginFails = LoginFailure.denied,
        passedPull: const PullCi(number: 3, title: 't', head: 'feat/x', base: 'dev', url: 'u', state: CiState.passed, headSha: 'abc'),
      );
    });

    test('합친 PR 을 기억하고, mergeReply 로 결과를 꾸밀 수 있다', () async {
      final ci = FakeGitHubCi(user: 'u');
      const pull = PullCi(number: 3, title: 't', head: 'h', base: 'b', url: 'u', state: CiState.passed, headSha: 'abc');
      expect((await ci.merge('/r', pull)).outcome, MergeOutcome.merged);
      expect(ci.merged, [3]);
      ci.mergeReply = const MergeResult(MergeOutcome.changed);
      expect((await ci.merge('/r', pull)).outcome, MergeOutcome.changed);
    });

    test('withSamples 의 실패한 PR 은 실패 단계의 로그와 오류 표시를 준다', () async {
      final ci = FakeGitHubCi.withSamples();
      final pull = ((await ci.pullRequests('/r')) as CiPulls).pulls.firstWhere((p) => p.state == CiState.failed);
      final logs = await ci.failedJobLogs('/r', pull);
      expect(logs.map((l) => l.job.name), ['test (runner)']);
      expect(logs.single.annotations.single.path, 'runner/test/login_test.dart');
      expect(logs.single.annotations.single.line, 42);
      expect(logs.single.lines, isNotEmpty);
    });

    test('jobLogs 로 PR 번호별 로그를 꾸밀 수 있다', () async {
      final ci = FakeGitHubCi(user: 'u', jobLogs: {
        5: [CiJobLog(job: job(CiState.failed), lines: null)],
      });
      const pull = PullCi(number: 5, title: 't', head: 'h', base: 'b', url: 'u', state: CiState.failed);
      expect((await ci.failedJobLogs('/r', pull)).single.lines, isNull);
    });

    test('withSamples 는 로그인 상태이고 실패·도는 중 PR 을 준다', () async {
      final ci = FakeGitHubCi.withSamples();
      expect(await ci.account(), isNotNull);
      final r = await ci.pullRequests('/any') as CiPulls;
      expect(r.pulls.map((p) => p.state), [CiState.failed, CiState.running]);
      expect(r.pulls.first.jobs.map((j) => j.name), ['analyze', 'test (runner)']);
      expect(ci.pullCalls, 1);
    });
  });

  group('ciStateOf', () {
    test('비었으면 CI 없음', () => expect(ciStateOf(const []), CiState.none));
    test('모두 통과면 통과', () => expect(ciStateOf([job(CiState.passed), job(CiState.passed)]), CiState.passed));
    test('도는 중이 있으면 도는 중', () => expect(ciStateOf([job(CiState.running), job(CiState.passed)]), CiState.running));
    test('실패가 있으면 실패', () => expect(ciStateOf([job(CiState.failed), job(CiState.running)]), CiState.failed));
  });
}
