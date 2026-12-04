import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_runner/src/git/git_adapter.dart';
import 'package:popoling_runner/src/screens/branch_graph.dart';

GraphCommit gc(String id, List<String> parents) => GraphCommit(id: id, parents: parents, time: DateTime(2026, 11, 30), subject: id);

void main() {
  group('layoutGraph', () {
    test('합친 커밋은 dev 줄에, 둘째 부모 선은 feat 줄에서 온다', () {
      // a(main) ← b(dev) ← m(dev, 부모 b, c), a ← c(feat)
      final l = layoutGraph(BranchHistory(
        branches: [(name: 'main', tip: 'a'), (name: 'dev', tip: 'm'), (name: 'feat', tip: 'c')],
        commits: [gc('a', []), gc('b', ['a']), gc('c', ['a']), gc('m', ['b', 'c'])],
      ));
      expect(l.lanes, ['main', 'dev', 'feat']);
      expect(l.dots.map((d) => (d.commit.id, d.lane, d.column, d.merge)),
          [('a', 0, 0, false), ('b', 1, 1, false), ('c', 2, 2, false), ('m', 1, 3, true)]);
      expect(l.edges, contains((fromLane: 2, fromColumn: 2, toLane: 1, toColumn: 3)));
      expect(l.edges, contains((fromLane: 0, fromColumn: 0, toLane: 2, toColumn: 2)));
    });

    test('어느 브랜치 줄에도 없는 커밋은 이외 브랜치 줄', () {
      final l = layoutGraph(BranchHistory(
        branches: [(name: 'main', tip: 'm')],
        commits: [gc('a', []), gc('x', ['a']), gc('m', ['a', 'x'])],
      ));
      expect(l.lanes, ['main', '이외 브랜치']);
      expect(l.dots.firstWhere((d) => d.commit.id == 'x').lane, 1);
    });

    test('같은 이름의 끝 두 개는 한 줄을 함께 쓴다', () {
      // a ← o(origin/main), a ← u(main, 올리지 않음)
      final l = layoutGraph(BranchHistory(
        branches: [(name: 'main', tip: 'o'), (name: 'main', tip: 'u')],
        commits: [gc('a', []), gc('o', ['a']), gc('u', ['a'])],
      ));
      expect(l.lanes, ['main']);
      expect(l.dots.map((d) => d.lane).toSet(), {0});
    });

    test('없는 부모는 선을 만들지 않는다', () {
      final l = layoutGraph(BranchHistory(branches: [(name: 'main', tip: 'b')], commits: [gc('b', ['gone'])]));
      expect(l.edges, isEmpty);
    });
  });

  group('BranchGraph', () {
    testWidgets('이름 칸과 지금 내 브랜치를 보여 주고 넓으면 오른쪽 끝부터', (tester) async {
      final commits = [for (var i = 0; i < 60; i++) gc('c$i', i == 0 ? [] : ['c${i - 1}'])];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 500,
            child: BranchGraph(history: BranchHistory(branches: [(name: 'main', tip: 'c59')], commits: commits, current: 'main')),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('main'), findsOneWidget);
      expect(find.text('지금 내 브랜치'), findsOneWidget);
      final s = tester
          .widgetList<SingleChildScrollView>(find.byType(SingleChildScrollView))
          .firstWhere((w) => w.scrollDirection == Axis.horizontal)
          .controller!;
      expect(s.position.maxScrollExtent, greaterThan(0));
      expect(s.offset, s.position.maxScrollExtent);
    });

    // main ← dev ← feat/a0 … feat/a11. 브랜치마다 1일씩 최근이고 커밋 하나씩 갖는다.
    BranchHistory many({String? current, int count = 12}) {
      final base = DateTime.now();
      final commits = [gc('m', []), gc('d', ['m'])];
      final branches = [(name: 'main', tip: 'm'), (name: 'dev', tip: 'd')];
      final times = {'main': base.subtract(const Duration(days: 40)), 'dev': base.subtract(const Duration(days: 39))};
      for (var i = 0; i < count; i++) {
        commits.add(GraphCommit(id: 'a$i', parents: const ['d'], time: base.subtract(Duration(days: count - i)), subject: 'a$i'));
        branches.add((name: 'feat/a$i', tip: 'a$i'));
        times['feat/a$i'] = base.subtract(Duration(days: count - i));
      }
      return BranchHistory(branches: branches, commits: commits, current: current, lastCommits: times);
    }

    PullCi pr(String head, int n, CiState state) => PullCi(number: n, title: 't', head: head, base: 'dev', url: 'u', state: state);

    group('줄 우선순위: main·dev → 지금 브랜치 → 열린 PR 브랜치 → 최근 커밋순, 최대 8줄', () {
      test('main·dev 가 먼저, 지금 브랜치, PR 브랜치(최근 순), 나머지 최근 순', () {
        final h = many(current: 'feat/a2'); // a11 이 가장 최근, a0 가 가장 오래됨
        final pulls = {'feat/a5': pr('feat/a5', 1, CiState.failed), 'feat/a1': pr('feat/a1', 2, CiState.passed)};
        expect(graphLaneNames(h, pulls), ['main', 'dev', 'feat/a2', 'feat/a5', 'feat/a1', 'feat/a11', 'feat/a10', 'feat/a9']);
      });

      test('PR 이 없고 지금 브랜치가 main 이면 main·dev 뒤는 최근 순', () {
        expect(graphLaneNames(many(current: 'main'), const {}), ['main', 'dev', 'feat/a11', 'feat/a10', 'feat/a9', 'feat/a8', 'feat/a7', 'feat/a6']);
      });

      test('8줄을 넘으면 우선순위가 낮은 것부터 빠지고, 빠진 브랜치는 최근 순으로 이외 목록에 간다', () {
        final h = many(current: 'feat/a0');
        final lanes = graphLaneNames(h, const {});
        expect(lanes, hasLength(maxGraphLanes));
        expect(lanes.take(3), ['main', 'dev', 'feat/a0'], reason: '지금 브랜치는 오래됐어도 올라온다');
        final others = otherBranchNames(h, lanes);
        expect(others, ['feat/a6', 'feat/a5', 'feat/a4', 'feat/a3', 'feat/a2', 'feat/a1']);
        expect(others.toSet().intersection(lanes.toSet()), isEmpty);
      });

      test('줄 수가 적으면 이외 목록은 비어 있다', () {
        final h = many(count: 3, current: 'dev');
        expect(otherBranchNames(h, graphLaneNames(h, const {})), isEmpty);
      });
    });

    test('목록에서 올린 브랜치는 8줄 제한과 상관없이 뒤에 붙고, 없는 이름은 무시한다', () {
      final h = many(current: 'dev');
      final lanes = graphLaneNames(h, const {}, pinned: ['feat/a0', 'nope', 'feat/a1']);
      expect(lanes, hasLength(maxGraphLanes + 2));
      expect(lanes.skip(maxGraphLanes), ['feat/a0', 'feat/a1'], reason: '올린 순서대로');
      expect(otherBranchNames(h, lanes), isNot(contains('feat/a0')));
    });

    test('stickyLaneCount: 앞쪽에서 main·dev 가 이어지는 만큼', () {
      expect(stickyLaneCount(['main', 'dev', 'feat/x']), 2);
      expect(stickyLaneCount(['dev', 'feat/x']), 1);
      expect(stickyLaneCount(['main', 'feat/x', 'dev']), 1);
      expect(stickyLaneCount(['feat/x', 'main']), 0);
      expect(stickyLaneCount(const []), 0);
    });

    Future<void> pumpMany(WidgetTester tester, {Size size = const Size(1200, 1400), GraphController? controller, int count = 12}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: BranchGraph(history: many(current: 'dev', count: count), controller: controller))),
      ));
      await tester.pumpAndSettle();
    }

    ScrollController vertical(WidgetTester tester) =>
        tester.widgetList<SingleChildScrollView>(find.byType(SingleChildScrollView)).where((w) => w.scrollDirection == Axis.vertical && w.controller != null).first.controller!;
    ScrollController horizontal(WidgetTester tester) =>
        tester.widgetList<SingleChildScrollView>(find.byType(SingleChildScrollView)).firstWhere((w) => w.scrollDirection == Axis.horizontal).controller!;

    // ---- 확대·축소 ----
    testWidgets('카드 오른쪽 위 − ＋ 버튼으로 확대·축소하고, 퍼센트를 누르면 원래 크기로 돌아간다', (tester) async {
      final c = GraphController();
      await pumpMany(tester, controller: c, size: const Size(700, 1400)); // 좁은 창이라 확대하면 가로로 넘어간다
      expect(find.text('100%'), findsOneWidget);
      final h = horizontal(tester);
      final before = h.position.maxScrollExtent;

      await tester.tap(find.byKey(const ValueKey('zoom-in')));
      await tester.pumpAndSettle();
      expect(find.text('125%'), findsOneWidget);
      expect(c.zoom, closeTo(1.25, 0.001));
      expect(horizontal(tester).position.maxScrollExtent, greaterThan(before), reason: '확대하면 스크롤 길이가 늘어난다');

      await tester.tap(find.byKey(const ValueKey('zoom-out')));
      await tester.tap(find.byKey(const ValueKey('zoom-out')));
      await tester.pumpAndSettle();
      expect(find.text('80%'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('zoom-reset')));
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);
    });

    testWidgets('배율은 ${(GraphController.minZoom * 100).round()}%~${(GraphController.maxZoom * 100).round()}% 안에서만 바뀌고 끝에서는 버튼이 흐려진다', (tester) async {
      final c = GraphController();
      await pumpMany(tester, controller: c);
      for (var i = 0; i < 12; i++) {
        c.zoomIn();
      }
      await tester.pumpAndSettle();
      expect(c.zoom, GraphController.maxZoom);
      expect(find.text('200%'), findsOneWidget);
      expect(c.canZoomIn, isFalse);
      for (var i = 0; i < 20; i++) {
        c.zoomOut();
      }
      await tester.pumpAndSettle();
      expect(c.zoom, GraphController.minZoom);
      expect(find.text('50%'), findsOneWidget);
      expect(c.canZoomOut, isFalse);
    });

    testWidgets('Ctrl+휠로도 확대·축소한다(그냥 휠은 스크롤)', (tester) async {
      final c = GraphController();
      await pumpMany(tester, controller: c);
      final at = tester.getCenter(find.byType(BranchGraph));
      await tester.sendEventToBinding(PointerScrollEvent(position: at, scrollDelta: const Offset(0, -40)));
      await tester.pump();
      expect(c.zoom, 1, reason: 'Ctrl 없이는 확대하지 않는다');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendEventToBinding(PointerScrollEvent(position: at, scrollDelta: const Offset(0, -40)));
      await tester.pump();
      expect(c.zoom, closeTo(1.1, 0.001));
      await tester.sendEventToBinding(PointerScrollEvent(position: at, scrollDelta: const Offset(0, 40)));
      await tester.pump();
      expect(c.zoom, closeTo(1.0, 0.001));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    });

    testWidgets('확대해도 알약을 눌러 줄을 올리거나 PR 을 고를 수 있다(누른 위치가 배율만큼 변환된다)', (tester) async {
      final picked = <String>[];
      final c = GraphController()..setZoom(1.5);
      tester.view.physicalSize = const Size(1400, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: BranchGraph(history: many(current: 'dev'), pulls: {'feat/a11': pr('feat/a11', 9, CiState.failed)}, onSelect: picked.add, controller: c),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('150%'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('lane-feat/a11')));
      expect(picked, ['feat/a11']);
    });

    testWidgets('확대한 채 목록에서 올린 줄도 보이는 영역 안으로 스크롤된다', (tester) async {
      final c = GraphController()..setZoom(1.5);
      await pumpMany(tester, controller: c);
      await tester.tap(find.byKey(const ValueKey('others')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('other-feat/a5')));
      await tester.pumpAndSettle();
      final card = tester.getRect(find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == const Color(0xFF141821)));
      expect(tester.getCenter(find.text('feat/a5')).dy, inInclusiveRange(card.top, card.bottom));
    });

    testWidgets('전체 화면 아이콘은 onFullscreen 이 있을 때만 카드 안에 있다', (tester) async {
      var opened = 0;
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: BranchGraph(history: many(current: 'dev'), onFullscreen: () => opened++)))));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('graph-fullscreen')), findsOneWidget);
      final card = tester.getRect(find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == const Color(0xFF141821)));
      final icon = tester.getCenter(find.byKey(const ValueKey('graph-fullscreen')));
      expect(card.contains(icon), isTrue, reason: '그래프 카드(플로우 박스) 안에 있다');
      expect(icon.dx, greaterThan(card.center.dx), reason: '오른쪽');
      expect(icon.dy, lessThan(card.center.dy), reason: '위쪽');
      await tester.tap(find.byKey(const ValueKey('graph-fullscreen')));
      expect(opened, 1);

      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: BranchGraph(history: many(current: 'dev'))))));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('graph-fullscreen')), findsNothing);
      expect(find.byKey(const ValueKey('zoom-in')), findsOneWidget, reason: '확대·축소는 늘 있다');
    });

    // ---- 눌리는 느낌 ----
    Color? fillOf(WidgetTester tester, String key) =>
        (tester.widget<AnimatedContainer>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(AnimatedContainer)).first).decoration as BoxDecoration).color;

    testWidgets('이외 브랜치 버튼: 손 모양 커서, 올리면 밝아지고, 누르는 동안 더 밝고 살짝 작아진다', (tester) async {
      await pumpMany(tester);
      const key = 'others';
      final regions = tester.widgetList<MouseRegion>(find.descendant(of: find.byKey(const ValueKey(key)), matching: find.byType(MouseRegion)));
      expect(regions.any((r) => r.cursor == SystemMouseCursors.click), isTrue, reason: '손 모양 커서');
      expect(fillOf(tester, key), const Color(0xFF232836), reason: '평소');

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey(key))));
      await tester.pump(const Duration(milliseconds: 200));
      expect(fillOf(tester, key), const Color(0xFF2E3548), reason: '올리면 밝아진다');

      await mouse.down(tester.getCenter(find.byKey(const ValueKey(key))));
      await tester.pump(const Duration(milliseconds: 200));
      expect(fillOf(tester, key), const Color(0xFF3A4156), reason: '누르는 동안 더 밝다');
      final scale = tester.widget<AnimatedScale>(find.descendant(of: find.byKey(const ValueKey(key)), matching: find.byType(AnimatedScale)).first).scale;
      expect(scale, lessThan(1), reason: '살짝 작아진다');
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 200));

      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 200));
      expect(fillOf(tester, key), const Color(0xFF232836), reason: '벗어나면 원래대로');
    });

    testWidgets('이외 목록의 행: 올리면 배경이 바뀌고 ＋ 아이콘이 진해진다', (tester) async {
      await pumpMany(tester);
      await tester.tap(find.byKey(const ValueKey('others')));
      await tester.pumpAndSettle();
      const key = 'other-feat/a5';
      final plus = find.descendant(of: find.byKey(const ValueKey(key)), matching: find.byIcon(Icons.add_circle_outline));
      expect(plus, findsOneWidget, reason: '눌러서 더하는 행임을 알리는 ＋');
      final before = tester.widget<Icon>(plus).color;
      Color? rowFill(String k) =>
          tester.widget<Container>(find.descendant(of: find.byKey(ValueKey(k)), matching: find.byType(Container)).first).color;
      expect(rowFill(key), Colors.transparent);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey(key))));
      await tester.pump(const Duration(milliseconds: 200));
      expect(rowFill(key), isNot(Colors.transparent), reason: '올리면 배경이 생긴다');
      expect(rowFill('other-feat/a4'), Colors.transparent, reason: '한 번에 한 행만 켜진다');
      expect(tester.widget<Icon>(plus).color, isNot(before), reason: '＋ 가 진해진다');
    });

    testWidgets('눌리는 알약(이외 브랜치 줄·PR 알약)과 올린 줄의 ✕ 도 올리면 반응한다', (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = GraphController();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: BranchGraph(history: many(current: 'dev'), pulls: {'feat/a11': pr('feat/a11', 9, CiState.passed)}, onSelect: (_) {}, controller: c))),
      ));
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      final v = vertical(tester);
      for (final key in ['lane-feat/a11', 'others-lane']) {
        // 이외 브랜치 줄은 맨 아래라 그래프를 끝까지 내려야 보인다. (ensureVisible 은 줄을 고정 줄 가림판 밑으로 끌어올려 눌 수 없게 만든다)
        v.jumpTo(key == 'others-lane' ? v.position.maxScrollExtent : 0);
        await tester.pumpAndSettle();
        expect(fillOf(tester, key), const Color(0xFF232836), reason: '$key 평소');
        await mouse.moveTo(tester.getCenter(find.byKey(ValueKey(key))));
        await tester.pump(const Duration(milliseconds: 200));
        expect(fillOf(tester, key), const Color(0xFF2E3548), reason: '$key 올리면');
        await mouse.moveTo(Offset.zero);
        await tester.pump(const Duration(milliseconds: 200));
      }
      // ✕ 는 올리면 동그란 배경이 생긴다
      c.pin('feat/a0');
      await tester.pumpAndSettle();
      expect(fillOf(tester, 'unpin-feat/a0'), Colors.transparent);
      await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('unpin-feat/a0'))));
      await tester.pump(const Duration(milliseconds: 200));
      expect(fillOf(tester, 'unpin-feat/a0'), isNot(Colors.transparent));
    });

    testWidgets('PR 이 없는 알약(main)도 눌리고, 눌러서 고를 수 있다', (tester) async {
      await pumpMany(tester);
      // 모든 줄의 알약은 눌러서 그 줄을 고른다(PR 이 없어도)
      final main = find.ancestor(of: find.text('main'), matching: find.byType(MouseRegion));
      final regions = tester.widgetList<MouseRegion>(main).where((r) => r.cursor == SystemMouseCursors.click);
      expect(regions, isNotEmpty);
    });

    testWidgets('이외 목록의 행을 누르면 그 브랜치가 그래프 줄로 올라오고, 목록에서는 빠진다', (tester) async {
      await pumpMany(tester);
      await tester.tap(find.byKey(const ValueKey('others')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('other-feat/a5')), findsOneWidget);
      expect(find.text('이외 브랜치 6개 ▴'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('other-feat/a5')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('other-feat/a5')), findsNothing, reason: '이제 줄이라 목록에서 빠진다');
      expect(find.byKey(const ValueKey('unpin-feat/a5')), findsOneWidget, reason: '올린 줄은 알약의 ✕ 로 내린다');
      expect(find.text('feat/a5'), findsOneWidget, reason: '그래프 줄의 알약');
      expect(find.text('이외 브랜치 5개 ▴'), findsOneWidget);
      expect(vertical(tester).position.maxScrollExtent, greaterThan(0));
      // 올린 줄은 맨 아래에 붙는데, 카드 안(보이는 영역)으로 스크롤해서 보여 준다
      final card = tester.getRect(find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == const Color(0xFF141821)));
      final pill = tester.getCenter(find.text('feat/a5')).dy;
      expect(pill, inInclusiveRange(card.top, card.bottom), reason: '새로 올린 줄이 보이는 영역 안에 있다');
      expect(vertical(tester).offset, greaterThan(0), reason: '그 줄로 내려갔다');

      await tester.tap(find.byKey(const ValueKey('unpin-feat/a5')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unpin-feat/a5')), findsNothing);
      expect(find.byKey(const ValueKey('other-feat/a5')), findsOneWidget, reason: '내리면 다시 목록으로');
      expect(find.text('이외 브랜치 6개 ▴'), findsOneWidget);
    });

    testWidgets('PR 이 있는 브랜치를 목록에서 누르면 줄로 올리고 그 PR 도 고르고, PR 이 없으면 줄만 올린다', (tester) async {
      final picked = <String>[];
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // PR 브랜치 10개: 우선순위로 main·dev 뒤에 6개(a9..a4)만 줄이 되고, a3..a0(PR 있음)과 a10·a11(PR 없음)은 목록에 남는다
      final pulls = {for (var i = 0; i < 10; i++) 'feat/a$i': pr('feat/a$i', 100 + i, CiState.passed)};
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: BranchGraph(history: many(current: 'dev'), pulls: pulls, onSelect: picked.add))),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lane-feat/a4')), findsOneWidget);
      expect(find.byKey(const ValueKey('lane-feat/a3')), findsNothing, reason: '줄에 못 오른 PR 브랜치');
      await tester.tap(find.byKey(const ValueKey('others')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('other-feat/a11')));
      await tester.pumpAndSettle();
      expect(picked, isEmpty, reason: 'PR 이 없으면 줄만 올린다');
      expect(find.byKey(const ValueKey('unpin-feat/a11')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('other-feat/a3')));
      await tester.pumpAndSettle();
      expect(picked, ['feat/a3'], reason: 'PR 이 있으면 그 PR 도 고른다');
      expect(find.byKey(const ValueKey('lane-feat/a3')), findsOneWidget, reason: '이제 줄이라 알약을 눌러 PR 을 고를 수 있다');
    });

    testWidgets('main·dev 줄은 세로로 넘겨도 제자리에 붙어 있고, 다른 줄은 따라 올라간다', (tester) async {
      await pumpMany(tester);
      final v = vertical(tester);
      expect(v.position.maxScrollExtent, greaterThan(50));
      final mainBefore = tester.getTopLeft(find.text('main')).dy;
      final devBefore = tester.getTopLeft(find.text('dev')).dy;
      final otherBefore = tester.getTopLeft(find.text('feat/a11')).dy;
      v.jumpTo(60);
      await tester.pump();
      expect(tester.getTopLeft(find.text('main')).dy, mainBefore, reason: '고정');
      expect(tester.getTopLeft(find.text('dev')).dy, devBefore, reason: '고정');
      expect(tester.getTopLeft(find.text('feat/a11')).dy, otherBefore - 60, reason: '일반 줄은 스크롤된다');
    });

    testWidgets('가로로 밀려 main·dev 알약이 화면 밖으로 나가면 왼쪽에 이름표가 따라오고, 되돌아오면 사라진다', (tester) async {
      await pumpMany(tester, size: const Size(500, 1400));
      final h = horizontal(tester);
      expect(h.position.maxScrollExtent, greaterThan(0));
      expect(find.byKey(const ValueKey('sticky-main')), findsOneWidget);
      expect(find.byKey(const ValueKey('sticky-dev')), findsOneWidget);
      h.jumpTo(0);
      await tester.pump();
      expect(find.byKey(const ValueKey('sticky-main')), findsNothing);
      expect(find.byKey(const ValueKey('sticky-dev')), findsNothing);
    });

    test('commitDayLabel: 오늘·어제·N일 전·날짜', () {
      final now = DateTime(2026, 12, 2, 15);
      expect(commitDayLabel(DateTime(2026, 12, 2, 1), now), '오늘');
      expect(commitDayLabel(DateTime(2026, 12, 1, 23), now), '어제');
      expect(commitDayLabel(DateTime(2026, 11, 29), now), '3일 전');
      expect(commitDayLabel(DateTime(2026, 10, 20), now), '10월 20일');
    });

    testWidgets('이외 브랜치 알약에 개수가 적히고, 누르면 그래프 아래에 목록이 펼쳐지고 다시 누르면 접힌다', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: BranchGraph(history: many(current: 'dev'))))));
      await tester.pumpAndSettle();
      expect(find.text('이외 브랜치'), findsOneWidget, reason: '줄의 알약');
      expect(find.text('이외 브랜치 6개 ▾'), findsOneWidget, reason: '12개 중 줄이 된 건 main·dev 포함 8줄, 그래프 밖 브랜치는 6개. 줄이 스크롤 밖에 있어도 누를 수 있는 버튼');
      expect(find.textContaining('마지막 커밋이 최근인 순'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('others')));
      await tester.pumpAndSettle();
      expect(find.textContaining('이외 브랜치 6개 · 마지막 커밋이 최근인 순'), findsOneWidget);
      expect(find.text('이외 브랜치 6개 ▴'), findsOneWidget);
      // 최신순: 줄이 된 건 a11..a6, 목록은 a5 → a0
      final order = [for (var i = 5; i >= 0; i--) tester.getTopLeft(find.text('feat/a$i')).dy];
      expect(order, [...order]..sort(), reason: 'a5 가 맨 위, a0 가 맨 아래');
      expect(find.text('7일 전'), findsOneWidget); // a5: 지금 - (12-5)일

      await tester.tap(find.byKey(const ValueKey('others')));
      await tester.pumpAndSettle();
      expect(find.textContaining('마지막 커밋이 최근인 순'), findsNothing);
    });

    testWidgets('줄로 못 그린 브랜치가 없으면 이외 줄·버튼을 만들지 않고, 있으면 커밋이 없어도 목록에 이름이 남는다', (tester) async {
      final h = BranchHistory(
        branches: [(name: 'main', tip: 'a'), (name: 'old', tip: 'gone')],
        commits: [gc('a', [])],
        current: 'main',
        lastCommits: {'main': DateTime(2026, 12, 1), 'old': DateTime(2026, 9, 1)},
      );
      // old 는 커밋이 그래프(최근 30일)에 없어도 줄 8개 안이면 줄이 된다. 줄을 1로 줄여 이외로 보낸다.
      expect(otherBranchNames(h, graphLaneNames(h, const {}, max: 1, showAllUpTo: 0)), ['old']);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: BranchGraph(history: BranchHistory(branches: [(name: 'main', tip: 'a')], commits: [gc('a', [])], current: 'main')))));
      expect(find.text('이외 브랜치'), findsNothing, reason: '이외로 보낼 브랜치가 없으면 줄을 만들지 않는다');
    });

    testWidgets('줄이 많으면 카드 높이를 제한하고 세로로 넘길 수 있다', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: BranchGraph(history: many(current: 'dev'))))));
      await tester.pumpAndSettle();
      final vertical = tester
          .widgetList<SingleChildScrollView>(find.byType(SingleChildScrollView))
          .where((w) => w.scrollDirection == Axis.vertical && w.controller != null)
          .first
          .controller!;
      expect(vertical.position.maxScrollExtent, greaterThan(0), reason: '줄 9개(이외 포함)는 카드보다 길다');
      final card = tester.getSize(find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == const Color(0xFF141821)));
      expect(card.height, lessThanOrEqualTo(440 + 24 + 16 + 26 + 1), reason: '스크롤 영역과 고정 눈금 합쳐 440 + 안쪽 여백 24 + 간격 16 + 이외 브랜치 버튼 26');
    });

    testWidgets('커밋이 하나도 없으면 안내와 함께 브랜치 이름 목록을 보여 준다', (tester) async {
      final h = BranchHistory(
        branches: [(name: 'main', tip: 'a'), (name: 'dev', tip: 'b')],
        commits: const [],
        lastCommits: {'main': DateTime(2026, 8, 1), 'dev': DateTime(2026, 9, 1)},
      );
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: BranchGraph(history: h)))));
      await tester.pumpAndSettle();
      expect(find.text('아직 커밋이 없어요'), findsOneWidget);
      expect(find.text('dev'), findsOneWidget);
      expect(find.text('main'), findsOneWidget);
    });

    testWidgets('커밋이 없으면 안내 문구', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: BranchGraph(history: BranchHistory(branches: [], commits: [])))));
      expect(find.text('아직 커밋이 없어요'), findsOneWidget);
    });
  });
}
