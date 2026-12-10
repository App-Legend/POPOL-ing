import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_ai/src/ci_failure_analysis.dart';
import 'package:popoling_ai/src/failure_analysis.dart' show Likelihood;
import 'package:popoling_core/models.dart';

const job = CiJob(id: 11, name: 'test (runner)', state: CiState.failed, url: 'u');
const pull = PullCi(number: 12, title: '로그인 화면 추가', head: 'feat/login', base: 'dev', url: 'u', state: CiState.failed, jobs: [job]);

CiFailureInput input({List<String>? lines = const ['FAIL login', '##[error]exit 1']}) => CiFailureInput(pull: pull, logs: [
      CiJobLog(job: job, annotations: const [CiAnnotation(path: 'runner/test/login_test.dart', line: 42, message: 'Expected 1')], lines: lines),
    ]);

void main() {
  test('보낼 글에 PR·단계·번호 붙은 오류 표시와 로그가 들어간다', () {
    final p = input().prompt;
    expect(p, contains('#12 로그인 화면 추가'));
    expect(p, contains('[실패한 단계] test (runner)'));
    expect(p, contains('#A1 runner/test/login_test.dart:42 Expected 1'));
    expect(p, contains('#L1 FAIL login'));
    expect(p, contains('#L2 ##[error]exit 1'));
  });

  test('로그를 못 읽으면 그렇게 적고, 보낸 것 요약에서 뺀다', () {
    final i = input(lines: null);
    expect(i.prompt, contains('로그를 읽지 못했어요'));
    expect(i.sentSummary, '실패한 단계 1개, 오류 표시 1개');
    expect(input().sentSummary, '실패한 단계 1개, 오류 표시 1개, 로그 2줄(비밀값 가림)');
  });

  test('번호로 고른 근거를 실제 값으로 바꾸고, 없는 번호는 무시한다', () {
    final c = parseCiFailure(
        '```json\n{"candidates":[{"cause":"버튼 글자가 비어요","likelihood":"high","annotations":[1,9],"logs":[1,7],"fixes":["a","b"]}]}\n```', input())!;
    expect(c.single.cause, '버튼 글자가 비어요');
    expect(c.single.likelihood, Likelihood.high);
    expect(c.single.annotations.single.path, 'runner/test/login_test.dart');
    expect(c.single.logLines, ['FAIL login']);
    expect(c.single.fixes, ['a', 'b']);
  });

  test('근거가 없는 후보는 빼고, 가능성 높음을 앞으로, 3개까지', () {
    final c = parseCiFailure(
        '{"candidates":[{"cause":"x","likelihood":"possible","logs":[2]},{"cause":"근거없음","likelihood":"high","logs":[99]},'
        '{"cause":"y","likelihood":"high","annotations":[1]},{"cause":"z","logs":[1]},{"cause":"w","logs":[1]}]}',
        input())!;
    expect(c.map((c) => c.cause), ['y', 'x', 'z']);
  });

  test('JSON 이 아니거나 남는 후보가 없으면 null', () {
    expect(parseCiFailure('모르겠어요', input()), isNull);
    expect(parseCiFailure('{"candidates":[{"cause":"x"}]}', input()), isNull);
  });
}
