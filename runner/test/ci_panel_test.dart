import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/ui.dart' show offlineText;
import 'package:popoling_runner/src/git/git_adapter.dart';
import 'package:popoling_runner/src/screens/branch_graph.dart';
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
    final refresh = ValueNotifier<int>(0);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: CiPanel(ci: ci, folder: '/repo', refresh: refresh, analysis: (_, p) => _Counting(() => made++))),
      ),
    ));
    await t.pumpAndSettle();
    expect(made, 1);
    refresh.value++;
    await t.pumpAndSettle();
    expect(made, 1, reason: '같은 커밋이면 분석 결과를 그대로 둔다');
    ci.reports['/repo'] = CiPulls([failed('b')]);
    refresh.value++;
    await t.pumpAndSettle();
    expect(made, 2);
  });

  testWidgets('볼 수 없는 이유를 한 줄로 보여 준다', (t) async {
    await show(t, FakeGitHubCi(user: 'u', reports: {'/repo': const CiUnavailable(CiUnavailableReason.rateLimited)}));
    expect(find.text('GitHub 요청 한도를 넘었어요. 잠시 뒤 오른쪽 위 새로고침을 눌러 주세요'), findsOneWidget);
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

  testWidgets('바깥(Git 탭 새로고침)이 알리면 다시 읽고, 패널에는 자기 새로고침 버튼이 없다', (t) async {
    final ci = FakeGitHubCi.withSamples();
    final refresh = ValueNotifier<int>(0);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: CiPanel(ci: ci, folder: '/repo', refresh: refresh)))));
    await t.pumpAndSettle();
    expect(find.text('새로고침'), findsNothing);
    final before = ci.pullCalls;
    refresh.value++;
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
    expect(find.text(offlineText), findsOneWidget);
  });

  group('브랜치 흐름과 한 칸 (목업 6-1·6-2)', () {
    GraphCommit gc(String id, List<String> parents) => GraphCommit(id: id, parents: parents, time: DateTime(2026, 12, 2), subject: id);
    // main ← dev ← 두 PR 브랜치. feat/order-api 는 그래프에 줄이 있고 feat/login 도 있다. feat/old 는 PR 만 있고 줄은 없다.
    final history = BranchHistory(
      branches: [(name: 'main', tip: 'a'), (name: 'dev', tip: 'b'), (name: 'feat/login', tip: 'c'), (name: 'feat/order-api', tip: 'd')],
      commits: [gc('a', []), gc('b', ['a']), gc('c', ['b']), gc('d', ['b'])],
      current: 'dev',
    );

    Future<void> showWith(WidgetTester t, FakeGitHubCi ci, {BranchHistory? h}) async {
      t.view.physicalSize = const Size(1400, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: CiPanel(ci: ci, folder: '/repo', history: h ?? history, analysis: (_, p) => Text('분석 자리 #${p.number}')))),
      ));
      await t.pumpAndSettle();
    }

    testWidgets('머리에 CI 결과 수와 줄 옆 PR 번호·CI 글자, 범례가 보이고 실패한 PR 이 먼저 골라진다', (t) async {
      await showWith(t, FakeGitHubCi.withSamples());
      expect(find.text('브랜치 흐름'), findsOneWidget);
      expect(find.text('CI 실패 1'), findsOneWidget);
      expect(find.text('도는 중 1'), findsOneWidget);
      expect(find.text('PR 12 · 실패'), findsOneWidget);
      expect(find.text('PR 11 · 도는 중'), findsOneWidget);
      expect(find.text('CI 통과'), findsOneWidget, reason: '범례는 세 가지를 늘 보인다');
      expect(find.text('CI 실패'), findsOneWidget);
      expect(find.text('CI 도는 중'), findsOneWidget);
      expect(find.text('합친 지점'), findsOneWidget);
      expect(find.textContaining('CI 실패 · 2단계 test (runner)에서 멈췄어요'), findsOneWidget);
      expect(find.text('분석 자리 #12'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('단계를 번호·이름·결과 글자·시간으로 보여 준다', (t) async {
      await showWith(t, FakeGitHubCi.withSamples());
      expect(find.text('1. analyze'), findsOneWidget);
      expect(find.text('2. test (runner)'), findsOneWidget);
      expect(find.text('42초'), findsOneWidget);
      expect(find.text('2분 30초'), findsOneWidget);
      expect(find.text('통과'), findsWidgets);
    });

    testWidgets('그래프의 줄을 누르면 그 PR 의 상세로 바뀐다', (t) async {
      await showWith(t, FakeGitHubCi.withSamples());
      expect(find.textContaining('#12 '), findsWidgets);
      await t.tap(find.byKey(const ValueKey('lane-feat/order-api')));
      await t.pumpAndSettle();
      expect(find.textContaining('CI가 도는 중이에요'), findsOneWidget);
      expect(find.textContaining('CI 실패 · 2단계'), findsNothing);
      expect(find.text('분석 자리 #12'), findsNothing, reason: '실패한 PR 이 아니다');
      await t.tap(find.byKey(const ValueKey('lane-feat/login')));
      await t.pumpAndSettle();
      expect(find.text('분석 자리 #12'), findsOneWidget);
    });

    testWidgets('그래프에 줄이 없는 브랜치의 PR 은 칩으로 고른다', (t) async {
      final noLane = BranchHistory(branches: [(name: 'main', tip: 'a'), (name: 'feat/login', tip: 'c')], commits: [gc('a', []), gc('c', ['a'])]);
      await showWith(t, FakeGitHubCi.withSamples(), h: noLane);
      expect(find.text('그래프에 없는 PR'), findsOneWidget);
      expect(find.byKey(const ValueKey('pull-11')), findsOneWidget);
      expect(find.byKey(const ValueKey('pull-12')), findsNothing, reason: '줄이 있는 PR 은 줄로 고른다');
      await t.tap(find.byKey(const ValueKey('pull-11')));
      await t.pumpAndSettle();
      expect(find.textContaining('CI가 도는 중이에요'), findsOneWidget);
    });

    testWidgets('다른 PR 을 봤다 돌아와도 원인 분석 자리는 그대로 남는다', (t) async {
      var made = 0;
      await t.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: CiPanel(ci: FakeGitHubCi.withSamples(), folder: '/repo', history: history, analysis: (_, p) => _Counting(() => made++)))),
      ));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('lane-feat/order-api')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('lane-feat/login')));
      await t.pumpAndSettle();
      expect(made, 1);
    });

    // 샘플 PR 두 개(feat/login·feat/order-api)와 줄에 못 오르는 브랜치 12개
    BranchHistory bigHistory() {
      final now = DateTime.now();
      final commits = [gc('a', []), gc('b', ['a']), gc('c', ['b']), gc('d', ['b'])];
      final branches = [(name: 'main', tip: 'a'), (name: 'dev', tip: 'b'), (name: 'feat/login', tip: 'c'), (name: 'feat/order-api', tip: 'd')];
      final times = {'main': now.subtract(const Duration(days: 40)), 'dev': now.subtract(const Duration(days: 39)), 'feat/login': now, 'feat/order-api': now};
      for (var i = 0; i < 12; i++) {
        commits.add(GraphCommit(id: 'x$i', parents: const ['b'], time: now.subtract(Duration(days: 12 - i)), subject: 'x$i'));
        branches.add((name: 'feat/x$i', tip: 'x$i'));
        times['feat/x$i'] = now.subtract(Duration(days: 12 - i));
      }
      return BranchHistory(branches: branches, commits: commits, current: 'dev', lastCommits: times);
    }

    testWidgets('오른쪽 위 전체 화면 아이콘으로 그래프를 창 전체로 열고, 닫으면 카드로 돌아오며 올린 브랜치는 그대로다', (t) async {
      t.view.physicalSize = const Size(1400, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: CiPanel(ci: FakeGitHubCi.withSamples(), folder: '/repo', history: bigHistory())))));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('graph-fullscreen')), findsOneWidget);
      expect(find.byType(BranchGraph), findsOneWidget);

      await t.tap(find.byKey(const ValueKey('graph-fullscreen')));
      await t.pumpAndSettle();
      expect(find.byType(BranchGraph), findsNWidgets(2), reason: '카드와 전체 화면');
      expect(find.byKey(const ValueKey('graph-close')), findsOneWidget);
      expect(find.textContaining('고른 PR · #12 '), findsOneWidget);
      // 전체 화면에서 목록을 열고 브랜치를 올린다
      await t.tap(find.byKey(const ValueKey('others')).last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('other-feat/x1')).last);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('unpin-feat/x1')), findsNWidgets(2), reason: '두 곳이 같은 상태를 쓴다');

      await t.tap(find.byKey(const ValueKey('graph-close')));
      await t.pumpAndSettle();
      expect(find.byType(BranchGraph), findsOneWidget);
      expect(find.byKey(const ValueKey('unpin-feat/x1')), findsOneWidget, reason: '닫아도 올린 줄은 그대로');
    });

    testWidgets('전체 화면에서 PR 알약을 누르면 고른 PR 이 바뀌고, 닫은 뒤 카드의 상세도 그 PR 이다', (t) async {
      t.view.physicalSize = const Size(1400, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: CiPanel(ci: FakeGitHubCi.withSamples(), folder: '/repo', history: bigHistory())))));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('graph-fullscreen')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('lane-feat/order-api')).last);
      await t.pumpAndSettle();
      expect(find.textContaining('고른 PR · #11 '), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('graph-close')));
      await t.pumpAndSettle();
      expect(find.textContaining('CI가 도는 중이에요'), findsOneWidget);
    });

    testWidgets('작은 창(640×480)에서도 넘치지 않고, 그래프 높이를 줄이며, 전체 화면도 열린다', (t) async {
      t.view.physicalSize = const Size(640, 480);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: CiPanel(ci: FakeGitHubCi.withSamples(), folder: '/repo', history: bigHistory())))));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: '머리의 칩·버튼, 알약, 상세가 좁아도 넘치지 않는다');
      final card = t.getSize(find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == const Color(0xFF141821)));
      expect(card.height, lessThanOrEqualTo((480 * .6).clamp(240.0, 460.0) + 24 + 16 + 26 + 1), reason: '창 높이의 60% 로 줄인 그래프 + 안쪽 여백·버튼');
      await t.tap(find.byKey(const ValueKey('graph-fullscreen')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('graph-close')), findsOneWidget);
    });

    testWidgets('GitHub 저장소가 아니어도 그래프만 있는 패널에 전체 화면 아이콘이 있다', (t) async {
      await showWith(t, FakeGitHubCi(user: 'u', reports: {'/repo': const CiUnavailable(CiUnavailableReason.notGitHub)}));
      expect(find.byKey(const ValueKey('graph-fullscreen')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('graph-fullscreen')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('graph-close')), findsOneWidget);
    });

    testWidgets('GitHub 저장소가 아니면 PR 이야기 없이 그래프만 둔다', (t) async {
      await showWith(t, FakeGitHubCi(user: 'u', reports: {'/repo': const CiUnavailable(CiUnavailableReason.notGitHub)}));
      expect(find.text('브랜치 흐름'), findsOneWidget);
      expect(find.text('main'), findsOneWidget);
      expect(find.text('새로고침'), findsNothing);
    });

    testWidgets('연동 전에도 그래프는 보이고, 아래에 안내와 연동 버튼이 나온다', (t) async {
      await showWith(t, FakeGitHubCi());
      expect(find.text('main'), findsOneWidget);
      expect(find.text('PR의 CI 결과를 보려면 GitHub를 연동해 주세요'), findsOneWidget);
      expect(find.text('GitHub 연동하기'), findsOneWidget);
    });
  });

  group('합치기', () {
    PullCi pr(int n, CiState state) => PullCi(number: n, title: 'PR $n', head: 'feat/$n', base: 'dev', url: 'https://github.com/o/r/pull/$n', state: state, headSha: 's$n');
    FakeGitHubCi ci0() => FakeGitHubCi(user: 'u', reports: {
          '/repo': CiPulls([pr(1, CiState.passed), pr(2, CiState.failed), pr(3, CiState.running), pr(4, CiState.none)]),
        });
    Finder mergeBtn() => find.widgetWithText(OutlinedButton, 'dev에 합치기(merge)');

    /// 아래 상세에서 볼 PR 을 칩으로 고른다.
    Future<void> pick(WidgetTester t, int number) async {
      await t.tap(find.byKey(ValueKey('pull-$number')));
      await t.pumpAndSettle();
    }

    bool enabled(WidgetTester t) => t.widget<OutlinedButton>(mergeBtn()).onPressed != null;

    testWidgets('CI 가 통과한 PR 만 [합치기]를 누를 수 있고, 아니면 버튼은 누를 수 없고 이유를 보여 준다', (t) async {
      await show(t, ci0());
      // 처음에는 실패한 PR(#2)을 고른다
      expect(find.text('CI가 실패해서 합칠 수 없어요'), findsOneWidget);
      expect(enabled(t), isFalse);
      await pick(t, 3);
      expect(find.text('CI가 끝나면 합칠 수 있어요'), findsOneWidget);
      expect(enabled(t), isFalse);
      await pick(t, 4);
      expect(find.text('CI 결과가 없어 합칠 수 없어요'), findsOneWidget);
      expect(enabled(t), isFalse);
      await pick(t, 1);
      expect(enabled(t), isTrue);
      expect(find.text('CI가 실패해서 합칠 수 없어요'), findsNothing);
    });

    testWidgets('확인 창은 PR·브랜치·CI 결과를 보여 주고, [취소]면 합치지 않는다', (t) async {
      final ci = ci0();
      await show(t, ci);
      await pick(t, 1);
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
      await pick(t, 1);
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
      await pick(t, 1);
      await t.tap(mergeBtn());
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(Dialog), matching: find.text('합치기')));
      await t.pumpAndSettle();
      expect(find.text('그 사이 새 커밋이 올라왔어요. 다시 확인해 주세요'), findsOneWidget);
    });

    testWidgets('합쳐졌는지 모르면 목록을 확인하라고 알린다', (t) async {
      final ci = ci0()..mergeReply = const MergeResult(MergeOutcome.unknown);
      await show(t, ci);
      await pick(t, 1);
      await t.tap(mergeBtn());
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(Dialog), matching: find.text('합치기')));
      await t.pumpAndSettle();
      expect(find.text('합쳐졌는지 확인하지 못했어요. 목록을 확인해 주세요'), findsOneWidget);
    });

    testWidgets('GitHub 가 막으면 GitHub 의 이유와 함께 알린다', (t) async {
      final ci = ci0()..mergeReply = const MergeResult(MergeOutcome.blocked, message: 'At least 1 approving review is required');
      await show(t, ci);
      await pick(t, 1);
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
