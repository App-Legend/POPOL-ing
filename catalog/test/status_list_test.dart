import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_catalog/src/run_info.dart';
import 'package:popoling_catalog/src/status_list.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';

void main() {
  final now = DateTime(2026, 11, 27, 12);

  Future<List<Object?>> pump(WidgetTester tester) async {
    final opened = <Object?>[];
    final runs = FakeRunInfoSource({
      'shop-clone': RunInfo(lastRunAt: now.subtract(const Duration(hours: 1)), lastSucceeded: false),
      'weather-bot': RunInfo(lastRunAt: now.subtract(const Duration(days: 249)), lastSucceeded: true),
      'my-team-project': RunInfo(lastRunAt: now.subtract(const Duration(days: 1)), lastSucceeded: true),
    });
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(body: StatusList(projects: FakeProjectRepository.withSamples(), runs: runs, clock: () => now)),
      onGenerateRoute: (s) {
        opened.add(s.arguments);
        return MaterialPageRoute(settings: s, builder: (_) => Text('열림 ${s.name}'));
      },
    ));
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets('shows failed and stale projects only', (tester) async {
    await pump(tester);
    expect(find.text('실패 · 눌러서 원인 보기'), findsOneWidget);
    expect(find.text('오래됨 · 8개월'), findsOneWidget);
    expect(find.text('shop-clone'), findsOneWidget);
    expect(find.text('weather-bot'), findsOneWidget);
    expect(find.text('my-team-project'), findsNothing);
  });

  testWidgets('rows show mascot by state', (tester) async {
    await pump(tester);
    final poses = tester.widgetList<Mascot>(find.byType(Mascot)).map((m) => m.pose).toList();
    expect(poses, unorderedEquals([MascotPose.fallen, MascotPose.sleeping]));
  });

  testWidgets('heading shown with rows', (tester) async {
    await pump(tester);
    expect(find.text('지금 상태'), findsOneWidget);
  });

  testWidgets('nothing to show hides heading', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: StatusList(projects: FakeProjectRepository(), runs: FakeRunInfoSource(), clock: () => now)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('지금 상태'), findsNothing);
  });

  testWidgets('tapping failed opens dashboard with id', (tester) async {
    final opened = await pump(tester);
    await tester.tap(find.text('shop-clone'));
    await tester.pumpAndSettle();
    expect(find.text('열림 /dashboard'), findsOneWidget);
    expect(opened.last, 'shop-clone');
  });

  testWidgets('실패를 눌러 원인을 보고 돌아오면 `실패 · 확인함`으로 흐리게 바뀐다', (tester) async {
    await pump(tester);
    await tester.tap(find.text('shop-clone'));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(find.text('실패 · 눌러서 원인 보기'), findsNothing);
    expect(find.text('실패 · 확인함'), findsOneWidget);
    expect(find.text('shop-clone'), findsOneWidget, reason: '목록에는 남아 다시 들어갈 수 있다');
  });

  testWidgets('#348 확인한 뒤 항목 하나만 다시 켰다 또 실패하면 새 실패로 보인다', (tester) async {
    RunInfo info(int failures, ItemState state) => RunInfo(failures: failures, states: [ItemState.ready, state]); // 전체 실행 기록이 없다(null)
    final runs = FakeRunInfoSource({'shop-clone': info(1, ItemState.crashed)});
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(body: StatusList(projects: FakeProjectRepository.withSamples(), runs: runs, clock: () => now)),
      onGenerateRoute: (s) => MaterialPageRoute(settings: s, builder: (_) => const Text('열림')),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('shop-clone'));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    runs.update({'shop-clone': info(1, ItemState.crashed)});
    await tester.pumpAndSettle();
    expect(find.text('실패 · 확인함'), findsOneWidget, reason: '새로 실패한 것이 없으면 그대로');
    runs.update({'shop-clone': info(2, ItemState.crashed)});
    await tester.pumpAndSettle();
    expect(find.text('실패 · 눌러서 원인 보기'), findsOneWidget);
  });

  testWidgets('앱을 다시 켜 항목이 모두 중지로 읽혀도 마지막 실행이 실패면 실패로 보인다', (tester) async {
    final runs = FakeRunInfoSource({
      'shop-clone': RunInfo(lastRunAt: now.subtract(const Duration(hours: 1)), lastSucceeded: false, states: const [ItemState.stopped, ItemState.stopped]),
    });
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(body: StatusList(projects: FakeProjectRepository.withSamples(), runs: runs, clock: () => now)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('실패 · 눌러서 원인 보기'), findsOneWidget);
  });
}
