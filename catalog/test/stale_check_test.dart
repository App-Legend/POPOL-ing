import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_catalog/src/stale_check.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';

EnvCheckResult r(Requirement req, EnvStatus status, {String? found}) => EnvCheckResult(requirement: req, status: status, foundVersion: found);

void main() {
  group('envProblemText (PR #114 리뷰 1)', () {
    test('무엇이 문제인지 항목마다 쓴다', () {
      expect(envProblemText(r(const CliRequirement('node', version: '>=18'), EnvStatus.versionMismatch, found: '16.20.0')), 'node 18 이상 필요, 지금 16.20.0');
      expect(envProblemText(r(const CliRequirement('java'), EnvStatus.notInstalled)), 'java 설치 안 됨');
      expect(envProblemText(r(const DockerRequirement(), EnvStatus.daemonNotRunning)), 'Docker 꺼짐');
      expect(envProblemText(r(const DockerRequirement(), EnvStatus.notInstalled)), 'Docker 설치 안 됨');
      expect(envProblemText(r(const CliRequirement('java'), EnvStatus.checkFailed)), 'java 버전을 읽지 못했어요');
      expect(envProblemText(r(const CliRequirement('node', version: '20.x'), EnvStatus.versionMismatch, found: '22.3.0')), 'node 20.x 필요, 지금 22.3.0');
      expect(envProblemText(r(const SdkRequirement(SdkRequirement.android), EnvStatus.notInstalled)), 'Android SDK 설치 안 됨');
      expect(envProblemText(r(const SdkRequirement(SdkRequirement.xcode), EnvStatus.notInstalled)), 'Xcode 설치 안 됨');
    });
  });

  group('runStaleCheck', () {
    final repo = FakeProjectRepository.withSamples();

    test('막히면 이유를 그대로 보여 주고 실행하지 않는다', () async {
      final runner = FakeOrchestrator(repo);
      final result = await runStaleCheck(SampleProjects.shopClone, env: FakeEnvChecker(dockerRunning: false), runner: runner, qa: FakeQaRunner(repo));
      expect(result.ok, isFalse);
      expect(result.message, '환경 점검에서 막혀 실행하지 않았어요: node 설치 안 됨 · Docker 꺼짐');
      expect(runner.stateOf(const ItemRef(projectId: 'shop-clone', serviceId: 'web')), isNot(ItemState.running));
    });

    test('헬스체크 중 설정 필요가 있으면 개수를 덧붙인다 (PR #114 리뷰 2)', () async {
      final result = await runStaleCheck(SampleProjects.myTeamProject, env: FakeEnvChecker(installed: {'node': '22.3.0', 'java': '17.0.9'}), runner: FakeOrchestrator(repo), qa: FakeQaRunner(repo));
      expect(result.ok, isTrue);
      expect(result.message, endsWith('통과, 1개는 설정 필요.'));
    });
  });
}
