import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_ai/src/code_check.dart';

const reply = '{"criteria":['
    '{"id":"config","level":"danger","reason":".env 가 .gitignore 에 없어요.","fix":".gitignore 에 .env 를 넣어 주세요.","evidence":[".gitignore:1"]},'
    '{"id":"quality","level":"caution","reason":"한 파일이 900줄이에요.","fix":"기능별로 나눠 주세요."},'
    '{"id":"release","level":"good","reason":"README 에 실행 방법과 테스트가 있어요."}'
    ']}';

PreparedCheck sent() => prepareCodeCheck(const [CodeCheckFile('README.md', '# 앱')], const {});

void main() {
  test('비밀값처럼 보이는 줄은 ●●● 로 바꾸고 경로:줄을 남긴다', () {
    final p = prepareCodeCheck(const [CodeCheckFile('src/config.js', 'const a = 1;\nconst API_KEY = "sk-live-abcdefghijklmnop";')], const {});
    expect(p.prompt, isNot(contains('sk-live-abcdefghijklmnop')));
    expect(p.prompt, contains('2: ●●●'));
    expect(p.hiddenAt, ['src/config.js:2']);
  });

  test('보낼 파일은 5개까지', () {
    final p = prepareCodeCheck([for (var i = 0; i < 7; i++) CodeCheckFile('f$i.dart', 'x')], const {});
    expect(p.files, hasLength(5));
  });

  test('앱이 확인 줄도 함께 보낸다', () {
    final p = prepareCodeCheck(const [], const {CheckCriterion.config: ['.gitignore 에 .env 없음']});
    expect(p.prompt, contains('[앱이 확인 · config] .gitignore 에 .env 없음'));
  });

  test('#223 기준은 3개, v1.18 기준 1 이름은 설정·보안(저장 id 는 그대로)', () {
    expect([for (final c in CheckCriterion.values) c.label], ['설정·보안', '코드 품질·성능', '문서·테스트·릴리스 준비도']);
    expect([for (final c in CheckCriterion.values) c.name], ['config', 'quality', 'release']);
    expect(codeCheckSystem, contains('기준 3개'));
    expect(codeCheckSystem, isNot(contains('performance')));
  });

  test('답을 기준 3개로 읽고, 가장 급한 줄과 개수를 낸다(점수 없음)', () {
    final r = parseCodeCheck(reply, projectId: 'p', at: DateTime(2026, 11, 28), model: 'm', sent: sent())!;
    expect([for (final c in r.results) c.criterion], CheckCriterion.values);
    expect(r.mostUrgent, '.env 가 .gitignore 에 없어요.');
    expect(r.countsLabel, '위험 1 · 주의 1 · 좋음 1');
    expect(r.results.first.evidence, ['.gitignore:1']);
    expect(r.toJson().toString(), isNot(contains('score')));
  });

  test('기준이 빠졌거나 JSON 이 아니면 null', () {
    expect(parseCodeCheck('좋아요!', projectId: 'p', at: DateTime(2026), model: 'm', sent: sent()), isNull);
    expect(parseCodeCheck('{"criteria":[{"id":"config","level":"good","reason":"ok"}]}', projectId: 'p', at: DateTime(2026), model: 'm', sent: sent()), isNull);
  });

  test('#222 프로젝트 하나의 검사 결과를 지우면 파일에서도 빠진다', () async {
    final tmp = Directory.systemTemp.createTempSync('popoling_ai_checks_rm_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final file = File('${tmp.path}/ai-checks.json');
    final store = CodeCheckStore(() async => file);
    await store.save(parseCodeCheck(reply, projectId: 'p', at: DateTime(2026, 12, 6), model: 'm', sent: sent())!);
    await store.save(parseCodeCheck(reply, projectId: 'q', at: DateTime(2026, 12, 6), model: 'm', sent: sent())!);
    await store.remove('p');
    expect((await store.load()).keys, ['q']);
    expect((await CodeCheckStore(() async => file).load()).keys, ['q']);
  });

  test('ai-checks.json 에 프로젝트마다 마지막 하나만 남는다', () async {
    final tmp = Directory.systemTemp.createTempSync('popoling_ai_checks_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final file = File('${tmp.path}/ai-checks.json');
    final store = CodeCheckStore(() async => file);
    final first = parseCodeCheck(reply, projectId: 'p', at: DateTime(2026, 11, 27), model: 'm', sent: sent())!;
    final second = parseCodeCheck(reply, projectId: 'p', at: DateTime(2026, 11, 28), model: 'm', sent: sent())!;
    await store.save(first);
    await store.save(second);
    final again = await CodeCheckStore(() async => file).load();
    expect(again.keys, ['p']);
    expect(again['p']!.at, DateTime(2026, 11, 28));
    expect(again['p']!.countsLabel, '위험 1 · 주의 1 · 좋음 1');
  });

  test('#223 AI 가 예전 기준(performance)을 더 보내도 그 줄만 빼고 읽는다', () {
    final old = reply.replaceFirst(']}', ',{"id":"performance","level":"danger","reason":"느려요."}]}');
    final r = parseCodeCheck(old, projectId: 'p', at: DateTime(2026, 12, 6), model: 'm', sent: sent())!;
    expect(r.results, hasLength(3));
    expect(r.countsLabel, '위험 1 · 주의 1 · 좋음 1');
  });

  test('#223 기준 4개로 저장된 예전 결과도 읽는다(performance 줄은 뺀다)', () async {
    final tmp = Directory.systemTemp.createTempSync('popoling_ai_checks_old_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final file = File('${tmp.path}/ai-checks.json')
      ..writeAsStringSync('{"p":{"projectId":"p","at":"2026-12-01T10:00:00.000","model":"m","files":["README.md"],"hiddenSecrets":0,"results":['
          '{"criterion":"config","level":"good","reason":"a"},'
          '{"criterion":"quality","level":"caution","reason":"b"},'
          '{"criterion":"performance","level":"danger","reason":"c"},'
          '{"criterion":"release","level":"good","reason":"d"}]}}');
    final loaded = await CodeCheckStore(() async => file).load();
    expect(loaded['p']!.results.map((r) => r.reason), ['a', 'b', 'd']);
  });

  group('v1.18 AI 질문으로 나눈 검사', () {
    const files = ['routes/users.js', 'README.md'];
    const commits = ['a1b2c3d'];
    List<QuestionResult>? read(String answers) => parseQuestionAnswers('{"answers":[$answers]}', sentFiles: files, sentCommits: commits);
    QuestionResult of(List<QuestionResult> all, CheckQuestion q) => all.firstWhere((a) => a.question == q);

    test('질문은 12개: 설정·보안 5, 코드 품질·성능 5, 문서·테스트·릴리스 2', () {
      int count(CheckCriterion c) => CheckQuestion.values.where((q) => q.criterion == c).length;
      expect(CheckQuestion.values, hasLength(12));
      expect([count(CheckCriterion.config), count(CheckCriterion.quality), count(CheckCriterion.release)], [5, 5, 2]);
    });

    test('있음이면 위험인 질문은 보안 5개와 README, 나머지는 주의', () {
      final danger = [for (final q in CheckQuestion.values) if (q.ifFound == CheckLevel.danger) q];
      expect(danger, [...CheckQuestion.values.where((q) => q.criterion == CheckCriterion.config), CheckQuestion.readmeMismatch]);
      expect(CheckQuestion.vagueCommits.ifFound, CheckLevel.caution);
    });

    test('있음·없음·확인 못 함을 읽고, 답에 없는 질문은 확인 못 함', () {
      final all = read('{"id":"sqlConcat","answer":"yes","reason":"입력을 SQL 에 이어 붙여요.","fix":"? 자리표시자를 써 주세요.","evidence":["routes/users.js:42"]},'
          '{"id":"plainPassword","answer":"no"},'
          '{"id":"rawHtml","answer":"unknown"}')!;
      expect(all, hasLength(12));
      expect(of(all, CheckQuestion.sqlConcat).answer, QuestionAnswer.found);
      expect(of(all, CheckQuestion.sqlConcat).evidence, ['routes/users.js:42']);
      expect(of(all, CheckQuestion.sqlConcat).fix, '? 자리표시자를 써 주세요.');
      expect(of(all, CheckQuestion.plainPassword).answer, QuestionAnswer.notFound);
      expect(of(all, CheckQuestion.rawHtml).answer, QuestionAnswer.unchecked);
      expect(of(all, CheckQuestion.callInLoop).answer, QuestionAnswer.unchecked);
    });

    test('있음인데 근거가 없으면 확인 못 함', () {
      final all = read('{"id":"missingAuth","answer":"yes","reason":"삭제 API 에 로그인 확인이 없어요."}')!;
      expect(of(all, CheckQuestion.missingAuth).answer, QuestionAnswer.unchecked);
    });

    test('보내지 않은 파일을 근거로 대면 그 근거는 버리고, 남는 근거가 없으면 확인 못 함', () {
      final all = read('{"id":"swallowedError","answer":"yes","reason":"catch 가 비어 있어요.","evidence":["src/secret.js:3","routes/users.js:7"]},'
          '{"id":"callInLoop","answer":"yes","reason":"반복문 안에서 DB 를 불러요.","evidence":["src/other.js:9"]}')!;
      expect(of(all, CheckQuestion.swallowedError).evidence, ['routes/users.js:7']);
      expect(of(all, CheckQuestion.callInLoop).answer, QuestionAnswer.unchecked);
    });

    test('커밋 질문의 근거는 보낸 커밋 번호', () {
      final sent = read('{"id":"vagueCommits","answer":"yes","reason":"update 같은 제목이 많아요.","evidence":["a1b2c3d"]}')!;
      expect(of(sent, CheckQuestion.vagueCommits).answer, QuestionAnswer.found);
      final made = read('{"id":"vagueCommits","answer":"yes","reason":"update 같은 제목이 많아요.","evidence":["fffffff"]}')!;
      expect(of(made, CheckQuestion.vagueCommits).answer, QuestionAnswer.unchecked);
    });

    test('answers 가 없거나 JSON 이 아니면 null', () {
      expect(parseQuestionAnswers('좋아요!', sentFiles: files), isNull);
      expect(parseQuestionAnswers('{"criteria":[]}', sentFiles: files), isNull);
    });

    test('기준 상태는 앱이 확인한 것과 AI 답 중 더 나쁜 쪽, 이유는 가장 나쁜 것', () {
      final all = read('{"id":"sqlConcat","answer":"yes","reason":"입력을 SQL 에 이어 붙여요.","fix":"자리표시자를 써 주세요.","evidence":["routes/users.js:42"]}')!;
      final r = judgeCriterion(CheckCriterion.config, findings: const [AppFinding('.gitignore에 .env 없음', CheckLevel.caution)], answers: all);
      expect(r.level, CheckLevel.danger);
      expect(r.reason, '입력을 SQL 에 이어 붙여요.');
      expect(r.fix, '자리표시자를 써 주세요.');
      expect(r.evidence, ['routes/users.js:42']);
      expect(r.answers.map((a) => a.question), CheckQuestion.values.where((q) => q.criterion == CheckCriterion.config));
    });

    test('앱이 확인한 것만 나쁘면 그 줄이 이유', () {
      final r = judgeCriterion(CheckCriterion.config,
          findings: const [AppFinding('비밀값처럼 보이는 줄 2곳', CheckLevel.danger, fix: '비밀값은 .env 로 옮겨 주세요.')], answers: read('')!);
      expect(r.level, CheckLevel.danger);
      expect(r.reason, '비밀값처럼 보이는 줄 2곳');
      expect(r.fix, '비밀값은 .env 로 옮겨 주세요.');
    });

    test('README 가 실제와 다르면 위험, 다른 기준의 답은 섞지 않는다', () {
      final all = read('{"id":"readmeMismatch","answer":"yes","reason":"README 는 포트 3000, 실제는 5173 이에요.","evidence":["README.md:12"]}')!;
      expect(judgeCriterion(CheckCriterion.release, answers: all).level, CheckLevel.danger);
      expect(judgeCriterion(CheckCriterion.quality, answers: all).level, CheckLevel.good);
    });

    test('아무것도 찾지 못하면 좋음', () {
      final r = judgeCriterion(CheckCriterion.quality, findings: const [AppFinding('600줄 넘는 파일 없음', CheckLevel.good)], answers: read('')!);
      expect(r.level, CheckLevel.good);
      expect(r.reason, '확인한 것에서는 문제를 찾지 못했어요.');
      expect(r.fix, isNull);
    });

    test('질문 답도 저장했다가 그대로 읽는다', () {
      final all = read('{"id":"inconsistentApi","answer":"yes","reason":"오류인데 200 을 돌려줘요.","evidence":["routes/users.js:30"]}')!;
      final r = judgeCriterion(CheckCriterion.quality, answers: all);
      final again = CriterionResult.fromJson(r.toJson());
      expect(again.level, CheckLevel.caution);
      expect(of(again.answers, CheckQuestion.inconsistentApi).answer, QuestionAnswer.found);
      expect(of(again.answers, CheckQuestion.inconsistentApi).evidence, ['routes/users.js:30']);
      expect(again.answers, hasLength(5));
    });
  });
}
