import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_catalog/src/catalog_view.dart';
import 'package:popoling_catalog/src/field/field_art.dart';
import 'package:popoling_catalog/src/field/field_lineup.dart';
import 'package:popoling_catalog/src/field/field_motion.dart';
import 'package:popoling_catalog/src/field/field_panel.dart';
import 'package:popoling_catalog/src/run_info.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/ui.dart';

final now = DateTime(2026, 11, 28, 10);

CatalogEntry entry(String id, RunInfo run, {int services = 1}) => CatalogEntry(
      Project(
        id: id,
        name: id,
        folderPath: '/projects/$id',
        registeredAt: DateTime(2026, 1, 1),
        config: ProjectConfig(services: [
          for (var i = 0; i < services; i++) ProcessService(id: 's$i', command: const ['npm', 'start']),
        ]),
      ),
      run,
    );

RunInfo running(int n) => RunInfo(lastRunAt: now, lastSucceeded: true, running: n);
RunInfo failed({int daysAgo = 1}) => RunInfo(lastRunAt: now.subtract(Duration(days: daysAgo)), lastSucceeded: false);
RunInfo stopped({int daysAgo = 1}) => RunInfo(lastRunAt: now.subtract(Duration(days: daysAgo)), lastSucceeded: true);

void main() {
  test('score counts every project, not only the first four lanes', () {
    final lineup = fieldLineup([
      for (var i = 0; i < 5; i++) entry('run$i', running(1)),
      entry('bad1', failed()),
      entry('bad2', failed()),
    ], now);
    expect(lineup.running, 5);
    expect(lineup.fallen, 2);
    expect(lineup.score, '5 실행 · 2 실패 · 0 대기');
  });

  test('running status does not claim ready', () {
    final lineup = fieldLineup([entry('api', running(1), services: 2)], now);
    expect(lineup.lanes.single.status, '실행 중 · 1/2');
  });

  test('a stale project that failed stays on a lane as fallen', () {
    final lineup = fieldLineup([entry('old-bad', failed(daysAgo: 200))], now);
    expect(lineup.bench, isNull);
    expect(lineup.lanes.single.pose, FieldPose.fallen);
    expect(lineup.fallen, 1);
  });

  test('bench takes the oldest stale project and counts the rest', () {
    final lineup = fieldLineup([
      entry('old', stopped(daysAgo: 120)),
      entry('older', stopped(daysAgo: 300)),
      entry('oldest', stopped(daysAgo: 400)),
      entry('fresh', stopped()),
    ], now);
    expect(lineup.bench!.$1, 'oldest');
    expect(lineup.bench!.$2, endsWith('외 2개'));
    expect(lineup.lanes, isEmpty, reason: '중지된 fresh 는 레인이 아니라 출발 대기에 선다');
    expect(lineup.waiting!.$1, '출발 대기 1');
  });

  test('a project whose config is broken says so on its lane', () {
    final broken = CatalogEntry(
      Project(id: 'broken', name: 'broken', folderPath: '/p', registeredAt: DateTime(2026), configIssues: const [ConfigIssue(path: '', message: 'x')]),
      RunInfo.none,
    );
    final lineup = fieldLineup([broken], now);
    expect(lineup.lanes, isEmpty);
    expect(lineup.waiting!.$2, '설정 오류 1');
  });

  test('명령 확인 전인 프로젝트는 출발 대기에 "확인 필요"로 센다', () {
    final fresh = CatalogEntry(
      Project(id: 'fresh', name: 'fresh', folderPath: '/p', registeredAt: DateTime(2026), configIssues: const [ConfigIssue.unconfirmedCommands]),
      RunInfo.none,
    );
    expect(fieldLineup([fresh], now).waiting!.$2, '확인 필요 1');
  });

  test('레인에는 실패·실행 중만 서고, 실패가 맨 앞이다. 나머지는 출발 대기로 묶는다', () {
    final noCommand = CatalogEntry(Project(id: 'bare', name: 'bare', folderPath: '/p', registeredAt: DateTime(2026)), RunInfo.none);
    final lineup = fieldLineup([entry('up', running(1)), entry('idle', stopped()), noCommand, entry('bad', failed())], now);
    expect([for (final l in lineup.lanes) l.name], ['bad', 'up']);
    expect(lineup.waiting, ('출발 대기 2', '중지 1 · 방법 없음 1'));
    expect(lineup.waitingCount, 2);
    expect(lineup.score, '1 실행 · 1 실패 · 2 대기');
  });

  test('레인 6개를 넘으면 6번째 레인을 "외 N개"로 묶는다', () {
    final lineup = fieldLineup([
      for (var i = 0; i < 8; i++) entry('run$i', running(1)),
      for (var i = 0; i < 2; i++) entry('bad$i', failed()),
    ], now);
    expect(fieldLaneCount, 6, reason: '낮 경기장은 6레인이고, 패널 크기에 맞춰 그린다(#216)');
    expect(lineup.lanes.length, fieldLaneCount);
    expect([for (final l in lineup.lanes.take(2)) l.pose], [FieldPose.fallen, FieldPose.fallen]);
    final crowd = lineup.lanes.last;
    expect(crowd.crowd, isTrue);
    expect(crowd.name, '외 5개');
    expect(crowd.status, '실행 중 5');
    expect(lineup.running, 8, reason: '전광판은 묶인 것까지 센다');
  });

  test('딱 6개면 묶지 않는다', () {
    final lineup = fieldLineup([for (var i = 0; i < 6; i++) entry('run$i', running(1))], now);
    expect(lineup.lanes.length, 6);
    expect(lineup.lanes.any((l) => l.crowd), isFalse);
  });

  Future<void> pumpField(WidgetTester tester, {bool reduceMotion = false}) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lineup = fieldLineup([entry('a', running(1)), entry('b', failed())], now);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: reduceMotion), child: child!),
      home: Scaffold(body: Row(children: [const Spacer(), FieldPanel(lineup: lineup)])),
    ));
  }

  int tickOf(WidgetTester tester) => (tester.widget<CustomPaint>(find.byKey(const ValueKey('field-paint'))).painter! as FieldPainter).tick.value;
  const oneTick = Duration(milliseconds: 1000 ~/ fieldTicksPerSecond);

  testWidgets('운동장 시계는 1초에 fieldTicksPerSecond 번 넘어간다', (tester) async {
    await pumpField(tester);
    expect(tickOf(tester), 0);
    await tester.pump(oneTick);
    expect(tickOf(tester), 1);
    await tester.pump(oneTick * 9);
    expect(tickOf(tester), 10);
  });

  testWidgets('애니메이션 줄이기를 켜면 멈춘 그림 그대로', (tester) async {
    await pumpField(tester, reduceMotion: true);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tickOf(tester), 0);
  });

  testWidgets('운동장을 접으면 멈추고, 펼치면 다시 움직인다', (tester) async {
    await pumpField(tester);
    await tester.tap(find.byTooltip('운동장 숨기기'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip('운동장 보기'));
    await tester.pump();
    expect(tickOf(tester), 0, reason: '접은 동안은 넘어가지 않았다');
    await tester.pump(oneTick);
    expect(tickOf(tester), 1);
  });

  testWidgets('좁은 창이면 접힌 채로 시작하고, 넓어지면 펼쳐진다', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lineup = fieldLineup([entry('a', running(1))], now);
    Widget app(bool narrow) => MaterialApp(
          theme: buildTheme(),
          builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: child!),
          home: Scaffold(body: Row(children: [const Spacer(), FieldPanel(lineup: lineup, narrow: narrow)])),
        );
    await tester.pumpWidget(app(true));
    expect(find.byTooltip('운동장 보기'), findsOneWidget);

    // 좁아도 직접 펼칠 수 있다.
    await tester.tap(find.byTooltip('운동장 보기'));
    await tester.pump();
    expect(find.byTooltip('운동장 숨기기'), findsOneWidget);

    await tester.pumpWidget(app(false));
    expect(find.byTooltip('운동장 숨기기'), findsOneWidget);
    await tester.pumpWidget(app(true));
    expect(find.byTooltip('운동장 보기'), findsOneWidget, reason: '다시 좁아지면 다시 접힌다');
  });

  Future<void> pumpTappable(WidgetTester tester, FieldLineup lineup, {void Function(String)? onOpen, void Function(double)? onWidth, double width = 300}) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: child!),
      home: Scaffold(body: Row(children: [const Spacer(), FieldPanel(lineup: lineup, onOpen: onOpen, width: width, onWidthChanged: onWidth)])),
    ));
  }

  testWidgets('레인의 캐릭터를 누르면 그 프로젝트를 연다', (tester) async {
    String? opened;
    await pumpTappable(tester, fieldLineup([entry('up', running(1)), entry('bad', failed())], now), onOpen: (id) => opened = id);
    await tester.tap(find.byTooltip('bad 열기'));
    expect(opened, 'bad');
    await tester.tap(find.byTooltip('up 열기'));
    expect(opened, 'up');
  });

  testWidgets('벤치의 오래된 프로젝트도 누르면 열고, 외 N개 묶음은 누를 수 없다', (tester) async {
    String? opened;
    await pumpTappable(
      tester,
      fieldLineup([for (var i = 0; i < 7; i++) entry('run$i', running(1)), entry('old', stopped(daysAgo: 200))], now),
      onOpen: (id) => opened = id,
    );
    await tester.tap(find.byTooltip('old 열기'));
    expect(opened, 'old');
    expect(find.byTooltip('외 2개 열기'), findsNothing);
  });

  testWidgets('왼쪽 경계를 끌면 운동장 폭이 바뀌고, 240~420 을 넘지 않는다', (tester) async {
    double? saved;
    await pumpTappable(tester, fieldLineup([entry('up', running(1))], now), onWidth: (w) => saved = w);
    final handle = find.byKey(const ValueKey('field-resize'));
    await tester.drag(handle, const Offset(-60, 0));
    await tester.pump();
    expect(tester.getSize(find.byType(FieldPanel)).width, 400, reason: '운동장 360 + 오른쪽 띠 40');
    expect(saved, 360);
    await tester.drag(handle, const Offset(-200, 0));
    await tester.pump();
    expect(saved, 420);
    await tester.drag(handle, const Offset(400, 0));
    await tester.pump();
    expect(saved, 240);
  });

  testWidgets('field fits a 1280x720 window without overflow', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lineup = fieldLineup([entry('a', running(1)), entry('b', stopped(daysAgo: 200))], now);
    await tester.pumpWidget(MaterialApp(
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: child!), // 운동장 애니메이션 끄기(pumpAndSettle 이 끝나게)

      theme: buildTheme(),
      home: Scaffold(body: Row(children: [const Spacer(), FieldPanel(lineup: lineup)])),
    ));
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel(RegExp('1 실행 · 0 실패 · 0 대기')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('출발 대기')), findsNothing, reason: '200일 지난 b 는 벤치에 있다');
  });

  testWidgets('패널이 길면 아래 잔디를 늘려서, 벤치·코치가 빈칸 없이 바닥에 붙는다', (tester) async {
    final lineup = fieldLineup([entry('up', running(1)), entry('old', stopped(daysAgo: 200))], now);
    await pumpTappable(tester, lineup); // 1280x1000, 폭 300: 폭에 맞추면 세로가 남는다
    Rect plateOf(String text) => tester.getRect(find.ancestor(of: find.text(text), matching: find.byKey(const ValueKey('field-plate'))));
    final bottom = tester.getRect(find.byType(FieldPanel)).bottom;
    const s = 300 / fieldArtWidth;
    expect(bottom - plateOf('old').top, closeTo(59 * s, 1), reason: '벤치 이름표는 그림 바닥에서 59칸 위');
    expect(bottom - plateOf('포폴링 코치').top, closeTo(46 * s, 1), reason: '코치 이름표는 그림 바닥에서 46칸 위');
  });

  testWidgets('이름표·전광판·코치는 진짜 글자로 보인다(그림이 아직 안 불려도)', (tester) async {
    final lineup = fieldLineup([
      entry('up', running(1)),
      entry('bad', failed()),
      entry('idle', stopped()),
      entry('old', stopped(daysAgo: 200)),
    ], now);
    await pumpTappable(tester, lineup);
    for (final text in ['포폴링 운동장', 'up', '실행 중 · 1/1', 'bad', '실패 · 원인 보기', '출발 대기 1', '중지 1', 'old', '포폴링 코치', '지켜보는 중']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.textContaining('1 실행 · 1 실패 · 1 대기', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('가장 좁은 폭(240)·낮은 창에서도 이름표가 넘치거나 겹치지 않는다', (tester) async {
    tester.view.physicalSize = const Size(960, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lineup = fieldLineup([
      for (var i = 0; i < 6; i++) entry('a-very-long-project-name-$i', running(1)),
      entry('idle', stopped()),
      entry('old', stopped(daysAgo: 200)),
    ], now);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: child!),
      home: Scaffold(body: Row(children: [const Spacer(), FieldPanel(lineup: lineup, width: FieldPanel.minWidth)])),
    ));
    expect(tester.takeException(), isNull);
    final plates = [
      for (final e in find.byKey(const ValueKey('field-plate')).evaluate()) tester.getRect(find.byWidget(e.widget)),
    ];
    expect(plates.length, 9, reason: '레인 6 + 출발 대기 + 벤치 + 코치');
    final panel = tester.getRect(find.byType(FieldPanel));
    for (final (i, a) in plates.indexed) {
      expect(panel.contains(a.topLeft) && panel.contains(a.bottomRight - const Offset(0.1, 0.1)), isTrue, reason: '이름표 $i 가 운동장 밖으로 나감: $a');
      for (final b in plates.skip(i + 1)) {
        expect(a.overlaps(b), isFalse, reason: '이름표가 겹침: $a / $b');
      }
    }
  });
}
