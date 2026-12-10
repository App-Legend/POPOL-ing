import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_ai/ai.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';

const reply = '{"candidates":[{"cause":"로그인 버튼 글자가 비어 테스트가 실패했어요.","likelihood":"high","annotations":[1],"logs":[4],'
    '"fixes":["runner/test/login_test.dart 42줄을 확인해 주세요."]}]}';

Finder btn(String label) => find.ancestor(of: find.text(label), matching: find.byType(Btn));

Future<PullCi> failedSample(FakeGitHubCi ci) async =>
    ((await ci.pullRequests('/repo')) as CiPulls).pulls.firstWhere((p) => p.state == CiState.failed);

Future<void> open(WidgetTester tester,
    {required LlmClient client, ApiKeyStore? keys, void Function(AnalysisRecord)? onRecord, FakeGitHubCi? github, Future<void> Function(Uri)? openUrl}) async {
  tester.view.physicalSize = const Size(1280, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final ci = github ?? FakeGitHubCi.withSamples();
  final pull = await failedSample(ci);
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(),
    home: Scaffold(
      body: SingleChildScrollView(
        child: CiFailureAnalysisPanel(
          projectId: 'my-team-project',
          folder: '/repo',
          pull: pull,
          ci: ci,
          client: client,
          keys: keys ?? MemoryApiKeyStore('AQ.test-key-abcdefghijklmnop'),
          onRecord: onRecord,
          openUrl: openUrl,
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('AT-19: 키가 없으면 API 키 필요와 [키 입력], [원인 분석]은 없다', (tester) async {
    await open(tester, client: FakeLlmClient(configured: false), keys: MemoryApiKeyStore());
    expect(find.text('API 키 필요'), findsOneWidget);
    expect(btn('원인 분석'), findsNothing);
  });

  testWidgets('AT-31: 보낼 로그를 먼저 보여 주고, 보내면 근거(파일·줄)와 원인 후보가 나오고 기록에 남는다', (tester) async {
    final client = FakeLlmClient(reply: reply);
    final records = <AnalysisRecord>[];
    await open(tester, client: client, onRecord: records.add);

    await tester.tap(btn('원인 분석'));
    await tester.pumpAndSettle();
    expect(find.textContaining('[실패한 단계] test (runner)'), findsOneWidget);
    expect(find.textContaining('#A1 runner/test/login_test.dart:42'), findsOneWidget);
    expect(client.sent, isEmpty);

    await tester.tap(btn('보내기'));
    await tester.pumpAndSettle();
    expect(client.sent, hasLength(1));
    expect(find.text('로그인 버튼 글자가 비어 테스트가 실패했어요.'), findsOneWidget);
    expect(find.textContaining("runner/test/login_test.dart:42 Expected: '로그인'"), findsOneWidget);
    expect(find.text('  runner/test/login_test.dart 42:7  main.<fn>'), findsNothing);
    expect(find.textContaining('Actual: _TextWidgetFinder'), findsOneWidget);
    expect(find.text('1. runner/test/login_test.dart 42줄을 확인해 주세요.'), findsOneWidget);
    expect(btn('다시 분석'), findsOneWidget);

    expect(records.single.kind, AnalysisKind.ci);
    expect(records.single.projectId, 'my-team-project');
    expect(records.single.title, '로그인 버튼 글자가 비어 테스트가 실패했어요.');
    expect(records.single.body, contains('근거: runner/test/login_test.dart:42'));
    expect(records.single.sentSummary, contains('PR #12'));
    expect(records.single.model, 'fake-model');
  });

  testWidgets('결과는 목업 6-2 의 문구로: 보낸 것, 가장 그럴듯한 원인, 근거, 이렇게 해 보세요, 로그 전체 (#97)', (tester) async {
    final opened = <Uri>[];
    await open(tester, client: FakeLlmClient(reply: reply), openUrl: (u) async => opened.add(u));
    await tester.tap(btn('원인 분석'));
    await tester.pumpAndSettle();
    await tester.tap(btn('보내기'));
    await tester.pumpAndSettle();

    expect(find.textContaining('방금 · 보낸 것: 실패한 단계 1개'), findsOneWidget);
    expect(find.text('가장 그럴듯한 원인'), findsOneWidget);
    expect(find.text('근거'), findsOneWidget, reason: '파일·줄과 로그 줄을 한 제목 아래에');
    expect(find.text('근거 · 파일과 줄'), findsNothing);
    expect(find.text('이렇게 해 보세요'), findsOneWidget);
    expect(find.text('고칠 방법'), findsNothing);
    expect(find.textContaining('분석 완료'), findsNothing);
    expect(find.textContaining('AI 결과는 틀릴 수 있어요'), findsOneWidget);

    await tester.tap(btn('test (runner) 로그 전체'));
    expect(opened.single.toString(), 'https://github.com/my-team/my-team-project/pull/12/checks');
  });

  testWidgets('열 곳을 받지 못했으면 로그 전체 버튼을 그리지 않는다', (tester) async {
    await open(tester, client: FakeLlmClient(reply: reply));
    await tester.tap(btn('원인 분석'));
    await tester.pumpAndSettle();
    await tester.tap(btn('보내기'));
    await tester.pumpAndSettle();
    expect(find.textContaining('로그 전체'), findsNothing);
    expect(btn('다시 분석'), findsOneWidget);
  });

  testWidgets('GitHub 에서 로그를 읽는 동안 모으는 중이라고 보이고 버튼을 다시 누를 수 없다', (tester) async {
    final github = SlowGitHubCi();
    await open(tester, client: FakeLlmClient(reply: reply), github: github);
    await tester.tap(btn('원인 분석'));
    await tester.pump();
    expect(find.text('보낼 내용을 모으는 중이에요…'), findsOneWidget);
    expect(btn('원인 분석'), findsNothing);
    github.release();
    await tester.pumpAndSettle();
    expect(find.text('보낼 내용을 모으는 중이에요…'), findsNothing);
    expect(btn('보내기'), findsOneWidget);
    expect(github.calls, 1);
  });

  testWidgets('취소하면 아무것도 보내지 않는다', (tester) async {
    final client = FakeLlmClient(reply: reply);
    await open(tester, client: client);
    await tester.tap(btn('원인 분석'));
    await tester.pumpAndSettle();
    await tester.tap(btn('취소'));
    await tester.pumpAndSettle();
    expect(client.sent, isEmpty);
  });
}

/// 로그 읽기를 붙잡고 있다가 [release] 로 끝내는 가짜.
class SlowGitHubCi extends FakeGitHubCi {
  SlowGitHubCi() : super(user: 'u', reports: {'/repo': const CiPulls([PullCi(number: 3, title: 't', head: 'h', base: 'b', url: 'u', state: CiState.failed)])});
  final _gate = Completer<void>();
  var calls = 0;
  void release() => _gate.complete();

  @override
  Future<List<CiJobLog>> failedJobLogs(String folder, PullCi pull) async {
    calls++;
    await _gate.future;
    return super.failedJobLogs(folder, pull);
  }
}
