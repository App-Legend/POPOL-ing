import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_ai/ai.dart';
import 'package:popoling_ai/src/code_check.dart';
import 'package:popoling_ai/src/code_check_screen.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';

const reply = '{"answers":['
    '{"id":"missingAuth","answer":"yes","reason":"삭제 API 에 로그인 확인이 없어요.","fix":"삭제 API 에도 로그인 확인을 넣어 주세요.","evidence":["api/config.js:1"]},'
    '{"id":"swallowedError","answer":"yes","reason":"catch 가 비어 있어요.","evidence":["api/server.js:1"]}'
    ']}';

final now = DateTime(2026, 11, 28, 15, 4);

/// 기준 줄을 눌러 펼친다(12/11 기준은 한 줄로 접혀 있고 `위험`만 펴 둔다).
Future<void> expand(WidgetTester tester, String criterion) async {
  await tester.tap(find.byKey(ValueKey('criterion-head-$criterion')));
  await tester.pumpAndSettle();
}

Finder btn(String label) => find.ancestor(of: find.text(label), matching: find.byType(Btn));

/// 규칙 검사(C, #107) 대신 쓰는 가짜 재료.
class FakeSource implements CodeCheckSource {
  FakeSource({
    this.files = const [
      CodeCheckFile('api/server.js', 'app.listen(8080);'),
      CodeCheckFile('api/config.js', 'const port = 8080;\nconst SECRET_KEY = "sk-live-abcdefghijklmnop";'),
    ],
    this.hidden = const {},
  });

  final List<CodeCheckFile> files;
  final Set<String> hidden;

  @override
  Future<List<CodeCheckFile>> filesToSend(String projectId) async => files;

  @override
  Future<Map<CheckCriterion, List<AppFinding>>> appFindings(String projectId) async => const {
        CheckCriterion.security: [AppFinding('.gitignore 에 .env 없음', CheckLevel.caution)],
        CheckCriterion.docs: [AppFinding('테스트 파일 3개', CheckLevel.good)],
      };

  @override
  Future<CheckExtras> extras(String projectId) async => const CheckExtras(
        readme: CodeCheckFile('README.md', '# my-team-project'),
        commits: [CommitInfo('a1b2c3d', '첫 화면 만들기', ['web/index.html'])],
      );

  @override
  Future<Set<String>> hiddenLines(String projectId) async => hidden;

  @override
  void forget(String projectId) {}
}

/// 보낸 글을 남기는 가짜 AI.
class CountingLlm implements LlmClient {
  final sent = <String>[];

  @override
  String get modelName => 'gemini-flash-latest';

  @override
  Future<bool> isConfigured() async => true;

  @override
  Future<String> complete(String prompt, {String? system}) async {
    sent.add(prompt);
    return reply;
  }
}

/// 파일 없이 메모리에만 두는 분석 기록(위젯 테스트에서 파일 읽기·쓰기가 끝나지 않아서).
class MemoryHistory extends AnalysisHistory {
  MemoryHistory(this.records) : super(() async => throw StateError('파일을 쓰지 않는다'));

  final List<AnalysisRecord> records;

  @override
  Future<List<AnalysisRecord>> list() async => [...records];

  @override
  Future<int> count(String projectId) async => records.where((r) => r.projectId == projectId).length;

  @override
  Future<int> removeProject(String projectId) async {
    final before = records.length;
    records.removeWhere((r) => r.projectId == projectId);
    return before - records.length;
  }
}

AnalysisRecord historyRecord(String projectId) => AnalysisRecord(
      kind: AnalysisKind.failure,
      projectId: projectId,
      serviceId: 'web',
      title: '포트가 겹쳐요',
      sentSummary: 'web 로그(비밀값 가림)',
      at: DateTime(2026, 12, 6),
      outcome: AnalysisOutcome.received,
    );

Future<void> open(WidgetTester tester,
    {CodeCheckSource? source, LlmClient? client, CodeCheckStore? store, AnalysisHistory? history, ProjectSecrets? envSecrets, ProjectRepository? projects}) async {
  tester.view.physicalSize = const Size(1400, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(),
    home: CodeCheckScreen(
      projects: projects ?? FakeProjectRepository.withSamples(),
      keys: MemoryApiKeyStore('AQ.test-key-abcdefghij3F2A'),
      client: client ?? CountingLlm(),
      store: store ?? CodeCheckStore.memory(),
      source: source,
      history: history,
      envSecrets: envSecrets,
      clock: () => now,
    ),
  ));
  await tester.pumpAndSettle();
}

/// 키가 없는 클라이언트. [isConfigured]가 false 다.
class NoKeyLlm extends CountingLlm {
  @override
  Future<bool> isConfigured() async => false;
}

/// 보낸 순서대로 답을 하나씩 풀어 주는 AI.
class QueueLlm extends CountingLlm {
  final gates = <Completer<String>>[];

  @override
  Future<String> complete(String prompt, {String? system}) {
    sent.add(prompt);
    gates.add(Completer());
    return gates.last.future;
  }
}

/// 답을 직접 풀어 줄 때까지 기다리는 AI.
class GatedLlm extends CountingLlm {
  final gate = Completer<String>();

  @override
  Future<String> complete(String prompt, {String? system}) {
    sent.add(prompt);
    return gate.future;
  }
}

void main() {
  testWidgets('검사 중에 다른 프로젝트를 눌러도 검사는 이어지고(그동안 다른 프로젝트는 시작 못 함), 답은 처음 프로젝트 결과로 저장된다', (tester) async {
    final client = GatedLlm();
    final store = CodeCheckStore.memory();
    await open(tester, source: FakeSource(), client: client, store: store);
    final firstId = (await FakeProjectRepository.withSamples().watchProjects().first).first.id;
    await tester.tap(btn('AI 검사 시작'));
    await tester.pumpAndSettle();
    await tester.tap(btn('보내기'));
    await tester.pump(const Duration(milliseconds: 200));
    final rows = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('check-row-'));
    await tester.tap(rows.at(1));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(tester.widget<Btn>(btn('AI 검사 시작')).onPressed, isNull, reason: '검사는 한 번에 하나만');
    expect(find.text('my-team-project 검사가 끝나면 검사할 수 있어요.'), findsOneWidget);

    await tester.tap(rows.at(0));
    await tester.pump(const Duration(seconds: 1)); // 검사 중 표시는 계속 움직여서 가라앉지 않는다
    expect(btn('AI 검사 시작'), findsNothing, reason: '돌아오면 검사 중이라 시작 버튼 대신 진행 표시');
    expect(find.text('보통 20초 안에 끝나요. 그동안 다른 일을 해도 돼요.'), findsOneWidget);

    client.gate.complete(reply);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect((await store.load()).containsKey(firstId), isTrue, reason: '화면을 떠나 있는 동안 온 답도 저장한다');
    expect(btn('다시 검사'), findsOneWidget);
    await tester.tap(rows.at(1));
    await tester.pumpAndSettle();
    expect(tester.widget<Btn>(btn('AI 검사 시작')).onPressed, isNotNull, reason: '끝나면 다른 프로젝트도 검사할 수 있다');
    expect(tester.takeException(), isNull);
  });

  /// [label] 을 눌러 확인 창에서 [보내기]까지. 검사 중 표시는 계속 움직여서 pumpAndSettle 을 쓰지 않는다.
  Future<void> send(WidgetTester tester, String label) async {
    await tester.tap(btn(label));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(btn('보내기'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('#346 취소하고 다시 시작한 뒤 취소한 검사의 답이 와도, 새 검사는 검사 중 그대로다', (tester) async {
    final client = QueueLlm();
    final store = CodeCheckStore.memory();
    await open(tester, source: FakeSource(), client: client, store: store);
    final rows = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('check-row-'));
    await send(tester, 'AI 검사 시작');
    await tester.tap(btn('검사 취소'));
    await tester.pumpAndSettle();
    await send(tester, 'AI 검사 시작');
    expect(client.gates, hasLength(2));

    client.gates.first.complete(reply);
    await tester.pump(const Duration(milliseconds: 500));
    expect(btn('검사 취소'), findsOneWidget, reason: '두 번째 검사는 아직 돌고 있다');
    expect(await store.load(), isEmpty, reason: '취소한 검사의 답은 버린다');
    await tester.tap(rows.at(1));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('check-busy')), findsOneWidget, reason: '검사는 한 번에 하나만');

    client.gates.last.complete(reply);
    await tester.pumpAndSettle();
    expect(await store.load(), hasLength(1));
    expect(find.byKey(const Key('check-busy')), findsNothing);
  });

  testWidgets('#346 검사 중에 기록을 지우면 그 검사의 답은 버리고, 바로 새로 시작할 수 있다', (tester) async {
    final client = QueueLlm();
    final store = CodeCheckStore.memory();
    final sent = prepareCodeCheck(const [CodeCheckFile('api/config.js', 'x')], const {});
    await store.save(parseCodeCheck(reply, projectId: 'my-team-project', at: now, model: 'm', sent: sent)!);
    await open(tester, source: FakeSource(), client: client, store: store);
    await send(tester, '다시 검사');
    await tester.tap(btn('검사 기록 지우기'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.widgetWithText(FilledButton, '기록 지우기'));
    await tester.pumpAndSettle();
    expect(btn('AI 검사 시작'), findsOneWidget);

    await send(tester, 'AI 검사 시작');
    client.gates.first.complete(reply);
    await tester.pump(const Duration(milliseconds: 500));
    expect(await store.load(), isEmpty, reason: '지운 기록이 되살아나지 않는다');
    expect(btn('검사 취소'), findsOneWidget, reason: '새 검사는 그대로 돈다');
    client.gates.last.complete(reply);
    await tester.pumpAndSettle();
    expect((await store.load()).keys, ['my-team-project']);
  });

  testWidgets('키가 없어도 처음엔 [AI 검사 시작]만 보이고, 누르면 위에 빨간 글로 키를 입력하라고 한다', (tester) async {
    final client = NoKeyLlm();
    await open(tester, source: FakeSource(), client: client);
    expect(btn('AI 검사 시작'), findsOneWidget);
    expect(find.text('API 키를 입력해 주세요.'), findsNothing);
    await tester.tap(btn('AI 검사 시작'));
    await tester.pumpAndSettle();
    expect(find.text('API 키를 입력해 주세요.'), findsOneWidget);
    final warning = tester.getRect(find.byKey(const Key('key-warning')));
    final start = tester.getRect(btn('AI 검사 시작'));
    expect(warning.bottom, lessThanOrEqualTo(start.top), reason: '경고는 시작 버튼 바로 위');
    expect(warning.right, start.right, reason: '버튼과 오른쪽 끝을 맞춘다');
    expect(find.byKey(const Key('send-preview')), findsNothing, reason: '확인 창은 열리지 않는다');
    expect(client.sent, isEmpty);
  });

  testWidgets('프로젝트 목록은 [더 보기] 없이 스크롤하고, 높이는 오른쪽 상세와 상관없이 고정이다', (tester) async {
    final repo = FakeProjectRepository(projects: [
      for (var i = 1; i <= 20; i++) Project(id: 'p$i', name: '프로젝트 $i', folderPath: '/p/p$i', registeredAt: DateTime(2026, 12, i)),
    ]);
    await open(tester, projects: repo);
    expect(find.textContaining('더 보기'), findsNothing);
    final list = find.byKey(const Key('check-list'));
    expect(list, findsOneWidget);
    expect(find.byKey(const ValueKey('check-row-p20')), findsNothing, reason: '아래쪽은 스크롤해야 보인다');
    await tester.scrollUntilVisible(find.byKey(const ValueKey('check-row-p20')), 200, scrollable: find.descendant(of: list, matching: find.byType(Scrollable)));
    await tester.tap(find.byKey(const ValueKey('check-row-p20')));
    await tester.pumpAndSettle();
    expect(find.text('프로젝트 20'), findsWidgets);
    final before = tester.getRect(find.ancestor(of: list, matching: find.byType(Panel)).first).height;
    await tester.tap(find.byKey(const ValueKey('criterion-head-security')));
    await tester.pumpAndSettle();
    final after = tester.getRect(find.ancestor(of: list, matching: find.byType(Panel)).first).height;
    expect(after, before, reason: '오른쪽 기준을 펼치거나 접어도 왼쪽 목록 높이는 그대로');
  });

  testWidgets('#302 머리: [키 바꾸기]와 연결 다시 확인이 제목과 같은 줄 오른쪽 끝에 붙는다', (tester) async {
    await open(tester);
    final cardRight = tester.getRect(find.byKey(const ValueKey('criterion-security'))).right;
    expect(tester.getRect(btn('키 바꾸기')).right, closeTo(cardRight, 1), reason: '결과 칸의 오른쪽 끝과 맞는다');
    expect(tester.getRect(find.byTooltip('연결 다시 확인')).right, lessThan(tester.getRect(btn('키 바꾸기')).left), reason: '연결 다시 확인은 [키 바꾸기] 바로 왼쪽');
    expect(tester.getRect(btn('키 바꾸기')).top, lessThan(tester.getRect(find.text('AI 검사').first).bottom + 40), reason: '제목과 같은 머리 줄에 있다(아래 줄로 밀리지 않는다)');
  });

  testWidgets('검사 전: 기준 6개가 검사 전이고, 규칙 검사가 없으면 시작 대신 안내', (tester) async {
    await open(tester);
    final criteria = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('criterion-'));
    expect(find.descendant(of: criteria, matching: find.text('검사 전')), findsNWidgets(6));
    expect(find.text('메모리·성능'), findsOneWidget);
    expect(find.textContaining('6가지 기준으로 살펴보고'), findsNothing, reason: '제목 아래 안내 문장은 두지 않는다');
    expect(find.text('검사 기록 없음 · 검사 전'), findsWidgets);
    expect(btn('AI 검사 시작'), findsNothing);
    expect(find.textContaining('규칙 검사가 아직 준비 중'), findsOneWidget);
  });

  testWidgets('검사 전에도 앱이 확인 줄이 보인다(앱이 세는 것이 없는 기준에는 그 줄이 없다)', (tester) async {
    await open(tester, source: FakeSource());
    for (final c in CheckCriterion.values) {
      await expand(tester, c.name);
    }
    expect(find.text('앱이 확인 · .gitignore 에 .env 없음'), findsOneWidget);
    expect(find.text('앱이 확인 · 테스트 파일 3개'), findsOneWidget);
    expect(find.text('앱이 확인 · 아직 규칙 검사 결과가 없어요'), findsOneWidget, reason: '메모리·성능만(가짜 재료에 줄이 없음). 오류 처리·API 설계·커밋 기록은 앱이 세는 것이 없다');
    expect(find.descendant(of: find.byKey(const ValueKey('criterion-errors')), matching: find.textContaining('앱이 확인')), findsNothing);
  });

  testWidgets('AT-33: 확인 창에 보낼 파일과 가린 비밀값, [보내기] 전 요청 0건, 결과는 글자 상태로', (tester) async {
    final client = CountingLlm();
    final store = CodeCheckStore.memory();
    await open(tester, source: FakeSource(), client: client, store: store);
    await tester.tap(btn('AI 검사 시작'));
    await tester.pumpAndSettle();

    final preview = tester.widget<SelectableText>(find.byKey(const Key('send-preview'))).data!;
    expect(preview, contains('[보낼 파일 2개] api/server.js, api/config.js'));
    expect(preview, contains('[README] README.md'));
    expect(preview, contains('[커밋 1개]'));
    expect(preview, contains('[가린 비밀값 1곳] api/config.js:2'));
    expect(preview, isNot(contains('sk-live-abcdefghijklmnop')));
    expect(find.textContaining('보내지 않는 것: .env처럼 비밀값만 담은 파일'), findsOneWidget);
    expect(find.textContaining('도구 설치 경로, 커밋 작성자'), findsOneWidget);
    expect(client.sent, isEmpty);

    await tester.tap(btn('보내기'));
    await tester.pumpAndSettle();
    expect(client.sent, hasLength(1));
    expect(find.text('위험'), findsOneWidget);
    expect(find.text('주의'), findsOneWidget);
    expect(find.text('좋음'), findsOneWidget);
    expect(find.text('확인 못 함'), findsNWidgets(3), reason: '메모리·성능·API 설계·커밋 기록 중 앱이 센 줄도 답도 없는 3개');
    expect(find.text('삭제 API 에 로그인 확인이 없어요.'), findsWidgets);
    expect(find.text('보낸 것: 코드 파일 2개 · README · 커밋 1개 · 가린 비밀값 1개'), findsOneWidget);
    expect(find.text('11/28 15:04 검사'), findsOneWidget);
    expect(find.textContaining('AI 결과는 틀릴 수 있어요'), findsNothing);
    expect((await store.load())['my-team-project']!.countsLabel, '위험 1 · 주의 1 · 좋음 1 · 확인 못 함 3');
  });

  testWidgets('12/08 있음인 질문마다 이유·고칠 방법·근거, 확인 못 한 질문은 개수만', (tester) async {
    final store = CodeCheckStore.memory();
    final sent = prepareCodeCheck(const [CodeCheckFile('api/config.js', 'x'), CodeCheckFile('api/server.js', 'y')], const {
      CheckCriterion.docs: [AppFinding('테스트 파일 3개', CheckLevel.good)],
    });
    await store.save(parseCodeCheck(reply, projectId: 'my-team-project', at: now, model: 'm', sent: sent)!);
    await open(tester, source: FakeSource(), store: store);
    final security = find.byKey(const ValueKey('criterion-security'));
    Finder inSecurity(String text) => find.descendant(of: security, matching: find.text(text));
    expect(inSecurity('삭제 API 에 로그인 확인이 없어요.'), findsOneWidget, reason: '이유를 기준 머리와 질문 줄에 두 번 쓰지 않는다');
    expect(inSecurity('고칠 방법 · 삭제 API 에도 로그인 확인을 넣어 주세요.'), findsOneWidget);
    expect(inSecurity('근거 · api/config.js:1'), findsOneWidget);
    expect(find.descendant(of: security, matching: find.textContaining('왜 위험한가요 · 로그인 확인이 없는 API는 주소만 알면 누구나 부를 수 있어요')), findsOneWidget, reason: '무엇이 왜 위험한지 풀어 쓴 설명');
    expect(inSecurity('보낸 파일에서 볼 곳이 없어 확인 못 한 질문 4개'), findsOneWidget);
    await expand(tester, 'docs');
    await expand(tester, 'commits');
    expect(
      find.descendant(of: find.byKey(const ValueKey('criterion-docs')), matching: find.text('보낸 파일에서 볼 곳이 없어 확인 못 한 질문 1개')),
      findsOneWidget,
      reason: '좋음이어도 못 본 질문이 있으면 알린다',
    );
    final commits = find.byKey(const ValueKey('criterion-commits'));
    expect(find.descendant(of: commits, matching: find.text('확인 못 함')), findsOneWidget);
    expect(find.descendant(of: commits, matching: find.text('보낸 것에서 볼 곳이 없어 확인하지 못했어요.')), findsOneWidget);
    expect(find.descendant(of: commits, matching: find.textContaining('확인 못 한 질문')), findsNothing, reason: '확인 못 함 상태면 개수 줄을 또 쓰지 않는다');
  });

  testWidgets('12/08 앱이 확인한 줄 때문에 주의면 그 줄이 이유로 보인다', (tester) async {
    final store = CodeCheckStore.memory();
    final sent = prepareCodeCheck(const [CodeCheckFile('api/config.js', 'x')], const {
      CheckCriterion.security: [AppFinding('.gitignore 에 .env 없음', CheckLevel.caution)],
    });
    await store.save(parseCodeCheck('{"answers":[]}', projectId: 'my-team-project', at: now, model: 'm', sent: sent)!);
    await open(tester, source: FakeSource(), store: store);
    expect(find.descendant(of: find.byKey(const ValueKey('criterion-security')), matching: find.text('.gitignore 에 .env 없음')), findsNothing, reason: '주의는 접혀 있다');
    await expand(tester, 'security');
    expect(find.descendant(of: find.byKey(const ValueKey('criterion-security')), matching: find.text('.gitignore 에 .env 없음')), findsOneWidget);
  });

  testWidgets('12/11 기준은 한 줄(이름·상태)로 접혀 있고 위험만 펴 둔다, 누르면 펴고 접는다, 시작 버튼은 기준 위에', (tester) async {
    final store = CodeCheckStore.memory();
    final sent = prepareCodeCheck(const [CodeCheckFile('api/config.js', 'x'), CodeCheckFile('api/server.js', 'y')], const {});
    await store.save(parseCodeCheck(reply, projectId: 'my-team-project', at: now, model: 'm', sent: sent)!);
    await open(tester, source: FakeSource(), store: store);
    final security = find.byKey(const ValueKey('criterion-security'));
    expect(find.descendant(of: security, matching: find.text('위험')), findsOneWidget);
    expect(find.descendant(of: security, matching: find.text('근거 · api/config.js:1')), findsOneWidget, reason: '위험은 펴 둔다');
    final commits = find.byKey(const ValueKey('criterion-commits'));
    expect(find.descendant(of: commits, matching: find.text('확인 못 함')), findsOneWidget, reason: '접혀도 상태는 글자로 보인다');
    expect(find.descendant(of: commits, matching: find.text('보낸 것에서 볼 곳이 없어 확인하지 못했어요.')), findsNothing);

    await expand(tester, 'security');
    expect(find.descendant(of: security, matching: find.text('근거 · api/config.js:1')), findsNothing, reason: '다시 누르면 접힌다');
    expect(tester.getTopLeft(btn('다시 검사')).dy, greaterThan(tester.getBottomLeft(find.byKey(const ValueKey('criterion-commits'))).dy), reason: '검사 버튼은 맨 아래(12/11)');
    expect(tester.takeException(), isNull);
  });

  testWidgets('12/11 이름 오른쪽 [프로젝트 열기]로 프로젝트를 열고, 이름 밑 요약·개수 줄 없이 검사 시각은 기준 목록 아래', (tester) async {
    final store = CodeCheckStore.memory();
    final sent = prepareCodeCheck(const [CodeCheckFile('api/config.js', 'x'), CodeCheckFile('api/server.js', 'y')], const {});
    final result = parseCodeCheck(reply, projectId: 'my-team-project', at: now, model: 'm', sent: sent)!;
    await store.save(result);
    final opened = <Object?>[];
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      onGenerateRoute: (settings) {
        opened.add(settings.arguments);
        return MaterialPageRoute<void>(builder: (_) => const SizedBox());
      },
      home: CodeCheckScreen(
        projects: FakeProjectRepository.withSamples(),
        keys: MemoryApiKeyStore('AQ.test-key-abcdefghij3F2A'),
        client: CountingLlm(),
        store: store,
        source: FakeSource(),
        clock: () => now,
      ),
    ));
    await tester.pumpAndSettle();

    final open = find.byKey(const Key('open-project'));
    final name = tester.getRect(find.text('my-team-project').last);
    expect(tester.getRect(open).left, greaterThan(name.right), reason: '이름 오른쪽');
    expect((tester.getRect(open).center.dy - name.center.dy).abs(), lessThan(4), reason: '이름과 같은 줄');
    expect(tester.getRect(open).left - name.right, greaterThanOrEqualTo(12), reason: '이름과 조금 띄운다');
    final again = tester.getRect(btn('다시 검사'));
    expect(again.top, greaterThan(tester.getRect(find.byKey(const Key('check-time'))).bottom), reason: '[다시 검사]는 맨 아래');
    expect(again.left, greaterThan(tester.getRect(btn('검사 기록 지우기')).right), reason: '[검사 기록 지우기] 오른쪽');
    expect((again.center.dy - tester.getRect(btn('검사 기록 지우기')).center.dy).abs(), lessThan(4), reason: '같은 줄');
    expect(btn('프로젝트 열기'), findsOneWidget, reason: '이름 옆 한 곳에만');
    final detail = find.ancestor(of: open, matching: find.byType(Column)).first;
    await expand(tester, 'security'); // 위험 카드 안 이유가 요약과 같은 글이라 접고 본다
    expect(find.descendant(of: detail, matching: find.text(result.mostUrgent)), findsNothing);
    expect(find.descendant(of: detail, matching: find.text(result.countsLabel)), findsNothing);
    final time = find.byKey(const Key('check-time'));
    expect(tester.getTopLeft(time).dy, greaterThan(tester.getBottomLeft(find.byKey(const ValueKey('criterion-commits'))).dy), reason: '기준 목록 아래');

    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(opened, ['my-team-project']);
  });

  testWidgets('12/09 기준 3개로 저장된 예전 결과는 검사를 시작하라고 알리고 기준은 검사 전으로 둔다', (tester) async {
    final store = CodeCheckStore.memory();
    await store.save(CodeCheckResult.fromJson(const {
      'projectId': 'my-team-project',
      'at': '2026-12-01T10:00:00.000',
      'model': 'm',
      'files': ['a.js'],
      'hiddenSecrets': 0,
      'results': [
        {'criterion': 'config', 'level': 'danger', 'reason': '.env 가 .gitignore 에 없어요.', 'fix': '.gitignore 에 .env 를 넣어 주세요.', 'evidence': ['.gitignore:1']},
        {'criterion': 'quality', 'level': 'good', 'reason': 'b'},
        {'criterion': 'release', 'level': 'good', 'reason': 'c'},
      ],
    }));
    await open(tester, source: FakeSource(), store: store);
    expect(find.text('예전 방식으로 검사했어요 · AI 검사를 시작해 주세요'), findsWidgets);
    expect(find.text('12/1 10:00 검사'), findsOneWidget);
    expect(find.text('12/1 10:00 · 예전 방식'), findsOneWidget, reason: '왼쪽 목록 줄');
    final criteria = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('criterion-'));
    expect(find.descendant(of: criteria, matching: find.text('검사 전')), findsNWidgets(6));
    expect(find.textContaining('보낸 것:'), findsNothing);
    expect(find.text('.env 가 .gitignore 에 없어요.'), findsNothing, reason: '예전 기준의 이유는 새 기준 칸에 맞지 않아 보이지 않는다');
    expect(btn('AI 검사 시작'), findsOneWidget);
    expect(btn('다시 검사'), findsNothing);
  });

  testWidgets('#222 [검사 기록 지우기]는 지울 것을 보여 주고, [취소]면 그대로, [기록 지우기]면 처음 상태로', (tester) async {
    final store = CodeCheckStore.memory();
    final sent = prepareCodeCheck(const [CodeCheckFile('api/config.js', 'x'), CodeCheckFile('api/server.js', 'y')], const {});
    await store.save(parseCodeCheck(reply, projectId: 'my-team-project', at: now, model: 'm', sent: sent)!);
    final history = MemoryHistory([historyRecord('my-team-project'), historyRecord('my-team-project'), historyRecord('shop-clone')]);
    await open(tester, source: FakeSource(), store: store, history: history);
    final row = find.byKey(const ValueKey('check-row-my-team-project'));
    expect(find.descendant(of: row, matching: find.text('검사 기록 없음 · 검사 전')), findsNothing, reason: '첫 프로젝트(my-team-project)는 검사함');

    await tester.tap(btn('검사 기록 지우기'));
    await tester.pumpAndSettle();
    expect(find.text('my-team-project의 AI 검사 기록을 지울까요?'), findsOneWidget);
    expect(find.textContaining('AI 검사 결과(11/28 15:04 · '), findsOneWidget);
    expect(find.textContaining('이 프로젝트의 AI 분석 기록 2건'), findsOneWidget);
    expect(find.textContaining('프로젝트 폴더와 설정 파일은 그대로'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, '취소'));
    await tester.pumpAndSettle();
    expect((await store.load()).containsKey('my-team-project'), isTrue);
    expect(history.records, hasLength(3));

    await tester.tap(btn('검사 기록 지우기'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '기록 지우기'));
    await tester.pumpAndSettle();
    expect((await store.load()).containsKey('my-team-project'), isFalse);
    expect(history.records.map((r) => r.projectId), ['shop-clone'], reason: '다른 프로젝트 기록은 그대로');
    expect(find.text('기록을 지웠어요.'), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('검사 기록 없음 · 검사 전')), findsOneWidget);
    expect(btn('AI 검사 시작'), findsOneWidget, reason: '처음 상태로 돌아간다');
    expect(btn('검사 기록 지우기'), findsNothing, reason: '지울 기록이 없으면 버튼도 없다');
  });

  testWidgets('#222 검사한 적 없는 프로젝트에는 [검사 기록 지우기]가 없다', (tester) async {
    await open(tester, source: FakeSource());
    expect(btn('검사 기록 지우기'), findsNothing);
  });

  testWidgets('#225: 보낼 파일에 프로젝트 .env 값이 섞여 있으면 그 줄을 가려 보내고, 포트 같은 뻔한 값은 가리지 않는다', (tester) async {
    final client = CountingLlm();
    await open(
      tester,
      source: FakeSource(files: const [CodeCheckFile('api/db.js', 'const pw = "mongo-pass-xyz";\napp.listen(8080);')]),
      client: client,
      envSecrets: FakeProjectSecrets(FakeProjectRepository.withSamples(), values: {
        'my-team-project': {'mongo-pass-xyz', '8080'},
      }),
    );
    await tester.tap(btn('AI 검사 시작'));
    await tester.pumpAndSettle();
    final preview = tester.widget<SelectableText>(find.byKey(const Key('send-preview'))).data!;
    expect(preview, contains('[가린 비밀값 1곳] api/db.js:1'));
    await tester.tap(btn('보내기'));
    await tester.pumpAndSettle();
    expect(client.sent.single, isNot(contains('mongo-pass-xyz')));
    expect(client.sent.single, contains('app.listen(8080);'));
  });

  testWidgets('규칙 검사가 짚은 줄도 확인 창에서 가려 보낸다', (tester) async {
    await open(tester, source: FakeSource(hidden: const {'api/server.js:1'}));
    await tester.tap(btn('AI 검사 시작'));
    await tester.pumpAndSettle();
    final preview = tester.widget<SelectableText>(find.byKey(const Key('send-preview'))).data!;
    expect(preview, contains('[가린 비밀값 2곳] api/server.js:1, api/config.js:2'));
  });

  testWidgets('보낼 파일이 없으면 [AI 검사 시작] 대신 안내', (tester) async {
    await open(tester, source: FakeSource(files: const []));
    expect(btn('AI 검사 시작'), findsNothing);
    expect(find.textContaining('보낼 코드 파일을 찾지 못해'), findsOneWidget);
  });

  testWidgets('저장해 둔 결과를 처음부터 보이고, 검사함 필터로 거른다', (tester) async {
    final store = CodeCheckStore.memory();
    final sent = prepareCodeCheck(const [CodeCheckFile('api/config.js', 'x'), CodeCheckFile('api/server.js', 'y')], const {});
    await store.save(parseCodeCheck(reply, projectId: 'shop-clone', at: now, model: 'm', sent: sent)!);
    await open(tester, source: FakeSource(), store: store);
    expect(find.text('11/28 15:04 · 위험 1 · 주의 1 · 확인 못 함 4'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, '검사함'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('check-row-shop-clone')), findsOneWidget);
    expect(find.byKey(const ValueKey('check-row-my-team-project')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('check-row-shop-clone')));
    await tester.pumpAndSettle();
    expect(btn('다시 검사'), findsOneWidget);
  });

  testWidgets('#56 등록한 프로젝트가 없으면 [내 프로젝트로 가기]', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: CodeCheckScreen(
        projects: FakeProjectRepository(),
        keys: MemoryApiKeyStore('AQ.test-key-abcdefghij3F2A'),
        client: CountingLlm(),
        store: CodeCheckStore.memory(),
        clock: () => now,
      ),
      routes: {'/home': (_) => const Scaffold(body: Text('내 프로젝트 화면'))},
    ));
    await tester.pumpAndSettle();
    expect(find.text('등록한 프로젝트가 없어요. 내 프로젝트에서 먼저 추가해 주세요.'), findsOneWidget);
    await tester.tap(btn('내 프로젝트로 가기'));
    await tester.pumpAndSettle();
    expect(find.text('내 프로젝트 화면'), findsOneWidget);
  });
}
