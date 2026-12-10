import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:popoling_catalog/src/catalog_screen.dart';
import 'package:popoling_catalog/src/home_layout.dart';
import 'package:popoling_catalog/src/orchestrator_run_info.dart';
import 'package:popoling_catalog/src/run_info.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';

final now = DateTime(2026, 11, 16, 15);

/// 처음 한 번은 목록을 읽지 못하고, 그다음부터는 읽는 저장소.
class _FailOnceRepository extends FakeProjectRepository {
  _FailOnceRepository() : super(projects: SampleProjects.all);

  var watches = 0;

  @override
  Stream<List<Project>> watchProjects() {
    watches++;
    return watches == 1 ? Stream.error(ProjectNotFoundException('sample')) : super.watchProjects();
  }
}

/// 카드에서 다른 화면으로 넘어간 기록.
class Opened {
  String? route;
  Object? arguments;
}

Future<Opened> open(WidgetTester tester,
    {ProjectRepository? projects, RunInfoSource? runs, Orchestrator? runner, EnvChecker? env, QaRunner? qa, HomeLayoutStore? layout, ProjectSetupPanels? setup, double width = 1280}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final opened = Opened();
  final repo = projects ?? FakeProjectRepository.withSamples();
  WidgetBuilder page(String name) => (context) {
        opened
          ..route = name
          ..arguments = ModalRoute.of(context)!.settings.arguments;
        return Scaffold(body: Text('열린 화면 $name'));
      };
  await tester.pumpWidget(MaterialApp(
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: child!), // 운동장 애니메이션 끄기(pumpAndSettle 이 끝나게)

    theme: buildTheme(),
    home: CatalogScreen(
      projects: repo,
      runs: runs ?? FakeRunInfoSource.samples(clock: () => now),
      runner: runner ?? FakeOrchestrator(repo),
      env: env,
      qa: qa,
      layout: layout,
      setup: setup,
      clock: () => now,
    ),
    routes: {for (final r in ['/dashboard', '/settings', '/add-project']) r: page(r)},
  ));
  await tester.pumpAndSettle();
  return opened;
}

/// 화면에 보이는 카드의 프로젝트 ID, 보이는 순서대로.
List<String> shownCards(WidgetTester tester) => [
      for (final w in tester.widgetList(find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('catalog-card-'))))
        (w.key! as ValueKey<String>).value.substring('catalog-card-'.length),
    ];

Finder inCard(String id, Finder matching) => find.descendant(of: find.byKey(ValueKey('catalog-card-$id')), matching: matching);

Future<void> tapChip(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(ChoiceChip, label));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('설정 파일이 깨진 프로젝트는 실행 방법 없음이 아니라 설정 오류로 보인다', (tester) async {
    final broken = Project(
      id: 'broken',
      name: 'broken',
      folderPath: '/projects/broken',
      registeredAt: DateTime(2026, 11, 1),
      configIssues: const [ConfigIssue(path: '', message: 'popoling.yaml 을 읽지 못했어요.', line: 4)],
    );
    await open(tester, projects: FakeProjectRepository(projects: [broken]));
    expect(inCard('broken', find.text('설정 오류')), findsOneWidget);
    expect(inCard('broken', find.text('실행 방법 없음')), findsNothing);
    expect(inCard('broken', find.text('설정 파일에 고칠 곳이 1개 있어요. [열기]를 눌러 설정 탭에서 확인해 주세요.')), findsOneWidget);
  });

  testWidgets('명령을 아직 확인하지 않은 프로젝트는 설정 오류가 아니라 명령 확인 필요로 보인다', (tester) async {
    final fresh = Project(
      id: 'fresh',
      name: 'fresh',
      folderPath: '/projects/fresh',
      registeredAt: DateTime(2026, 11, 1),
      config: ProjectConfig(services: [ProcessService(id: 'web', command: const ['npm', 'start'])]),
      configIssues: const [ConfigIssue.unconfirmedCommands],
    );
    final opened = await open(tester, projects: FakeProjectRepository(projects: [fresh]));
    expect(inCard('fresh', find.text('명령 확인 필요')), findsOneWidget);
    expect(inCard('fresh', find.text('설정 오류')), findsNothing);
    expect(inCard('fresh', find.text('처음 실행하기 전에 실행할 명령을 확인해 주세요. [명령 확인]을 누르면 프로젝트 화면이 열려요.')), findsOneWidget);
    expect(inCard('fresh', find.text('전체 실행')), findsNothing, reason: '확인 전에는 실행기가 실행하지 않는다');
    await tester.tap(inCard('fresh', find.text('명령 확인')));
    await tester.pumpAndSettle();
    expect(opened.route, '/dashboard');
    expect(opened.arguments, 'fresh');
  });

  testWidgets('명령 미확인과 진짜 설정 오류가 함께 있으면 설정 오류가 먼저다', (tester) async {
    final both = Project(
      id: 'both',
      name: 'both',
      folderPath: '/projects/both',
      registeredAt: DateTime(2026, 11, 1),
      configIssues: const [ConfigIssue.unconfirmedCommands, ConfigIssue(path: 'services[0].port', message: '포트는 숫자여야 해요.')],
    );
    await open(tester, projects: FakeProjectRepository(projects: [both]));
    expect(inCard('both', find.text('설정 오류')), findsOneWidget);
    expect(inCard('both', find.text('설정 파일에 고칠 곳이 1개 있어요. [열기]를 눌러 설정 탭에서 확인해 주세요.')), findsOneWidget);
  });

  testWidgets('카드가 좁아도 프로젝트 이름이 보인다(핀·묶음 버튼이 있어도)', (tester) async {
    await open(tester, layout: HomeLayoutStore.memory(), width: 1100);
    for (final id in ['my-team-project', 'shop-clone', 'weather-bot']) {
      final name = find.descendant(of: find.byKey(ValueKey('catalog-card-$id')), matching: find.text(id));
      expect(name, findsOneWidget);
      expect(tester.getSize(name).width, greaterThan(40), reason: '$id 이름이 잘려 사라지면 안 된다');
    }
  });

  // 앱 창 최소 크기(960, 테두리를 빼면 944). 운동장이 펼쳐져 있으면 목록 칸이 너무 좁다.
  testWidgets('창이 좁으면 운동장이 접히고 화면이 넘치지 않는다', (tester) async {
    await open(tester, width: 944);
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('운동장 보기'), findsOneWidget);
  });

  for (final w in [960.0, 1100.0, 1280.0, 1920.0]) {
    testWidgets('폭 ${w.toInt()}에서 홈이 넘치지 않는다(격자·목록) (#226)', (tester) async {
      await open(tester, width: w);
      expect(tester.takeException(), isNull, reason: '격자');
      await tester.tap(find.byTooltip('목록으로 보기'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '목록');
    });
  }

  testWidgets('창 최소 폭(944)에서도 정렬이 필터 칩과 같은 줄에 있다 (#226)', (tester) async {
    await open(tester, width: 944);
    expect(tester.takeException(), isNull);
    final chip = tester.getCenter(find.text('오래됨').first);
    final sort = tester.getCenter(find.byKey(const Key('catalog-sort')));
    expect((sort.dy - chip.dy).abs(), lessThan(10), reason: '정렬이 칩 아래 줄로 내려갔다');
  });

  testWidgets('기본 창(1280)에서는 운동장이 펼쳐져 있다', (tester) async {
    await open(tester, width: 1280);
    expect(find.byTooltip('운동장 숨기기'), findsOneWidget);
  });

  testWidgets('운동장 캐릭터를 누르면 그 프로젝트 화면이 열린다', (tester) async {
    final runs = FakeRunInfoSource.samples(clock: () => now);
    final opened = await open(tester, runs: runs);
    final target = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('field-open-')).first;
    final id = (tester.widget(target).key! as ValueKey<String>).value.substring('field-open-'.length);
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(opened.route, '/dashboard');
    expect(opened.arguments, id);
  });

  group('#99 묶음·고정(FR-14)', () {
    testWidgets('AT-35: 핀으로 고정하고 회사 묶음으로 옮기면 고정과 회사에 보이고, popoling.yaml 은 그대로', (tester) async {
      final layout = HomeLayoutStore.memory();
      final repo = _SaveCountingRepository();
      await open(tester, layout: layout, projects: repo);
      expect(find.text('고정'), findsNothing); // 고정한 게 없으면 고정 섹션은 숨긴다
      expect(find.text('묶음 없음'), findsOneWidget, reason: '묶음을 정하지 않은 프로젝트도 섹션으로 나눠 보인다');

      await tester.tap(inCard('shop-clone', find.byTooltip('고정하기')));
      await tester.pumpAndSettle();
      expect(find.text('고정'), findsOneWidget);
      expect(shownCards(tester).first, 'shop-clone');
      expect(inCard('shop-clone', find.byTooltip('고정 풀기')), findsOneWidget);
      expect(tester.getSize(find.byKey(const ValueKey('catalog-card-shop-clone'))).width,
          tester.getSize(find.byKey(const ValueKey('catalog-card-popoling'))).width, reason: '혼자인 고정 카드도 다른 카드와 폭이 같다');

      await tester.ensureVisible(inCard('weather-bot', find.byTooltip('묶음 정하기')));
      await tester.pumpAndSettle();
      await tester.tap(inCard('weather-bot', find.byTooltip('묶음 정하기')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('회사').last);
      await tester.pumpAndSettle();
      expect(find.text('회사'), findsOneWidget);
      expect(find.text('묶음 없음'), findsOneWidget);
      expect((await layout.load())['weather-bot']!.group, HomeGroup.company);
      expect(repo.saves, 0, reason: '묶음·고정은 앱 데이터에만 저장하고 팀과 나누는 popoling.yaml 은 건드리지 않는다');
    });

    testWidgets('저장해 둔 정리로 처음부터 나눠 보인다', (tester) async {
      final layout = HomeLayoutStore.memory();
      await layout.setGroup('popoling', HomeGroup.personal);
      await open(tester, layout: layout);
      expect(find.text('개인'), findsOneWidget);
    });
  });

  testWidgets('AT-36: Ctrl K 는 검색 칸으로 간다', (tester) async {
    await open(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    final field = tester.widget<EditableText>(find.descendant(of: find.byKey(const Key('catalog-search')), matching: find.byType(EditableText)));
    expect(field.focusNode.hasFocus, isTrue);
  });

  testWidgets('Cmd R·Ctrl R·F5 는 터미널에서 켠 항목을 다시 찾게 한다(새로고침)', (tester) async {
    final runner = _CountingCheck(FakeProjectRepository.withSamples());
    await open(tester, runner: runner);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pump();
    expect(runner.checks, 3);
  });

  group('#44 실행 점검(FR-17)', () {
    testWidgets('오래된 카드에는 [실행 점검], 누르면 환경 점검 → 전체 실행 → 헬스체크', (tester) async {
      final repo = FakeProjectRepository.withSamples();
      final qa = FakeQaRunner(repo, clock: () => now);
      await open(tester, projects: repo, env: FakeEnvChecker(installed: {'node': '22.3.0'}), qa: qa);
      expect(inCard('shop-clone', find.text('실행 점검')), findsOneWidget);
      await tester.tap(inCard('shop-clone', find.text('실행 점검')));
      await tester.pumpAndSettle();
      expect(find.text('shop-clone: 지금도 실행돼요. 헬스체크(샘플) 1개 통과.'), findsOneWidget); // 진짜 QaRunner 가 아직 없다
      expect((await qa.history('shop-clone')).single.trigger, QaTrigger.staleCheck);
    });

    testWidgets('환경 점검에서 문제가 나오면 실행하지 않고 카드에 알린다', (tester) async {
      final repo = FakeProjectRepository.withSamples();
      final runner = FakeOrchestrator(repo);
      await open(tester, projects: repo, runner: runner, env: FakeEnvChecker(), qa: FakeQaRunner(repo, clock: () => now));
      await tester.tap(inCard('shop-clone', find.text('실행 점검')));
      await tester.pumpAndSettle();
      expect(inCard('shop-clone', find.text('환경 점검에서 막혀 실행하지 않았어요: node 설치 안 됨')), findsOneWidget);
      expect(runner.stateOf(const ItemRef(projectId: 'shop-clone', serviceId: 'web')), isNot(ItemState.running));
    });

    testWidgets('점검 기능이 없으면 [전체 실행] 그대로', (tester) async {
      await open(tester);
      expect(inCard('shop-clone', find.text('실행 점검')), findsNothing);
      expect(inCard('shop-clone', find.text('전체 실행')), findsOneWidget);
    });
  });

  testWidgets('#99: 창이 좁아도(860) 필터 칩이 한 줄에 여러 개 들어간다', (tester) async {
    await open(tester, width: 860);
    expect(tester.takeException(), isNull);
    final all = tester.getTopLeft(find.widgetWithText(ChoiceChip, '전체'));
    final running = tester.getTopLeft(find.widgetWithText(ChoiceChip, '실행 중'));
    expect(running.dy, all.dy);
    expect(find.byKey(const Key('catalog-sort')), findsOneWidget);
  });

  testWidgets('AT-13: 카드 5개에 설명·스택·마지막 실행일이 보인다', (tester) async {
    await open(tester);
    expect(find.text('내 프로젝트  5'), findsOneWidget);
    expect(shownCards(tester), hasLength(5));
    expect(inCard('my-team-project', find.text('동아리 행사 예약 웹서비스 (2025 캡스톤)')), findsOneWidget);
    expect(inCard('my-team-project', find.widgetWithText(Tag, 'Spring Boot')), findsOneWidget);
    expect(inCard('my-team-project', find.text('실행 중 3/3')), findsOneWidget);
    expect(inCard('my-team-project', find.text('마지막 실행 오늘 14:00 · 성공')), findsOneWidget);
    expect(inCard('popoling', find.text('마지막 실행 어제 · 성공')), findsOneWidget);
    expect(inCard('weather-bot', find.text('마지막 실행 2026-03-12 · 실패')), findsOneWidget);
    expect(inCard('weather-bot', find.text('오래됨 · 8개월')), findsOneWidget);
    expect(inCard('algo-study', find.text('실행 방법 없음')), findsOneWidget);
  });

  testWidgets('기술 스택 칩은 없고, 기술 이름은 검색으로 찾는다', (tester) async {
    await open(tester);
    expect(find.widgetWithText(ChoiceChip, 'React'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, 'Python'), findsNothing);
    await tester.enterText(find.byKey(const Key('catalog-search')), 'React');
    await tester.pumpAndSettle();
    expect(shownCards(tester), ['my-team-project']);
  });

  testWidgets('AT-13: 오래 방치된 순 정렬', (tester) async {
    await open(tester);
    expect(shownCards(tester), ['my-team-project', 'popoling', 'weather-bot', 'shop-clone', 'algo-study']);
    await tester.tap(find.byKey(const Key('catalog-sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('오래 방치된 순').last);
    await tester.pumpAndSettle();
    expect(shownCards(tester), ['shop-clone', 'weather-bot', 'popoling', 'my-team-project', 'algo-study']);
  });

  testWidgets('검색 결과가 없으면 안내 문구', (tester) async {
    await open(tester);
    await tester.enterText(find.byKey(const Key('catalog-search')), '없는이름');
    await tester.pumpAndSettle();
    expect(shownCards(tester), isEmpty);
    expect(find.text('조건에 맞는 프로젝트가 없어요. 검색어나 필터를 바꿔 보세요.'), findsOneWidget);
  });

  testWidgets('[오래됨]·[실행 중]을 눌렀는데 하나도 없으면 이유를 마스코트와 함께 알린다 (#226)', (tester) async {
    await open(tester, runs: FakeRunInfoSource());
    await tester.tap(find.text('오래됨').first);
    await tester.pumpAndSettle();
    expect(find.text('90일 넘게 실행하지 않은 프로젝트가 없어요'), findsOneWidget);
    expect(find.byType(Mascot), findsOneWidget);
    expect(find.text('조건에 맞는 프로젝트가 없어요. 검색어나 필터를 바꿔 보세요.'), findsNothing);

    await tester.tap(find.text('실행 중').first);
    await tester.pumpAndSettle();
    expect(find.text('지금 실행 중인 프로젝트가 없어요'), findsOneWidget);
    expect(find.byType(Mascot), findsOneWidget);
  });

  testWidgets('"내 프로젝트" 제목 아래에 오래됨 설명 문구가 없다 (#226)', (tester) async {
    await open(tester);
    expect(find.textContaining('90일 넘게 실행하지 않은 프로젝트는'), findsNothing);
  });

  testWidgets('등록한 프로젝트가 없으면 추가 안내', (tester) async {
    final opened = await open(tester, projects: FakeProjectRepository(), runs: FakeRunInfoSource());
    expect(find.text('첫 프로젝트를 등록해 주세요'), findsOneWidget);
    expect(find.text('명령은 처음 실행할 때 목록을 보여 주고 확인받은 뒤에만 실행해요.'), findsOneWidget);
    expect(find.text('조건에 맞는 프로젝트가 없어요. 검색어나 필터를 바꿔 보세요.'), findsNothing);
    await tester.tap(find.text('프로젝트 폴더 고르기'));
    await tester.pumpAndSettle();
    expect(opened.route, '/add-project');
  });

  testWidgets('설정을 못 읽은 프로젝트도 카드가 나온다', (tester) async {
    final broken = Project(
      id: 'broken',
      name: 'broken',
      folderPath: '/projects/broken',
      registeredAt: DateTime(2026, 11, 1),
      configIssues: const [ConfigIssue(path: 'services', message: '목록으로 적어 주세요.')],
    );
    final opened = await open(tester, projects: FakeProjectRepository(projects: [broken]), runs: FakeRunInfoSource());
    expect(inCard('broken', find.text('설명이 아직 없어요. README에서 가져오거나 직접 적어 주세요.')), findsOneWidget);
    expect(inCard('broken', find.text('설정 오류')), findsOneWidget); // 실행 방법이 없는 게 아니라 설정 파일에 고칠 곳이 있다
    expect(inCard('broken', find.text('전체 실행')), findsNothing);
    await tester.tap(inCard('broken', find.text('열기')));
    await tester.pumpAndSettle();
    expect(opened.route, '/dashboard');
    expect(opened.arguments, 'broken');
  });

  testWidgets('failed card shows 원인 보기', (tester) async {
    final opened = await open(tester);
    expect(inCard('weather-bot', find.text('전체 실행')), findsNothing);
    await tester.tap(inCard('weather-bot', find.text('원인 보기')));
    await tester.pumpAndSettle();
    expect(opened.route, '/dashboard');
    expect(opened.arguments, 'weather-bot');
  });

  testWidgets('filter running', (tester) async {
    await open(tester);
    await tapChip(tester, '실행 중');
    expect(shownCards(tester), ['my-team-project']);
  });

  testWidgets('search by stack', (tester) async {
    await open(tester);
    expect(find.widgetWithText(TextField, '이름·설명·기술로 찾기'), findsNothing, reason: '검색칸에 안내 글을 두지 않는다');
    await tester.enterText(find.byKey(const Key('catalog-search')), 'Python');
    await tester.pumpAndSettle();
    expect(shownCards(tester), ['algo-study']);
  });

  testWidgets('long name', (tester) async {
    final long = Project(id: 'long', name: '2025-2학기-캡스톤-동아리-행사-예약-웹서비스-최종-진짜최종' * 3, folderPath: '/projects/long', registeredAt: DateTime(2026, 11, 1));
    await open(tester, projects: FakeProjectRepository(projects: [long]), runs: FakeRunInfoSource());
    expect(tester.takeException(), isNull);
  });

  testWidgets('[열기]는 프로젝트 ID 를 넘겨 대시보드로', (tester) async {
    final opened = await open(tester);
    await tester.tap(inCard('popoling', find.text('열기')));
    await tester.pumpAndSettle();
    expect(opened.route, '/dashboard');
    expect(opened.arguments, 'popoling');
  });

  testWidgets('카드의 빈 곳을 눌러도 [열기]처럼 대시보드로', (tester) async {
    final opened = await open(tester);
    await tester.tap(find.byKey(const ValueKey('catalog-card-popoling')));
    await tester.pumpAndSettle();
    expect(opened.route, '/dashboard');
    expect(opened.arguments, 'popoling');
  });

  testWidgets('실행 정보가 바뀌면 카드가 바로 바뀐다', (tester) async {
    final runs = FakeRunInfoSource.samples(clock: () => now);
    await open(tester, runs: runs);
    expect(inCard('popoling', find.text('중지')), findsOneWidget);
    runs.update({'popoling': RunInfo(lastRunAt: now, lastSucceeded: true, running: 1)});
    await tester.pumpAndSettle();
    expect(inCard('popoling', find.text('실행 중 1/1')), findsOneWidget);
  });

  group('카드의 [전체 실행]·[전체 종료]', () {
    late FakeProjectRepository repo;
    late FakeOrchestrator runner;

    setUp(() {
      repo = FakeProjectRepository.withSamples();
      runner = FakeOrchestrator(repo);
    });

    /// 카드 상태도 같은 Orchestrator 에서 읽게 연다.
    Future<Opened> openLive(WidgetTester tester, {Orchestrator? using}) =>
        open(tester, projects: repo, runs: OrchestratorRunInfoSource(using ?? runner, repo), runner: using ?? runner);

    Future<void> tapInCard(WidgetTester tester, String id, String label) async {
      await tester.tap(inCard(id, find.text(label)));
      await tester.pumpAndSettle();
    }

    testWidgets('[전체 실행]을 누르면 실행하고 카드가 실행 중으로 바뀐다', (tester) async {
      await openLive(tester);
      await tapInCard(tester, 'popoling', '전체 실행');
      expect(inCard('popoling', find.text('실행 중 · 1/1')), findsOneWidget);
      expect(inCard('popoling', find.text('전체 종료')), findsOneWidget);
      expect(find.text('popoling: 모두 실행됐어요.'), findsOneWidget);
    });

    testWidgets('[전체 종료]를 누르면 멈추고 다시 [전체 실행]이 나온다', (tester) async {
      await runner.runAll('popoling');
      await openLive(tester);
      await tapInCard(tester, 'popoling', '전체 종료');
      expect(inCard('popoling', find.text('중지')), findsOneWidget);
      expect(inCard('popoling', find.text('전체 실행')), findsOneWidget);
      expect(find.text('popoling: 모두 멈췄어요.'), findsOneWidget);
    });

    testWidgets('실패하면 카드에 한 줄 요약', (tester) async {
      runner.failing.add(const ItemRef(projectId: 'my-team-project', serviceId: 'api'));
      final opened = await openLive(tester);
      await tapInCard(tester, 'my-team-project', '전체 실행');
      expect(inCard('my-team-project', find.text('시작하지 못한 항목: api · 건너뜀: web')), findsOneWidget);
      expect(inCard('my-team-project', find.text('일부 실패 · 2/4')), findsOneWidget);
      expect(find.textContaining('모두 실행됐어요'), findsNothing);
      await tapInCard(tester, 'my-team-project', '열기');
      expect(opened.route, '/dashboard');
      expect(opened.arguments, 'my-team-project');
    });

    testWidgets('실행하는 동안에는 [전체 실행] 대신 [전체 종료]가 보인다', (tester) async {
      final slow = _SlowOrchestrator(repo);
      await openLive(tester, using: slow);
      await tester.tap(inCard('popoling', find.text('전체 실행')));
      await tester.pump();
      expect(inCard('popoling', find.text('전체 실행')), findsNothing, reason: '두 번 시작하지 않는다');
      expect(inCard('popoling', find.widgetWithText(Btn, '전체 종료')), findsOneWidget);
      expect(inCard('popoling', find.text('시작 취소')), findsNothing);
      slow.gate.complete();
      await tester.pumpAndSettle();
      expect(inCard('popoling', find.text('실행 중 · 1/1')), findsOneWidget);
    });

    testWidgets('켜는 중 [전체 종료]를 누르면 실행기에 종료를 알리고 문제로 남기지 않는다', (tester) async {
      final slow = _SlowOrchestrator(repo);
      await openLive(tester, using: slow);
      await tester.tap(inCard('popoling', find.text('전체 실행')));
      await tester.pump();
      await tester.tap(inCard('popoling', find.text('전체 종료')));
      await tester.pump();
      expect(slow.stopped, ['popoling']);
      slow.gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('popoling: 시작을 취소했어요.'), findsOneWidget);
    });

    testWidgets('실행 요청이 예외로 끝나도 카드에 알린다', (tester) async {
      await openLive(tester, using: _ThrowingOrchestrator(repo));
      await tapInCard(tester, 'popoling', '전체 실행');
      expect(inCard('popoling', find.text('실행하지 못했어요.')), findsOneWidget);
      expect(inCard('popoling', find.text('전체 실행')), findsOneWidget, reason: '다시 시도할 수 있다');
    });
  });

  testWidgets('실행 항목이 없고 setup 자리가 있으면 그 위젯을 보이고 "실행 방법 없음" 칩은 없다', (tester) async {
    await open(tester, setup: ProjectSetupPanels(setup: (_, p) => Text('분석 위젯 ${p.id}')));
    expect(inCard('algo-study', find.text('분석 위젯 algo-study')), findsOneWidget);
    expect(inCard('algo-study', find.text('실행 방법 없음')), findsNothing);
    expect(inCard('algo-study', find.text('실행 항목이 아직 없어요')), findsNothing);
    expect(inCard('my-team-project', find.textContaining('분석 위젯')), findsNothing);
  });

  testWidgets('카드 자리에는 cardSetup(버튼 없는 위젯)이 있으면 그것을 쓴다', (tester) async {
    await open(tester, setup: ProjectSetupPanels(setup: (_, p) => Text('프로젝트 화면 위젯 ${p.id}'), cardSetup: (_, p) => Text('카드 위젯 ${p.id}')));
    expect(inCard('algo-study', find.text('카드 위젯 algo-study')), findsOneWidget);
    expect(inCard('algo-study', find.text('프로젝트 화면 위젯 algo-study')), findsNothing);
  });

  testWidgets('카드 설명은 30자를 넘기지 않고 끝을 ... 으로 생략한다', (tester) async {
    final long = Project(
      id: 'long',
      name: 'long',
      folderPath: '/projects/long',
      registeredAt: DateTime(2026, 11, 1),
      config: ProjectConfig(about: About(summary: '가' * 40, stack: const ['React'])),
    );
    await open(tester, projects: FakeProjectRepository(projects: [long]));
    expect(inCard('long', find.text('${'가' * 27}...')), findsOneWidget);
    expect(inCard('long', find.textContaining('가' * 28)), findsNothing);
    expect(inCard('long', find.widgetWithText(Tag, 'React')), findsOneWidget, reason: '기술 스택은 그대로 둔다');
  });

  testWidgets('[목록으로 보기]를 누륵면 카드가 한 줄에 하나씩 쌓이고, [카드로 보기]로 되돌아온다', (tester) async {
    await open(tester);
    expect(shownCards(tester), hasLength(5));
    final before = tester.getTopLeft(inCard('popoling', find.text('popoling')).first);

    await tester.tap(find.byKey(const Key('catalog-view-list')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '목록 보기에서 넘침 오류가 없어야 한다');
    expect(shownCards(tester), hasLength(5), reason: '보기만 바뀌고 같은 프로젝트를 보인다');
    final after = tester.getTopLeft(inCard('popoling', find.text('popoling')).first);
    expect(after.dx, lessThan(before.dx), reason: '목록에서는 카드가 창 왼쪽부터 한 줄씩 놓인다');
    expect(after.dy, greaterThan(before.dy), reason: '앞 카드가 한 줄을 다 쓰므로 다음 카드는 더 아래에 놓인다');

    await tester.tap(find.byKey(const Key('catalog-view-grid')));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(inCard('popoling', find.text('popoling')).first), before);
  });

  testWidgets('목록 보기에서도 검색·필터가 그대로 동작한다', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('catalog-view-list')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('catalog-search')), 'React');
    await tester.pumpAndSettle();
    expect(shownCards(tester), ['my-team-project']);
    await tapChip(tester, '전체');
    await tester.enterText(find.byKey(const Key('catalog-search')), '');
    await tester.pumpAndSettle();
    expect(shownCards(tester), hasLength(5));
  });

  testWidgets('목록 보기도 좁은 창(944)에서 넘치지 않는다', (tester) async {
    await open(tester, width: 944);
    await tester.tap(find.byKey(const Key('catalog-view-list')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(shownCards(tester), hasLength(5));
  });

  testWidgets('목록 보기에서는 핀·묶음·빼기가 카드 오른쪽 맨 위, 동작은 그 아래에 놓인다', (tester) async {
    await open(tester, layout: HomeLayoutStore.memory());
    await tester.tap(find.byKey(const Key('catalog-view-list')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final card = tester.getRect(find.byKey(const ValueKey('catalog-card-popoling')));
    final pin = tester.getRect(inCard('popoling', find.byTooltip('고정하기')));
    final group = tester.getRect(inCard('popoling', find.byTooltip('묶음 정하기')));
    final remove = tester.getRect(inCard('popoling', find.byTooltip('목록에서 빼기')));
    final openBtn = tester.getRect(inCard('popoling', find.widgetWithText(Btn, '열기')));
    final runBtn = tester.getRect(inCard('popoling', find.widgetWithText(Btn, '전체 실행')));

    expect(remove.right, closeTo(card.right - 16, 1), reason: '카드 오른쪽 끝(패딩 16)에 붙는다');
    expect(pin.top, remove.top);
    expect(group.top, remove.top);
    expect(pin.left, lessThan(group.left));
    expect(group.left, lessThan(remove.left));
    expect(pin.top, lessThan(card.top + 32), reason: '카드 맨 위에 놓인다');
    expect(openBtn.top, greaterThanOrEqualTo(remove.bottom), reason: '동작은 아이콘 줄 바로 아래에 놓인다');
    expect(runBtn.right, closeTo(remove.right, 1), reason: '동작 줄도 같은 오른쪽 끝에 맞춘다');
  });

  testWidgets('격자 보기에서는 핀·빼기가 여전히 이름 옆에 놓인다', (tester) async {
    await open(tester, layout: HomeLayoutStore.memory());
    final name = tester.getRect(inCard('popoling', find.text('popoling')));
    final remove = tester.getRect(inCard('popoling', find.byTooltip('목록에서 빼기')));
    expect(remove.top, lessThanOrEqualTo(name.bottom), reason: '격자 보기 배치는 바꾸지 않는다');
  });

  testWidgets('#56 프로젝트 목록을 읽지 못하면 [다시 불러오기]로 다시 읽는다', (tester) async {
    final repo = _FailOnceRepository();
    await open(tester, projects: repo);
    expect(find.textContaining('프로젝트 목록을 읽지 못했어요.'), findsOneWidget);
    await tester.tap(find.widgetWithText(Btn, '다시 불러오기'));
    await tester.pumpAndSettle();
    expect(repo.watches, 2);
    expect(find.textContaining('프로젝트 목록을 읽지 못했어요.'), findsNothing);
    expect(shownCards(tester), isNotEmpty);
  });
}

/// [gate] 를 열 때까지 전체 실행이 끝나지 않는다.
class _SlowOrchestrator extends FakeOrchestrator {
  _SlowOrchestrator(super.projects);

  final gate = Completer<void>();
  final stopped = <String>[];

  @override
  Future<RunSummary> runAll(String projectId) async {
    await gate.future;
    return super.runAll(projectId);
  }

  @override
  Future<RunSummary> stopAll(String projectId) async {
    stopped.add(projectId);
    return super.stopAll(projectId);
  }
}

/// 약속에 없는 오류로 전체 실행이 끝난다.
class _ThrowingOrchestrator extends FakeOrchestrator {
  _ThrowingOrchestrator(super.projects);

  @override
  Future<RunSummary> runAll(String projectId) async => throw StateError('실행기가 멈췄습니다');
}

/// 설정(popoling.yaml)을 몇 번 저장했는지 센다.
class _SaveCountingRepository extends FakeProjectRepository {
  _SaveCountingRepository() : super(projects: SampleProjects.all);

  var saves = 0;

  @override
  Future<Project> updateProject(Project project) {
    saves++;
    return super.updateProject(project);
  }
}

class _CountingCheck extends FakeOrchestrator implements OutsideRunCheck {
  _CountingCheck(super.projects);

  var checks = 0;

  @override
  Future<void> recheckOutside() async => checks++;

}
