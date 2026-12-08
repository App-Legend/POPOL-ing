import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_ai/src/code_check.dart';

const reply = '{"answers":['
    '{"id":"sqlConcat","answer":"yes","reason":"입력을 SQL 에 이어 붙여요.","fix":"자리표시자(?)를 써 주세요.","evidence":["src/db.js:2"]},'
    '{"id":"swallowedError","answer":"yes","reason":"catch 가 비어 있어요.","fix":"오류를 기록하거나 알려 주세요.","evidence":["src/db.js:3"]},'
    '{"id":"plainPassword","answer":"no"}'
    ']}';

PreparedCheck sent() => prepareCodeCheck(const [
      CodeCheckFile('src/db.js', 'const db = open();\nquery("SELECT * FROM u WHERE id=" + id);\ntry { x(); } catch (e) {}'),
    ], const {});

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
    final p = prepareCodeCheck(const [], const {
      CheckCriterion.config: [AppFinding('.gitignore 에 .env 없음', CheckLevel.caution)],
    });
    expect(p.prompt, contains('[앱이 확인 · config] .gitignore 에 .env 없음'));
  });

  test('#223 기준은 3개, 12/08 기준 1 이름은 설정·보안(저장 id 는 그대로)', () {
    expect([for (final c in CheckCriterion.values) c.label], ['설정·보안', '코드 품질·성능', '문서·테스트·릴리스 준비도']);
    expect([for (final c in CheckCriterion.values) c.name], ['config', 'quality', 'release']);
    expect(codeCheckSystem, isNot(contains('performance')));
  });

  test('질문 답으로 기준 3개의 상태를 정하고, 가장 급한 줄과 개수를 낸다(점수 없음)', () {
    final r = parseCodeCheck(reply, projectId: 'p', at: DateTime(2026, 11, 28), model: 'm', sent: sent())!;
    expect([for (final c in r.results) c.criterion], CheckCriterion.values);
    expect(r.mostUrgent, '입력을 SQL 에 이어 붙여요.');
    expect(r.countsLabel, '위험 1 · 주의 1 · 좋음 1');
    expect(r.results.first.evidence, ['src/db.js:2']);
    expect(r.toJson().toString(), isNot(contains('score')));
  });

  test('answers 가 없거나 JSON 이 아니면 null(예전 criteria 모양도)', () {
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

  test('#223 AI 가 모르는 질문(예: 예전 performance)을 더 보내도 그 답만 빼고 읽는다', () {
    final old = reply.replaceFirst(']}', ',{"id":"performance","answer":"yes","reason":"느려요.","evidence":["src/db.js:1"]}]}');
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

  group('12/08 AI 질문으로 나눈 검사', () {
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

    test('근거 경로 앞의 ./ 와 윈도우식 \\ 는 보낸 경로에 맞춰 본다', () {
      final all = parseQuestionAnswers(
        r'{"answers":[{"id":"sqlConcat","answer":"yes","reason":"r","evidence":["./routes/users.js:4"]},'
        r'{"id":"callInLoop","answer":"yes","reason":"r","evidence":["routes\\users.js:9"]}]}',
        sentFiles: files,
      )!;
      expect(of(all, CheckQuestion.sqlConcat).evidence, ['routes/users.js:4']);
      expect(of(all, CheckQuestion.callInLoop).evidence, ['routes/users.js:9']);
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

    test('AI 에게는 12개 질문을 id 와 함께 예/아니요로 묻고, 상태는 고르게 하지 않는다', () {
      for (final q in CheckQuestion.values) {
        expect(codeCheckSystem, contains('${q.name}: ${q.text}'));
      }
      expect(codeCheckSystem, contains('"answer":"yes"'));
      expect(codeCheckSystem, contains('unknown'));
      expect(codeCheckSystem, isNot(contains('"level"')));
    });

    test('README 는 코드 파일 5개와 따로 보내고, 비밀값 줄은 가린다', () {
      final p = prepareCodeCheck(
        [for (var i = 0; i < 5; i++) CodeCheckFile('f$i.js', 'x')],
        const {},
        readme: const CodeCheckFile('README.md', '# 앱\nAPI_KEY=sk-live-abcdefghijklmnop\nnpm run dev'),
      );
      expect(p.files, hasLength(5));
      expect(p.readme, 'README.md');
      expect(p.prompt, contains('=== README.md ===\n1: # 앱\n2: ●●●\n3: npm run dev'));
      expect(p.prompt, isNot(contains('sk-live-abcdefghijklmnop')));
      expect(p.hiddenAt, contains('README.md:2'));
    });

    test('앱이 아는 실행 정보를 보내고, 명령에 든 비밀값은 가린다', () {
      final p = prepareCodeCheck(const [], const {},
          runInfo: const RunInfo(
            items: ['api: node server.js · 포트 3001', 'worker: node w.js --token=sk-live-abcdefghijklmnop'],
            tools: ['node 20.11.0'],
            lastRunSucceeded: true,
            apis: ['GET /products'],
          ));
      expect(p.prompt, contains('[실행 정보]'));
      expect(p.prompt, contains('실행 항목 · api: node server.js · 포트 3001'));
      expect(p.prompt, contains('도구 · node 20.11.0'));
      expect(p.prompt, contains('마지막 전체 실행 · 성공'));
      expect(p.prompt, contains('API · GET /products'));
      expect(p.prompt, isNot(contains('sk-live-abcdefghijklmnop')));
      expect(p.hiddenAt, contains('실행 정보:2'));
    });

    test('전체 실행 기록이 없으면 그렇다고 적는다(설정의 명령과만 비교)', () {
      final p = prepareCodeCheck(const [], const {}, runInfo: const RunInfo(items: ['web: npm run dev']));
      expect(p.prompt, contains('마지막 전체 실행 · 기록 없음'));
    });

    test('커밋은 최근 30개의 번호·제목·바꾼 파일만 보낸다', () {
      final p = prepareCodeCheck(const [], const {}, commits: [
        for (var i = 0; i < 35; i++) CommitInfo('c$i', i == 1 ? 'token sk-live-abcdefghijklmnop 넣음' : '제목$i', const ['a.js', 'b.js']),
      ]);
      expect(p.commits, hasLength(30));
      expect(p.prompt, contains('[커밋] c0 제목0 · 파일 a.js, b.js'));
      expect(p.prompt, isNot(contains('sk-live-abcdefghijklmnop')));
      expect(p.hiddenAt, contains('커밋:c1'));
      expect(p.prompt, isNot(contains('c30 ')));
    });

    test('README·커밋을 근거로 댄 답도 받고, 앱이 확인한 줄도 상태에 넣는다', () {
      final p = prepareCodeCheck(
        const [CodeCheckFile('src/app.js', 'start();')],
        const {
          CheckCriterion.quality: [AppFinding('600줄 넘는 파일 1개', CheckLevel.caution)],
        },
        readme: const CodeCheckFile('README.md', '# 앱\n\n포트 3000'),
        commits: const [CommitInfo('c1', 'update', ['a.js'])],
      );
      const r = '{"answers":['
          '{"id":"readmeMismatch","answer":"yes","reason":"README 는 3000, 실제는 5173 이에요.","evidence":["README.md:3"]},'
          '{"id":"vagueCommits","answer":"yes","reason":"update 같은 제목이 많아요.","evidence":["c1"]}]}';
      final result = parseCodeCheck(r, projectId: 'p', at: DateTime(2026, 12, 8), model: 'm', sent: p)!;
      final release = result.results.last;
      expect(release.level, CheckLevel.danger);
      expect(release.reason, 'README 는 3000, 실제는 5173 이에요.');
      expect(release.answers.where((a) => a.answer == QuestionAnswer.found), hasLength(2));
      expect(result.results[1].level, CheckLevel.caution);
      expect(result.results[1].reason, '600줄 넘는 파일 1개');
    });

    test('보낸 것 줄: 코드 파일·README·실행 정보·커밋·가린 비밀값, 저장했다 읽어도 같다', () {
      final p = prepareCodeCheck(
        const [CodeCheckFile('a.js', 'x')],
        const {},
        readme: const CodeCheckFile('README.md', '# 앱'),
        runInfo: const RunInfo(items: ['a: node a.js']),
        commits: const [CommitInfo('c1', 't', ['a.js'])],
      );
      final r = parseCodeCheck('{"answers":[]}', projectId: 'p', at: DateTime(2026, 12, 8), model: 'm', sent: p)!;
      expect(r.sentLabel, '코드 파일 1개 · README · 실행 정보 · 커밋 1개 · 가린 비밀값 0개');
      expect(CodeCheckResult.fromJson(r.toJson()).sentLabel, r.sentLabel);
    });

    test('예전 결과는 README·실행 정보·커밋 없이 읽는다', () {
      final old = CodeCheckResult.fromJson(const {
        'projectId': 'p',
        'at': '2026-12-01T10:00:00.000',
        'model': 'm',
        'files': ['a.js'],
        'hiddenSecrets': 1,
        'results': [
          {'criterion': 'config', 'level': 'good', 'reason': 'a'},
          {'criterion': 'quality', 'level': 'good', 'reason': 'b'},
          {'criterion': 'release', 'level': 'good', 'reason': 'c'},
        ],
      });
      expect(old.sentLabel, '코드 파일 1개 · 가린 비밀값 1개');
    });

    test('기준마다 확인 못 한 질문 수를 센다', () {
      final r = parseCodeCheck(reply, projectId: 'p', at: DateTime(2026, 12, 8), model: 'm', sent: sent())!;
      expect([for (final c in r.results) c.uncheckedCount], [3, 4, 2], reason: 'sqlConcat 있음·plainPassword 없음 / swallowedError 있음 / 답 없음');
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
