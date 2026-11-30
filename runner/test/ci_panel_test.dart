import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_runner/src/screens/ci_panel.dart';

void main() {
  late List<String> copied;
  late List<Uri> opened;

  Future<void> show(WidgetTester t, FakeGitHubCi ci) async {
    copied = [];
    opened = [];
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: CiPanel(ci: ci, folder: '/repo', copy: (s) async => copied.add(s), openUrl: (u) async => opened.add(u)),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('로그인 전에는 안내와 로그인 버튼', (t) async {
    await show(t, FakeGitHubCi());
    expect(find.text('PR의 CI 결과를 보려면 GitHub를 연동해 주세요'), findsOneWidget);
    expect(find.text('GitHub 연동하기'), findsOneWidget);
  });

  testWidgets('canLogin 이 false 면 준비 중 문구, 버튼 없음', (t) async {
    await show(t, FakeGitHubCi(canLogin: false));
    expect(find.text('GitHub 연동은 준비 중이에요'), findsOneWidget);
    expect(find.text('GitHub 연동하기'), findsNothing);
  });

  testWidgets('PR 과 단계가 글자로 보인다', (t) async {
    await show(t, FakeGitHubCi.withSamples());
    expect(find.text('실패'), findsWidgets);
    expect(find.text('도는 중'), findsWidgets);
    expect(find.textContaining('analyze'), findsWidgets);
    expect(find.textContaining('test (runner)'), findsWidgets);
    expect(find.text('GitHub: demo-user'), findsOneWidget);
    await t.tap(find.text('GitHub에서 보기').first);
    expect(opened.single.toString(), 'https://github.com/my-team/my-team-project/pull/12');
  });

  testWidgets('CI 가 실패한 PR 에만 원인 분석 자리를 그린다', (t) async {
    final seen = <int>[];
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: CiPanel(ci: FakeGitHubCi.withSamples(), folder: '/repo', analysis: (_, p) {
            seen.add(p.number);
            return Text('분석 자리 #${p.number}');
          }),
        ),
      ),
    ));
    await t.pumpAndSettle();
    expect(find.text('분석 자리 #12'), findsOneWidget);
    expect(find.text('분석 자리 #11'), findsNothing);
    expect(seen.toSet(), {12});
  });

  testWidgets('새 커밋으로 다시 실패하면 그 PR 의 원인 분석 자리를 새로 만든다', (t) async {
    PullCi failed(String sha) => PullCi(number: 5, title: 't', head: 'h', base: 'b', url: 'u', state: CiState.failed, headSha: sha);
    final ci = FakeGitHubCi(user: 'u', reports: {'/repo': CiPulls([failed('a')])});
    var made = 0;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: CiPanel(ci: ci, folder: '/repo', analysis: (_, p) => _Counting(() => made++))),
      ),
    ));
    await t.pumpAndSettle();
    expect(made, 1);
    await t.tap(find.text('새로고침'));
    await t.pumpAndSettle();
    expect(made, 1, reason: '같은 커밋이면 분석 결과를 그대로 둔다');
    ci.reports['/repo'] = CiPulls([failed('b')]);
    await t.tap(find.text('새로고침'));
    await t.pumpAndSettle();
    expect(made, 2);
  });

  testWidgets('볼 수 없는 이유를 한 줄로 보여 준다', (t) async {
    await show(t, FakeGitHubCi(user: 'u', reports: {'/repo': const CiUnavailable(CiUnavailableReason.rateLimited)}));
    expect(find.text('GitHub 요청 한도를 넘었어요. 잠시 뒤 [새로고침]을 눌러 주세요'), findsOneWidget);
  });

  testWidgets('GitHub 저장소가 아니면 패널을 숨긴다', (t) async {
    await show(t, FakeGitHubCi(user: 'u', reports: {'/repo': const CiUnavailable(CiUnavailableReason.notGitHub)}));
    expect(find.text('PR과 CI'), findsNothing);
  });

  testWidgets('GitHub 가 연동 요청을 거절하면 오류 이름과 함께 알려 준다', (t) async {
    await show(t, FakeGitHubCi(loginFails: LoginFailure.rejected));
    await t.tap(find.text('GitHub 연동하기'));
    await t.pumpAndSettle();
    await t.tap(find.text('코드 복사하고 브라우저 열기'));
    await t.pumpAndSettle();
    expect(find.textContaining('GitHub가 연동 요청을 받지 않았어요'), findsOneWidget);
  });

  testWidgets('로그인 창에서 코드를 보여 주고 허용되면 PR 이 보인다', (t) async {
    final ci = FakeGitHubCi(reports: {'/repo': const CiPulls([])});
    await show(t, ci);
    await t.tap(find.text('GitHub 연동하기'));
    await t.pumpAndSettle();
    expect(find.text('WDJB-MJHT'), findsOneWidget);
    expect(find.textContaining('repo'), findsWidgets);
    await t.tap(find.text('코드 복사하고 브라우저 열기'));
    await t.pumpAndSettle();
    expect(copied, ['WDJB-MJHT']);
    expect(opened.single.toString(), 'https://github.com/login/device');
    expect(find.text('WDJB-MJHT'), findsNothing); // 창이 닫혔다
    expect(find.text('열린 PR이 없어요'), findsOneWidget);
  });

  testWidgets('거절하면 창에 이유를 보여 주고 로그인되지 않는다', (t) async {
    final ci = FakeGitHubCi(loginFails: LoginFailure.denied);
    await show(t, ci);
    await t.tap(find.text('GitHub 연동하기'));
    await t.pumpAndSettle();
    await t.tap(find.text('코드 복사하고 브라우저 열기'));
    await t.pumpAndSettle();
    expect(find.text('연동을 허용하지 않았어요'), findsOneWidget);
    expect(await ci.account(), isNull);
  });

  testWidgets('취소하면 cancelLogin 하고 로그인 안 됨', (t) async {
    final ci = FakeGitHubCi();
    await show(t, ci);
    await t.tap(find.text('GitHub 연동하기'));
    await t.pumpAndSettle();
    await t.tap(find.text('취소'));
    await t.pumpAndSettle();
    expect(ci.cancelCalls, 1);
    expect(await ci.account(), isNull);
    expect(find.text('GitHub 연동하기'), findsOneWidget);
  });

  testWidgets('[새로고침] 은 다시 읽는다', (t) async {
    final ci = FakeGitHubCi.withSamples();
    await show(t, ci);
    final before = ci.pullCalls;
    await t.tap(find.text('새로고침'));
    await t.pumpAndSettle();
    expect(ci.pullCalls, before + 1);
  });

  testWidgets('로그아웃하면 로그인 안내로 돌아간다', (t) async {
    await show(t, FakeGitHubCi.withSamples());
    await t.tap(find.text('연동 해제'));
    await t.pumpAndSettle();
    expect(find.text('GitHub 연동하기'), findsOneWidget);
  });

  testWidgets('브라우저를 열지 못해도 로그인을 이어 간다', (t) async {
    final ci = FakeGitHubCi(reports: {'/repo': const CiPulls([])});
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CiPanel(ci: ci, folder: '/repo', copy: (_) async => throw StateError('clipboard'), openUrl: (_) async => throw const ProcessException('rundll32', [])),
      ),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('GitHub 연동하기'));
    await t.pumpAndSettle();
    await t.tap(find.text('코드 복사하고 브라우저 열기'));
    await t.pumpAndSettle();
    expect(find.text('열린 PR이 없어요'), findsOneWidget);
  });

  testWidgets('읽다가 예외가 나도 로딩에 멈추지 않는다', (t) async {
    await t.pumpWidget(MaterialApp(home: Scaffold(body: CiPanel(ci: _ThrowingCi(), folder: '/repo', copy: (_) async {}, openUrl: (_) async {}))));
    await t.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('인터넷에 연결되지 않아 CI 결과를 읽지 못했어요'), findsOneWidget);
  });

  group('합치기', () {
    PullCi pr(int n, CiState state) => PullCi(number: n, title: 'PR $n', head: 'feat/$n', base: 'dev', url: 'https://github.com/o/r/pull/$n', state: state, headSha: 's$n');
    FakeGitHubCi ci0() => FakeGitHubCi(user: 'u', reports: {
          '/repo': CiPulls([pr(1, CiState.passed), pr(2, CiState.failed), pr(3, CiState.running), pr(4, CiState.none)]),
        });
    Finder mergeBtn() => find.widgetWithText(OutlinedButton, '합치기');

    testWidgets('CI 가 통과한 PR 만 [합치기]를 누를 수 있고, 아니면 이유를 보여 준다', (t) async {
      await show(t, ci0());
      expect(mergeBtn(), findsOneWidget);
      expect(find.text('CI가 실패해서 합칠 수 없어요'), findsOneWidget);
      expect(find.text('CI가 끝나면 합칠 수 있어요'), findsOneWidget);
      expect(find.text('CI 결과가 없어 합칠 수 없어요'), findsOneWidget);
    });

    testWidgets('확인 창은 PR·브랜치·CI 결과를 보여 주고, [취소]면 합치지 않는다', (t) async {
      final ci = ci0();
      await show(t, ci);
      await t.tap(mergeBtn());
      await t.pumpAndSettle();
      expect(find.text('PR 합치기'), findsOneWidget);
      expect(find.text('#1 PR 1'), findsWidgets);
      expect(find.textContaining('feat/1 → dev'), findsWidgets);
      await t.tap(find.text('취소'));
      await t.pumpAndSettle();
      expect(ci.merged, isEmpty);
    });

    testWidgets('확인 창에서 [합치기]를 누르면 GitHub 에서 합치고 목록을 다시 읽는다', (t) async {
      final ci = ci0();
      await show(t, ci);
      final before = ci.pullCalls;
      await t.tap(mergeBtn());
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(Dialog), matching: find.text('합치기')));
      await t.pumpAndSettle();
      expect(ci.merged, [1]);
      expect(find.text('#1을 dev에 합쳤어요'), findsOneWidget);
      expect(ci.pullCalls, before + 1);
    });

    testWidgets('그 사이 새 커밋이 올라왔으면 다시 확인하라고 알린다', (t) async {
      final ci = ci0()..mergeReply = const MergeResult(MergeOutcome.changed);
      await show(t, ci);
      await t.tap(mergeBtn());
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(Dialog), matching: find.text('합치기')));
      await t.pumpAndSettle();
      expect(find.text('그 사이 새 커밋이 올라왔어요. 다시 확인해 주세요'), findsOneWidget);
    });

    testWidgets('합쳐졌는지 모르면 목록을 확인하라고 알린다', (t) async {
      final ci = ci0()..mergeReply = const MergeResult(MergeOutcome.unknown);
      await show(t, ci);
      await t.tap(mergeBtn());
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(Dialog), matching: find.text('합치기')));
      await t.pumpAndSettle();
      expect(find.text('합쳐졌는지 확인하지 못했어요. 목록을 확인해 주세요'), findsOneWidget);
    });

    testWidgets('GitHub 가 막으면 GitHub 의 이유와 함께 알린다', (t) async {
      final ci = ci0()..mergeReply = const MergeResult(MergeOutcome.blocked, message: 'At least 1 approving review is required');
      await show(t, ci);
      await t.tap(mergeBtn());
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(Dialog), matching: find.text('합치기')));
      await t.pumpAndSettle();
      expect(find.text('GitHub가 합치기를 막았어요 · At least 1 approving review is required'), findsOneWidget);
    });
  });
}

class _ThrowingCi extends FakeGitHubCi {
  @override
  Future<String?> account() => Future.error(StateError('keychain'));
}

class _Counting extends StatefulWidget {
  const _Counting(this.onInit);
  final VoidCallback onInit;
  @override
  State<_Counting> createState() => _CountingState();
}

class _CountingState extends State<_Counting> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const Text('분석 자리');
}
