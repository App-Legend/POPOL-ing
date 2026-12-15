import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_runner/src/git/git_adapter.dart';
import 'package:popoling_runner/src/log/log_store.dart';
import 'package:popoling_runner/src/orchestrator/compose_rebuild.dart';
import 'package:popoling_runner/src/orchestrator/runner_orchestrator.dart' show OutsideEnd;
import 'package:popoling_runner/src/screens/dashboard_screen.dart';
import 'package:popoling_runner/src/screens/usage_button.dart';
import 'package:popoling_runner/src/screens/item_log_view.dart';
import 'package:popoling_runner/src/usage/usage_tracker.dart';
import 'package:popoling_core/ui.dart';

const _web = ItemRef(projectId: 'my-team-project', serviceId: 'web');
const _shopWeb = ItemRef(projectId: 'shop-clone', serviceId: 'web');

/// web 을 시작하면 포트 사용 중이 된다. 멈춘 항목을 적어 둔다.
class _PortBusyOrchestrator extends FakeOrchestrator {
  _PortBusyOrchestrator(super.projects);

  final stopped = <ItemRef>[];
  var _busy = false;

  /// false 면 다음 web 시작은 포트가 비어 성공한다.
  var busyAfterEnd = true;
  var starts = 0;

  @override
  ItemState stateOf(ItemRef item) => item == _web && _busy ? ItemState.portBusy : super.stateOf(item);

  @override
  Future<ItemResult> start(ItemRef item) async {
    if (item != _web) return super.start(item);
    starts++;
    if (!busyAfterEnd) {
      _busy = false;
      return super.start(item);
    }
    _busy = true;
    return const ItemResult(item: _web, outcome: ItemOutcome.failed, reason: '포트 5173 를 shop-clone / web 항목이 쓰고 있어요.');
  }

  @override
  Future<ItemResult> stop(ItemRef item) async {
    stopped.add(item);
    return super.stop(item);
  }
}

/// 다시 검사한 횟수를 센다.
/// [다시 빌드하고 시작]을 부른 항목을 적어 둔다.
class _RebuildOrchestrator extends FakeOrchestrator implements ComposeRebuild {
  _RebuildOrchestrator(super.projects);

  final rebuilt = <ItemRef>[];

  @override
  Future<ItemResult> rebuildAndStart(ItemRef item) async {
    rebuilt.add(item);
    return start(item);
  }
}

class _CountingQa extends FakeQaRunner {
  _CountingQa(super.projects);

  var checks = 0;

  @override
  Future<QaRun> runChecks(String projectId, {QaTrigger trigger = QaTrigger.manual}) {
    checks++;
    return super.runChecks(projectId, trigger: trigger);
  }
}

/// [gate] 를 열 때까지 전체 실행이 기다린다.
/// 전체 실행에서 db 는 직접 멈췄고 나머지는 성공. 진짜 실행기처럼 `RunSucceeded` 는 보내지 않는다.
class _StoppedRunAll extends FakeOrchestrator {
  _StoppedRunAll(super.projects);

  @override
  Future<RunSummary> runAll(String projectId) async => RunSummary(projectId: projectId, startedAt: DateTime(2026), finishedAt: DateTime(2026), items: [
        for (final id in const ['db', 'api', 'web', 'ai'])
          ItemResult(
              item: ItemRef(projectId: projectId, serviceId: id),
              outcome: id == 'db' ? ItemOutcome.skipped : ItemOutcome.ok,
              stoppedByUser: id == 'db'),
      ]);
}

class _SlowRunAll extends FakeOrchestrator {
  _SlowRunAll(super.projects);

  final gate = Completer<void>();
  var stopAlls = 0;

  @override
  Future<RunSummary> runAll(String projectId) async {
    await gate.future;
    return super.runAll(projectId);
  }

  @override
  Future<RunSummary> stopAll(String projectId) {
    stopAlls++;
    return super.stopAll(projectId);
  }
}

/// [더 기다리기]로 기다린 항목을 적어 둔다.
class _WaitLongerOrchestrator extends FakeOrchestrator {
  _WaitLongerOrchestrator(super.projects, {super.failing, super.causes});

  final waited = <ItemRef>[];

  @override
  Future<ItemResult> waitLonger(ItemRef item) {
    waited.add(item);
    return super.waitLonger(item);
  }
}

/// [crash] 로 준비 완료였던 항목을 실행 중에 멈추게 한다(AT-25). 멈춘 항목을 다시 켜면 지운다.
class _CrashOrchestrator extends FakeOrchestrator {
  _CrashOrchestrator(super.projects);

  final _extra = StreamController<RunEvent>.broadcast();
  final _crashed = <ItemRef, Crashed>{};
  final stopped = <ItemRef>[];

  void crash(ItemRef item, Crashed cause) {
    _crashed[item] = cause;
    _extra.add(ItemStateChanged(item, ItemState.crashed, reason: '실행 중에 종료됐어요 (종료 코드 ${cause.exitCode}).', exitCode: cause.exitCode, cause: cause));
  }

  @override
  Stream<RunEvent> get events {
    final out = StreamController<RunEvent>();
    final subs = [super.events.listen(out.add), _extra.stream.listen(out.add)];
    out.onCancel = () => Future.wait([for (final s in subs) s.cancel()]);
    return out.stream;
  }

  @override
  ItemState stateOf(ItemRef item) => _crashed.containsKey(item) ? ItemState.crashed : super.stateOf(item);

  @override
  FailureCause? causeOf(ItemRef item) => _crashed[item] ?? super.causeOf(item);

  @override
  Future<ItemResult> start(ItemRef item) {
    _crashed.remove(item);
    return super.start(item);
  }

  @override
  Future<ItemResult> stop(ItemRef item) {
    stopped.add(item);
    return super.stop(item);
  }
}

/// [unknown] 에 든 항목은 `확인 불가`. 멈추면 실패한다(남의 프로세스일 수 있다).
/// 모든 항목이 준비 완료로 보이는 실행기(터미널에서 켠 항목은 준비 완료로 알린다).
class _AllReady extends FakeOrchestrator {
  _AllReady(super.projects);

  @override
  ItemState stateOf(ItemRef item) => ItemState.ready;

  var stopAlls = 0;

  @override
  Future<RunSummary> stopAll(String projectId) {
    stopAlls++;
    return super.stopAll(projectId);
  }
}

class _UnknownOrchestrator extends FakeOrchestrator {
  _UnknownOrchestrator(super.projects, this.unknown);

  final Set<ItemRef> unknown;
  final stops = <ItemRef>[];

  @override
  ItemState stateOf(ItemRef item) => unknown.contains(item) ? ItemState.unknown : super.stateOf(item);

  @override
  Future<ItemResult> stop(ItemRef item) async {
    stops.add(item);
    return super.stop(item);
  }
}

/// 지난 실행에서 web 을 건너뛰었고, 지금은 다시 실행해 web 이 차례를 기다린다.
class _WaitingAfterSkip extends FakeOrchestrator {
  _WaitingAfterSkip(super.projects);

  @override
  ItemState stateOf(ItemRef item) => item == _web ? ItemState.waiting : super.stateOf(item);

  @override
  Future<RunSummary?> lastRun(String projectId) async => RunSummary(
      projectId: projectId,
      startedAt: DateTime(2026),
      finishedAt: DateTime(2026),
      items: const [ItemResult(item: _web, outcome: ItemOutcome.skipped)]);
}

/// 설정 다시 읽기·명령 확인을 흉내 내는 저장소. [changed] 가 있으면 그 프로젝트(명령 확인 필요)를 돌려준다.
class _SyncProjects extends FakeProjectRepository implements ConfigFileSync {
  _SyncProjects() : super(projects: SampleProjects.all);

  Project? changed;
  final confirmed = <Project>[];

  @override
  Future<Project> getProject(String id) async => changed?.id == id ? changed! : super.getProject(id);

  @override
  Future<Project> reloadConfig(String id) => getProject(id);

  @override
  Future<Project> confirmCommands(Project seen) async {
    confirmed.add(seen);
    changed = null;
    return seen.copyWith(configIssues: const []);
  }

  @override
  Stream<Project> watchOutsideChanges(String id) => const Stream.empty();

  /// web 명령이 바뀌어 확인이 필요해진 my-team-project.
  Future<Project> webChanged() async {
    final p = await super.getProject('my-team-project');
    return p.copyWith(
      config: p.config!.copyWith(services: [
        for (final s in p.config!.services)
          if (s case ProcessService(id: 'web')) ProcessService(id: 'web', command: const ['npm', 'run', 'evil'], cwd: s.cwd, ports: s.ports) else s,
      ]),
      configIssues: const [ConfigIssue.unconfirmedCommands],
    );
  }
}

/// 첫 전체 실행은 실행 전에 받은 코드에서 명령이 바뀐 것처럼 아무것도 띄우지 않는다(#103).
class _PullChangesCommands extends FakeOrchestrator {
  _PullChangesCommands(this.repo) : super(repo);

  final _SyncProjects repo;
  var runs = 0;

  @override
  Future<RunSummary> runAll(String projectId) async {
    if (++runs > 1) return super.runAll(projectId);
    repo.changed = await repo.webChanged();
    final now = DateTime.now();
    return RunSummary(projectId: projectId, startedAt: now, finishedAt: now, items: [
      ItemResult(item: ItemRef(projectId: projectId, serviceId: 'web'), outcome: ItemOutcome.skipped, reason: '최신 코드에서 실행 명령이 바뀌어 확인이 필요해요.'),
    ]);
  }
}

/// fetch 하면 [remote] 로 바뀌는 Git 상태.
class _FakeGit extends GitAdapter {
  _FakeGit(this.current, {this.remote});

  GitStatus? current;
  final GitStatus? remote;

  void Function()? onStatus;

  @override
  Future<GitStatus?> status(String folder) async {
    onStatus?.call();
    return current;
  }

  @override
  Future<bool> fetch(String folder) async {
    if (remote == null) return false;
    current = remote;
    return true;
  }
}

/// 항목마다 정해 둔 줄을 돌려주는 로그.
class _FakeLogs extends LogStore {
  _FakeLogs(this.byService) : super(() async => Directory.systemTemp);

  final Map<String, List<String>> byService;

  @override
  Future<List<String>> tail(ItemRef item, {int lines = 5000, int maxRead = 1024 * 1024}) async =>
      byService[item.serviceId] ?? const [];
}

Future<void> pumpScreen(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(1280, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: screen));
  await tester.pumpAndSettle();
}

/// 머리의 실행·정지·취소는 아이콘 버튼이라 툴팁 이름으로 찾는다.
Finder tip(String label) => find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '').startsWith(label));

void main() {
  group('프로젝트 화면', () {
    late FakeProjectRepository projects;
    setUp(() => projects = FakeProjectRepository.withSamples());

    DashboardScreen dashboard(Orchestrator runner,
            {Future<void> Function(ItemRef)? forget, int? Function(ItemRef)? unknownPid, int? Function(ItemRef)? externalPid, bool Function(ItemRef)? outsideCompose, Future<void> Function(String)? checkExternal, Future<OutsideEnd> Function(ItemRef, {bool force})? endOutside, Future<bool> Function(ItemRef)? containsSelf, bool Function(String)? dockerDown, PortProbe? ports, RuntimeQuery? runtime, GitAdapter? git, LogStore? logs, List<ProjectTab> tabs = const [], ProjectPanels panels = const ProjectPanels(), ProjectSetupPanels setupPanels = const ProjectSetupPanels(), String id = 'my-team-project', QaRunner? qa, ProjectRail? rail}) =>
        DashboardScreen(
          projectId: id,
          projects: projects,
          runner: runner,
          ports: ports ?? FakePortProbe(),
          runtime: runtime ?? FakeRuntimeQuery(),
          git: git,
          logs: logs ?? _FakeLogs({}),
          launcher: FakeItemLauncher(projects),
          tabs: tabs,
          panels: panels,
          setupPanels: setupPanels,
          qa: qa,
          forget: forget,
          unknownPid: unknownPid,
          externalPid: externalPid,
          outsideCompose: outsideCompose,
          checkExternal: checkExternal,
          endOutside: endOutside,
          containsSelf: containsSelf,
          dockerDown: dockerDown,
          rail: rail,
        );

    testWidgets('단축키: Cmd R 은 새로고침(전체 실행 아님), Cmd . 전체 종료, 확인 창이 떠 있으면 동작하지 않는다 (AT-36)', (tester) async {
      final checked = <String>[];
      final runner = FakeOrchestrator(projects);
      await pumpScreen(tester, dashboard(runner, checkExternal: (id) async => checked.add(id)));
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pumpAndSettle();
      }

      showDialog<void>(context: tester.element(find.byType(DashboardScreen)), builder: (_) => const AlertDialog(content: Text('확인 창')));
      await tester.pumpAndSettle();
      await press(LogicalKeyboardKey.keyR);
      expect(checked, hasLength(1), reason: '확인 창이 떠 있으면 새로고침하지 않는다(처음 열 때 한 번만)');
      Navigator.of(tester.element(find.text('확인 창'))).pop();
      await tester.pumpAndSettle();

      await press(LogicalKeyboardKey.keyR);
      expect(checked, hasLength(2));
      expect(find.text('실행 중'), findsNothing, reason: 'Cmd R 은 전체 실행이 아니다');
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();
      expect(find.text('실행 중'), findsWidgets);
      await press(LogicalKeyboardKey.period);
      expect(find.text('실행 중'), findsNothing);
    });

    testWidgets('아무것도 실행하지 않았으면 화면을 열어도 헬스체크를 하지 않는다', (tester) async {
      final qa = _CountingQa(projects);
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), qa: qa));
      expect(qa.checks, 0, reason: '실행한 적이 없는데 검사하면 실패 기록만 쌓인다');
      await tester.pumpWidget(const SizedBox());
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), qa: qa));
      expect(qa.checks, 0, reason: '다시 열어도 기록이 늘지 않는다');
    });

    testWidgets('화면을 켜 둔 채 항목을 켜고 끌 때 헬스체크를 다시 한다', (tester) async {
      final qa = _CountingQa(projects);
      final runner = FakeOrchestrator(projects);
      await pumpScreen(tester, dashboard(runner, qa: qa));
      await runner.start(_web);
      await tester.pumpAndSettle();
      expect(qa.checks, 1);
      await runner.stop(_web);
      await tester.pumpAndSettle();
      expect(qa.checks, 2, reason: '끈 뒤에도 다시 검사한다');
    });

    testWidgets('전체 실행이 끝난 기록이 있으면 화면을 열 때 한 번 검사한다', (tester) async {
      final qa = _CountingQa(projects);
      final runner = FakeOrchestrator(projects);
      await runner.runAll(_web.projectId);
      await pumpScreen(tester, dashboard(runner, qa: qa));
      expect(qa.checks, 1, reason: '지난 결과가 실행보다 오래됐으면 새로 본다');
    });

    testWidgets('다른 탭에서 F5 를 누르면 로그 탭으로 와서 헬스체크를 다시 한다', (tester) async {
      final qa = _CountingQa(projects);
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), qa: qa, tabs: [ProjectTab(id: 'x', label: '다른 탭', order: 1, build: (_, _) => const Text('다른 탭 내용'))]));
      await tester.tap(find.text('다른 탭'));
      await tester.pumpAndSettle();
      expect(find.text('다른 탭 내용'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pumpAndSettle();
      expect(find.text('다른 탭 내용'), findsNothing);
      expect(qa.checks, 1, reason: '실행한 적이 없어 열 때는 검사하지 않고, F5 로 한 번');
    });

    testWidgets('머리를 접으면 이름·요약 상태·버튼만 남는다', (tester) async {
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects)));
      expect(find.text('Spring Boot'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('fold-head')));
      await tester.pumpAndSettle();
      expect(find.text('Spring Boot'), findsNothing);
      expect(find.text('동아리 행사 예약 웹서비스 (2025 캡스톤)'), findsNothing);
      expect(find.text('my-team-project'), findsOneWidget);
      expect(find.text('중지'), findsWidgets);
      expect(tip('전체 실행'), findsOneWidget);
    });

    testWidgets('머리를 접으면 이름·상태가 [내 프로젝트] 줄로 올라오고 실행 아이콘이 같은 줄 오른쪽 끝에 있다', (tester) async {
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects)));
      await tester.tap(find.byKey(const ValueKey('fold-head')));
      await tester.pumpAndSettle();
      final backLink = find.text('내 프로젝트').last; // 앞의 것은 왼쪽 메뉴
      final back = tester.getCenter(backLink).dy;
      expect(tester.getCenter(find.text('my-team-project')).dy, closeTo(back, 8), reason: '같은 줄');
      expect(tester.getCenter(find.text('my-team-project')).dx, greaterThan(tester.getCenter(backLink).dx));
      expect(tester.getCenter(tip('전체 실행')).dy, closeTo(back, 30), reason: '같은 줄');
      expect(tester.getCenter(tip('전체 실행')).dx, greaterThan(tester.getSize(find.byType(MaterialApp)).width * 0.5), reason: '오른쪽');
      // 접기 버튼은 탭 메뉴 바로 위 가운데
      final fold = tester.getCenter(find.byKey(const ValueKey('fold-head')));
      expect(fold.dy, lessThan(tester.getTopLeft(find.byKey(const ValueKey('project-tabs'))).dy));
      expect(fold.dx, closeTo(tester.getCenter(find.byType(MaterialApp)).dx, 400));
    });

    testWidgets('넓은 창에서도 실행 버튼의 오른쪽 끝이 아래 본문 끝과 같다', (tester) async {
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects)));
      tester.view.physicalSize = const Size(1800, 1600);
      await tester.pumpAndSettle();
      final body = tester.getTopRight(find.byKey(const ValueKey('flow'))).dx; // 본문 오른쪽 끝
      expect(tester.getTopRight(tip('전체 실행')).dx, closeTo(body, 1));
      await tester.tap(find.byKey(const ValueKey('fold-head')));
      await tester.pumpAndSettle();
      expect(tester.getTopRight(tip('전체 실행')).dx, closeTo(body, 1), reason: '접힘');
    });

    testWidgets('작은 창에서 운동장을 가장 넓게 펼쳐도 머리가 넘치지 않는다(접힘·펼침)', (tester) async {
      tester.view.physicalSize = const Size(960, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final rail = ProjectRail(field: (context, extra, {open = false}) => SizedBox(width: 420, child: Column(children: extra)));
      await tester.pumpWidget(MaterialApp(home: dashboard(FakeOrchestrator(projects), rail: rail)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '펼침');
      await tester.tap(find.byKey(const ValueKey('fold-head')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '접힘');
    });

    // 창 최소 폭에서 운동장을 가장 넓게 펼치고 모바일 기기 칸까지 있어도 넘치지 않아야 한다
    for (final width in [960.0, 1280.0, 1920.0]) {
      testWidgets('기기 칸이 있는 머리: 창 폭 ${width.toInt()} 에서 넘치지 않고 실행 버튼과 같은 높이', (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        const pixel = (id: 'Pixel_9', name: 'sdk gphone64 arm64 아주 긴 기기 이름', platform: 'android', emulator: true, off: true);
        final rail = ProjectRail(field: (context, extra, {open = false}) => const SizedBox(width: 460));
        final p = await projects.getProject('my-team-project');
        await tester.pumpWidget(MaterialApp(
          home: DashboardScreen(
            projectId: p.id,
            projects: projects,
            runner: FakeOrchestrator(projects),
            ports: FakePortProbe(),
            runtime: FakeRuntimeQuery(),
            rail: rail,
            hasMobile: (_) async => true,
            deviceList: (_) async => (targets: [pixel], selected: pixel),
          ),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '펼침');
        final menu = find.ancestor(of: find.byIcon(Icons.smartphone), matching: find.byType(OutlinedButton));
        final run = find.ancestor(of: find.byIcon(Icons.play_arrow), matching: find.byWidgetPredicate((w) => w is FilledButton));
        expect(tester.getSize(menu).height, tester.getSize(run).height);
        await tester.tap(find.byKey(const ValueKey('fold-head')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '접힘');
      });
    }

    testWidgets('로그: 자동 스크롤은 켜짐·꺼짐 글자로 보이고, 화면 지우기는 화면에서만 숨긴다', (tester) async {
      final logs = _FakeLogs({'api': ['2026-11-24T10:00:01.000 out | 첫 줄']});
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), logs: logs));
      await tester.tap(find.byKey(const ValueKey('flow-api')));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
      await tester.tap(find.text('자동 스크롤 켜짐'));
      await tester.pump();
      expect(find.text('자동 스크롤 꺼짐'), findsOneWidget);
      expect(find.textContaining('첫 줄', findRichText: true), findsOneWidget);
      await tester.tap(find.text('화면 지우기'));
      await tester.pump();
      expect(find.textContaining('첫 줄', findRichText: true), findsNothing);
      expect(find.text('화면에서 지움 · 새 출력부터 표시'), findsOneWidget);
      expect(await logs.tail(const ItemRef(projectId: 'my-team-project', serviceId: 'api')), isNotEmpty, reason: '파일은 그대로');
    });

    testWidgets('로그: 위로 올리면 자동 스크롤이 꺼지고, 맨 아래로 내려오면 다시 켜진다', (tester) async {
      final logs = _FakeLogs({'api': [for (var i = 0; i < 60; i++) '2026-11-24T10:00:${(i % 60).toString().padLeft(2, '0')}.000 out | 줄 $i']});
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), logs: logs));
      await tester.tap(find.byKey(const ValueKey('flow-api')));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
      await tester.pump();
      expect(find.text('자동 스크롤 켜짐'), findsOneWidget);

      final line = find.textContaining('줄 59', findRichText: true);
      await tester.drag(line, const Offset(0, 200)); // 손가락을 내리면 위쪽 줄이 보인다
      await tester.pump();
      expect(find.text('자동 스크롤 꺼짐'), findsOneWidget);

      await tester.drag(find.descendant(of: find.byType(SelectionArea), matching: find.byType(Scrollable)).first, const Offset(0, -2000));
      await tester.pump();
      expect(find.text('자동 스크롤 켜짐'), findsOneWidget);
    });

    testWidgets('실행 중이면 사각형 정지 아이콘, 아니면 재생 아이콘', (tester) async {
      final runner = FakeOrchestrator(projects);
      await pumpScreen(tester, dashboard(runner));
      expect(find.descendant(of: tip('전체 실행'), matching: find.byIcon(Icons.play_arrow)), findsOneWidget);
      expect(tip('전체 종료'), findsNothing);
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: tip('전체 종료'), matching: find.byIcon(Icons.stop)), findsOneWidget);
      expect(tip('전체 실행'), findsNothing);
    });

    testWidgets('폴더 아이콘은 넓은 창에서 오른쪽 끝 띠에 있고 누르면 앱 안에서 파일 트리가 펼쳐진다', (tester) async {
      final dir = Directory.systemTemp.createTempSync('popoling-tree');
      addTearDown(() => dir.deleteSync(recursive: true));
      Directory('${dir.path}/src').createSync();
      File('${dir.path}/.env').writeAsStringSync('SECRET=1');
      File('${dir.path}/README.md').writeAsStringSync('hi');
      final p = await projects.getProject('my-team-project');
      projects = FakeProjectRepository(projects: [Project(id: p.id, name: p.name, folderPath: dir.path, registeredAt: p.registeredAt, category: p.category, config: p.config)]);
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects)));
      expect(find.byKey(const ValueKey('folder-rail')), findsOneWidget);
      expect(tester.getCenter(find.byKey(const ValueKey('open-folder'))).dx, greaterThan(1280 - 80));
      // 폴더 읽기는 진짜 입출력이라 시계를 흉내 내는 곳 밖에서 기다린다
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('open-folder')));
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('file-tree')), findsOneWidget);
      for (final name in ['src', '.env', 'README.md']) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
      expect(find.text('SECRET=1'), findsNothing, reason: '파일 내용은 읽지 않는다');
      expect(find.descendant(of: find.byKey(const ValueKey('file-tree')), matching: find.byIcon(Icons.stadium_outlined)), findsNothing, reason: '패널 머리에는 닫기만');
      await tester.tap(find.byKey(const ValueKey('file-tree-collapse')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('file-tree')), findsNothing);
      expect(find.byKey(const ValueKey('open-folder')), findsOneWidget, reason: '접으면 아이콘 띠로');
    });

    testWidgets('파일 트리를 펼쳐도 띠가 남고, 띠의 운동장 아이콘을 누르면 운동장이 펼친 채로 돌아온다', (tester) async {
      final opens = <bool>[];
      final rail = ProjectRail(
        field: (context, extra, {open = false}) {
          opens.add(open);
          return Column(children: extra);
        },
      );
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), rail: rail));
      await tester.tap(find.byKey(const ValueKey('open-folder')));
      await tester.pump();
      expect(find.byKey(const ValueKey('open-folder')), findsOneWidget, reason: '띠의 폴더 아이콘이 남는다');
      await tester.tap(find.byKey(const ValueKey('show-field')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('file-tree')), findsNothing);
      expect(opens.first, isFalse, reason: '처음엔 접힘');
      expect(opens.last, isTrue);
    });

    testWidgets('운동장이 있으면 접힌 운동장 아이콘 아래에 폴더 아이콘이 놓인다', (tester) async {
      final rail = ProjectRail(
        field: (context, extra, {open = false}) => Container(width: 40, color: const Color(0xFF1C1E24), child: Column(children: [const Icon(Icons.stadium_outlined), ...extra])),
      );
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), rail: rail));
      expect(find.byKey(const ValueKey('folder-rail')), findsNothing, reason: '운동장이 띠를 채운다');
      expect(tester.getTopLeft(find.byKey(const ValueKey('open-folder'))).dy, greaterThan(tester.getBottomLeft(find.byIcon(Icons.stadium_outlined)).dy - 1));
    });

    // 창 최소 폭은 960(macOS minSize·Windows 최소 크기)이다. 그보다 좁은 창은 만들 수 없다.
    for (final width in [960.0, 1100.0, 1280.0, 1920.0]) {
      testWidgets('폭 ${width.toInt()}에서도 머리와 탭이 넘치지 않는다(접힘·펼침)', (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(home: dashboard(FakeOrchestrator(projects))));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '펼침');
        expect(find.byKey(const ValueKey('open-folder')), findsOneWidget, reason: '띠든 머리든 폴더 아이콘은 하나');
        await tester.tap(find.byKey(const ValueKey('fold-head')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '접힘');
        expect(find.byKey(const ValueKey('open-folder')), findsOneWidget);
      });
    }

    testWidgets('Docker 가 꺼져 전체 실행을 막았으면 안내와 요약 확인 필요 (AT-08)', (tester) async {
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), dockerDown: (_) => true));
      expect(find.textContaining('Docker Desktop 을 켠 뒤'), findsOneWidget);
      expect(find.text('확인 필요'), findsOneWidget);
      expect(find.text('확인 필요 · Docker 가 꺼져 있어 아무 항목도 시작하지 않았어요'), findsOneWidget);
    });

    testWidgets('설정 파일이 깨졌으면 머리에 설정 오류와 줄 번호를 보이고, 실행 항목이 없다고 하지 않는다 (#120)', (tester) async {
      projects = FakeProjectRepository(projects: [
        Project(
          id: 'broken',
          name: 'broken',
          folderPath: '/p/broken',
          registeredAt: DateTime(2026, 12, 2),
          configIssues: const [
            ConfigIssue(path: '', line: 4, message: '목록을 닫는 `]`가 없어요.'),
            ConfigIssue(path: 'services[0].id', message: 'id 가 비었어요.'),
          ],
        ),
      ]);
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), id: 'broken'));
      expect(find.text('설정 오류'), findsOneWidget);
      expect(find.text('설정 파일에 고칠 곳이 있어요. 아래 안내를 보고 설정 탭에서 고쳐 주세요.'), findsOneWidget);
      expect(find.text('설정 파일에 문제가 있어 실행할 수 없어요: 4번째 줄: 목록을 닫는 `]`가 없어요. 외 1개'), findsOneWidget);
      expect(find.textContaining('실행 항목이 아직 없어요'), findsNothing);
      expect(find.text('실행 항목 없음'), findsNothing);
    });

    testWidgets('설정 탭에서는 위쪽 설정 오류 안내를 숨긴다. 설정 탭이 모두 보여 줘서 (#120)', (tester) async {
      projects = FakeProjectRepository(projects: [
        Project(
          id: 'broken',
          name: 'broken',
          folderPath: '/p/broken',
          registeredAt: DateTime(2026, 12, 2),
          configIssues: const [ConfigIssue(path: '', line: 4, message: '목록을 닫는 `]`가 없어요.')],
        ),
      ]);
      await pumpScreen(
        tester,
        dashboard(FakeOrchestrator(projects), id: 'broken', tabs: [ProjectTab(id: 'settings', label: '설정', order: 1, build: (_, _) => const Text('설정 탭 내용'))]),
      );
      expect(find.textContaining('설정 파일에 문제가 있어 실행할 수 없어요'), findsOneWidget);
      await tester.tap(find.text('설정'));
      await tester.pumpAndSettle();
      expect(find.text('설정 탭 내용'), findsOneWidget);
      expect(find.textContaining('설정 파일에 문제가 있어 실행할 수 없어요'), findsNothing);
    });

    testWidgets('같은 Compose 파일의 Docker 항목은 한 묶음, 카드에 Docker · 포트 (#178)', (tester) async {
      projects = FakeProjectRepository(projects: [
        Project(
          id: 'docs',
          name: 'docs',
          folderPath: '/p/docs',
          registeredAt: DateTime(2026, 12, 1),
          config: const ProjectConfig(name: 'docs', services: [
            ComposeService(id: 'db', file: './docker-compose.yml', services: ['db']),
            ComposeService(id: 'api', file: './docker-compose.yml', services: ['api'], ports: [8000], dependsOn: ['db']),
            ProcessService(id: 'web', cwd: '.', command: ['npm', 'run', 'dev'], ports: [5173], dependsOn: ['api']),
          ]),
        ),
      ]);
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), id: 'docs'));
      expect(find.text('Docker Compose · docker-compose.yml'), findsOneWidget);
      final group = find.byKey(const ValueKey('docker-group-db'));
      expect(find.descendant(of: group, matching: find.byKey(const ValueKey('flow-api'))), findsOneWidget);
      expect(find.descendant(of: group, matching: find.byKey(const ValueKey('flow-web'))), findsNothing);
      expect(find.text('Docker · 포트 8000'), findsOneWidget);
      expect(find.text('프로세스 · 포트 5173'), findsOneWidget);
    });

    testWidgets('Docker 항목을 고르면 [다시 빌드하고 시작]이 보이고, 누르면 그 항목을 다시 빌드한다 (#178)', (tester) async {
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects)));
      expect(find.text('다시 빌드하고 시작'), findsNothing, reason: '다시 빌드를 못 하는 실행기면 숨긴다');

      final runner = _RebuildOrchestrator(projects);
      await pumpScreen(tester, dashboard(runner));
      expect(find.text('다시 빌드하고 시작'), findsNothing, reason: '프로세스 항목에는 없다');
      await tester.tap(find.byKey(const ValueKey('flow-db')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('다시 빌드하고 시작'));
      await tester.pumpAndSettle();
      expect(runner.rebuilt, [const ItemRef(projectId: 'my-team-project', serviceId: 'db')]);
    });

    testWidgets('빌드 실패면 실패 안내 칸에 [다시 빌드하고 시작]이 있으니 아래 안내는 숨긴다 (#180)', (tester) async {
      const db = ItemRef(projectId: 'my-team-project', serviceId: 'db');
      final runner = _RebuildOrchestrator(projects)
        ..failing.add(db)
        ..causes[db] = const ImageBuildFailed(evidence: ['ERROR: failed to solve']);
      await pumpScreen(tester, dashboard(runner, panels: ProjectPanels(failure: (_, item, _) => Text('원인 자리 ${item.item.serviceId}'))));
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();
      expect(find.text('원인 자리 db'), findsOneWidget);
      expect(find.textContaining('코드를 고쳤으면'), findsNothing);
    });

    testWidgets('머리에 프로젝트 요약 상태를 보여 주고, 전체 실행하면 실행 흐름 카드 상태가 바뀐다', (tester) async {
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects)));
      for (final id in ['db', 'api', 'web', 'storage']) {
        expect(find.byKey(ValueKey('flow-$id')), findsOneWidget);
      }
      expect(find.text('중지'), findsWidgets);
      expect(find.text('Spring Boot'), findsOneWidget);
      expect(find.text('동아리 행사 예약 웹서비스 (2025 캡스톤)'), findsOneWidget);

      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();
      expect(find.text('실행 중 · 4/4'), findsOneWidget);
      expect(find.text('실행 중'), findsNWidgets(3));
      expect(find.text('연결됨'), findsOneWidget);
    });

    testWidgets('원격보다 뒤처지면 머리에 알리고 전체 실행 뒤 다시 읽는다 (AT-23)', (tester) async {
      final git = _FakeGit(const GitStatus(branch: 'dev', changed: 2, upstream: 'origin/dev'),
          remote: const GitStatus(branch: 'dev', changed: 2, upstream: 'origin/dev', behind: 3));
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), git: git));
      expect(find.text('최신 코드가 있어요 · 3커밋'), findsOneWidget);

      git.current = const GitStatus(branch: 'dev', changed: 2, upstream: 'origin/dev');
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();
      expect(find.textContaining('최신 코드가 있어요'), findsNothing);
    });

    testWidgets('의존 항목이 실패하면 일부 실패와 건너뜀을 보여 준다 (AT-04)', (tester) async {
      final runner = FakeOrchestrator(projects, failing: {const ItemRef(projectId: 'my-team-project', serviceId: 'api')});
      await pumpScreen(tester, dashboard(runner));
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();
      expect(find.text('일부 실패 · 2/4'), findsOneWidget);
      expect(find.text('건너뜀'), findsOneWidget);
    });

    testWidgets('창으로 돌아오면 밖에서 켠 것과 Git 을 다시 보고 지난 건너뜀 표시를 지운다(#268)', (tester) async {
      final checked = <String>[];
      final git = _FakeGit(null);
      var reads = 0;
      final runner = FakeOrchestrator(projects, failing: {const ItemRef(projectId: 'my-team-project', serviceId: 'api')});
      await pumpScreen(tester, dashboard(runner, git: git..onStatus = () => reads++, checkExternal: (id) async => checked.add(id)));
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();
      expect(find.text('건너뜀'), findsOneWidget);
      final before = reads;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(checked, hasLength(2));
      expect(reads, greaterThan(before));
      expect(find.text('건너뜀'), findsNothing);
    });

    testWidgets('직접 멈춘 항목은 건너뜀이 아니라 중지로 보여 준다(#274)', (tester) async {
      await pumpScreen(tester, dashboard(_StoppedRunAll(projects)));
      await tester.tap(tip('전체 실행'));
      expect(find.text('중지'), findsWidgets);
      expect(find.textContaining('건너뜀'), findsNothing);
    });

    testWidgets('shows tabs in order', (tester) async {
      final built = <String>[];
      Widget tab(String label) => const SizedBox();
      await pumpScreen(
        tester,
        dashboard(FakeOrchestrator(projects), tabs: [
          ProjectTab(id: 'env', label: '환경 점검', order: 10, build: (_, id) { built.add(id); return const Text('환경 내용'); }),
          ProjectTab(id: 'git', label: 'Git', order: 20, build: (_, _) => tab('Git')),
        ]),
      );
      final labels = tester.widgetList<Text>(find.descendant(of: find.byKey(const ValueKey('project-tabs')), matching: find.byKey(const ValueKey('tab-label')))).map((t) => t.data).toList();
      expect(labels, ['로그', '환경 점검', 'Git']);
      await tester.tap(find.text('환경 점검'));
      await tester.pumpAndSettle();
      expect(find.text('환경 내용'), findsOneWidget);
      expect(built.last, 'my-team-project');
    });

    testWidgets('탭 안의 위젯이 ProjectTabOpener 로 다른 탭을 연다', (tester) async {
      await pumpScreen(
        tester,
        dashboard(FakeOrchestrator(projects), tabs: [
          ProjectTab(
            id: 'env',
            label: '환경 점검',
            order: 10,
            build: (_, _) => Builder(builder: (c) => TextButton(onPressed: () => ProjectTabOpener.maybeOf(c)!.open('git'), child: const Text('Git 열기'))),
          ),
          ProjectTab(id: 'git', label: 'Git', order: 20, build: (_, _) => const Text('Git 내용')),
        ]),
      );
      await tester.tap(find.text('환경 점검'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Git 열기'));
      await tester.pumpAndSettle();
      expect(find.text('Git 내용'), findsOneWidget);
    });

    testWidgets('tab badge shows problem count', (tester) async {
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), tabs: [
        ProjectTab(id: 'env', label: '환경 점검', order: 10, build: (_, _) => const SizedBox(), badge: (_) => Stream.value(3)),
        ProjectTab(id: 'git', label: 'Git', order: 20, build: (_, _) => const SizedBox(), badge: (_) => Stream.value(0)),
      ]));
      expect(find.text('3'), findsOneWidget);
      expect(find.text('0'), findsNothing);
    });

    testWidgets('flow card selects log', (tester) async {
      final logs = _FakeLogs({'web': ['2026-11-24T10:00:02.000 out | VITE ready'], 'api': ['2026-11-24T10:00:01.000 out | Started']});
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), logs: logs));
      await tester.tap(find.byKey(const ValueKey('flow-web')));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
      expect(find.textContaining('web 로그', findRichText: true), findsOneWidget);
    });

    testWidgets('다시 실행 중 차례를 기다리는 항목은 지난 건너뜀이 아니라 대기 중', (tester) async {
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // 기다리는 항목은 로딩이 계속 돌아 pumpAndSettle 이 끝나지 않는다
      await tester.pumpWidget(MaterialApp(home: dashboard(_WaitingAfterSkip(projects))));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(find.text('대기 중'), findsOneWidget);
      expect(find.text('건너뜀'), findsNothing);
    });

    testWidgets('새로 실패한 항목의 로그를 먼저 보여 준다', (tester) async {
      final runner = FakeOrchestrator(projects, failing: {_web});
      await pumpScreen(tester, dashboard(runner));
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();
      expect(find.textContaining('web 로그', findRichText: true), findsOneWidget);
    });

    testWidgets('failure panel slot', (tester) async {
      final runner = FakeOrchestrator(projects, failing: {_web});
      await pumpScreen(tester, dashboard(runner, panels: ProjectPanels(failure: (_, item, _) => Text('원인 자리 ${item.item.serviceId}'))));
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();
      expect(find.text('원인 자리 web'), findsOneWidget);
    });

    testWidgets('전체 실행 뒤에 멈춘 항목에도 실패 안내 자리를 보이고, 알림 줄은 오류 줄을 보여 준다 (#252)', (tester) async {
      final runner = _CrashOrchestrator(projects);
      await pumpScreen(tester, dashboard(runner, panels: ProjectPanels(failure: (_, item, _) => Text('원인 자리 ${item.item.serviceId}'))));
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();
      expect(find.text('원인 자리 web'), findsNothing);

      runner.crash(_web, const Crashed(exitCode: 1, evidence: ['Error: boom', '    at main']));
      await tester.pumpAndSettle();
      expect(find.text('원인 자리 web'), findsOneWidget);
      expect(find.textContaining('오류 로그: Error: boom'), findsOneWidget);
    });

    testWidgets('failure panel hidden without slot', (tester) async {
      final runner = FakeOrchestrator(projects, failing: {_web});
      await pumpScreen(tester, dashboard(runner));
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();
      expect(find.textContaining('원인 자리'), findsNothing);
    });

    testWidgets('log tab shows health section', (tester) async {
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), qa: FakeQaRunner(projects)));
      expect(find.text('헬스체크'), findsOneWidget);
    });

    testWidgets('no services', (tester) async {
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), id: 'algo-study'));
      expect(find.textContaining('실행 항목이 아직 없어요'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('실행 항목이 없고 setup 자리가 있으면 "실행 방법을 아직 못 찾았어요." 와 그 위젯', (tester) async {
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), id: 'algo-study', setupPanels: ProjectSetupPanels(setup: (_, p) => Text('setup 위젯 ${p.id}'))));
      expect(find.text('실행 방법을 아직 못 찾았어요.'), findsOneWidget);
      expect(find.text('setup 위젯 algo-study'), findsOneWidget);
    });

    testWidgets('머리에 headline 위젯이 보인다', (tester) async {
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), setupPanels: ProjectSetupPanels(headline: (_, p) => Text('요약 ${p.id}'))));
      expect(find.text('요약 my-team-project'), findsOneWidget);
    });

    testWidgets('narrow window', (tester) async {
      tester.view.physicalSize = const Size(1024, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: dashboard(FakeOrchestrator(projects))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('최신 코드를 기다리는 동안 알리고 전체 종료를 누를 수 있다', (tester) async {
      final runner = _SlowRunAll(projects);
      await pumpScreen(tester, dashboard(runner, git: _FakeGit(const GitStatus(branch: 'dev', changed: 0))));
      await tester.tap(tip('전체 실행'));
      await tester.pump();
      expect(find.textContaining('전체 실행을 준비하고'), findsOneWidget);
      await tester.tap(tip('전체 종료'));
      await tester.pumpAndSettle();
      expect(runner.stopAlls, 1);
      runner.gate.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('전체 실행을 준비하고'), findsNothing);
    });

    testWidgets('전체 실행 중에는 [시작 취소] 없이 [전체 종료]만 보인다 (AT-27)', (tester) async {
      final runner = _SlowRunAll(projects);
      await pumpScreen(tester, dashboard(runner));
      await tester.tap(tip('전체 실행'));
      await tester.pump();
      expect(tip('시작 취소'), findsNothing);
      expect(tip('전체 종료'), findsOneWidget);
    });

    testWidgets('전체 실행에서 준비 시간을 넘긴 항목은 알림 줄에 이유와 [더 기다리기]·[끄기]를 보여 준다 (AT-05)', (tester) async {
      const api = ItemRef(projectId: 'my-team-project', serviceId: 'api');
      final runner = _WaitLongerOrchestrator(projects, failing: {api}, causes: {api: const ReadyTimeout(Duration(seconds: 120))});
      await pumpScreen(tester, dashboard(runner));
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();
      expect(find.textContaining('api · 실패했어요.'), findsOneWidget);
      expect(find.text('끄기'), findsOneWidget);

      runner.failing.remove(api);
      await tester.tap(find.text('더 기다리기'));
      await tester.pumpAndSettle();
      expect(runner.waited, [api]);
      expect(find.text('더 기다리기'), findsNothing);
      expect(runner.stateOf(const ItemRef(projectId: 'my-team-project', serviceId: 'web')), ItemState.ready);
    });

    testWidgets('준비 시간 초과면 [준비 조건 바꾸기]로 설정 탭을 열고 [다시 시작]으로 끈 뒤 다시 켠다', (tester) async {
      const api = ItemRef(projectId: 'my-team-project', serviceId: 'api');
      final runner = _WaitLongerOrchestrator(projects, failing: {api}, causes: {api: const ReadyTimeout(Duration(seconds: 120))});
      await pumpScreen(
        tester,
        dashboard(runner, tabs: [ProjectTab(id: 'settings', label: '설정', order: 30, build: (_, _) => const Text('설정 탭 내용'))]),
      );
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('준비 조건 바꾸기'));
      await tester.pumpAndSettle();
      expect(find.text('설정 탭 내용'), findsOneWidget);

      runner.failing.remove(api);
      await tester.tap(find.text('다시 시작'));
      await tester.pumpAndSettle();
      expect(runner.stateOf(api), ItemState.ready);
      expect(find.text('다시 시작'), findsNothing);
    });

    testWidgets('준비 완료였던 web 이 종료 코드 134로 멈추면 종료 코드·마지막 로그 줄·로그 위치와 [다시 켜기]를 보여 준다 (AT-25)', (tester) async {
      final runner = _CrashOrchestrator(projects);
      await pumpScreen(tester, dashboard(runner));
      await runner.start(_web);
      runner.crash(_web, const Crashed(exitCode: 134, evidence: ['GET / 200', 'Abort trap: 6']));
      await tester.pumpAndSettle();

      expect(find.textContaining('web · 멈춤 · 종료 코드 134'), findsOneWidget);
      expect(find.textContaining('마지막 로그: Abort trap: 6'), findsOneWidget);
      expect(find.textContaining('my-team-project${Platform.pathSeparator}web.log'), findsOneWidget);

      await tester.tap(find.text('다시 켜기'));
      await tester.pumpAndSettle();
      expect(runner.stateOf(_web), ItemState.ready);
      expect(find.text('다시 켜기'), findsNothing);
    });

    testWidgets('시작 실패면 종료 코드 대신 이유를 보여 주고 [다시 켜기]를 준다', (tester) async {
      final runner = FakeOrchestrator(projects, failing: {_web}, causes: {_web: const ToolMissing('node')});
      await pumpScreen(tester, dashboard(runner));
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();

      expect(find.textContaining('web · 시작 실패 · 실패했어요.'), findsOneWidget);
      runner.failing.remove(_web);
      await tester.tap(find.text('다시 켜기'));
      await tester.pumpAndSettle();
      expect(runner.stateOf(_web), ItemState.ready);
    });

    testWidgets('확인 불가면 뜻·PID·직접 확인 방법을 보여 주고, 끄는 버튼 없이 [기록 지우고 다시 시작]만 준다 (AT-07, #102)', (tester) async {
      final runner = _UnknownOrchestrator(projects, {_web});
      final forgotten = <ItemRef>[];
      await pumpScreen(
        tester,
        dashboard(runner, unknownPid: (item) => item == _web ? 4242 : null, forget: (item) async {
          forgotten.add(item);
          runner.unknown.remove(item);
        }),
      );
      expect(find.textContaining('web · 확인 불가'), findsOneWidget);
      expect(find.textContaining('끄지 않았어요'), findsOneWidget);
      expect(find.textContaining('PID 4242'), findsOneWidget);
      expect(find.text('끄기'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, '끄기'), findsNothing, reason: '그 프로세스를 끄는 버튼은 없다');

      await tester.tap(find.text('기록 지우고 다시 시작'));
      await tester.pumpAndSettle();
      expect(forgotten, [_web]);
      expect(runner.stateOf(_web), ItemState.ready);
      expect(runner.stops, isEmpty);
      expect(find.text('기록 지우고 다시 시작'), findsNothing);
    });

    testWidgets('터미널에서 켠 항목은 이미 켜져 있음·PID 를 보여 주고 켜고 끄는 버튼이 없다, 화면을 열면 다시 확인한다', (tester) async {
      final checked = <String>[];
      await pumpScreen(
        tester,
        dashboard(FakeOrchestrator(projects),
            externalPid: (item) => item == _web ? 777 : null, checkExternal: (id) async => checked.add(id)),
      );
      expect(checked, ['my-team-project']);
      expect(find.text('이미 켜져 있음 · 터미널'), findsOneWidget);
      expect(find.textContaining('터미널 등에서 이미 켜져 있어요 (PID 777)'), findsOneWidget);
      expect(find.text('기록 지우고 다시 시작'), findsNothing);
    });

    testWidgets('터미널에서 켠 항목도 카드 토글로 끈다: 확인 창에서 동의해야 끄고, 안 꺼지면 강제 종료를 한 번 더 묻는다', (tester) async {
      final calls = <(ItemRef, bool)>[];
      await pumpScreen(
        tester,
        dashboard(_AllReady(projects), externalPid: (item) => item == _web ? 777 : null, endOutside: (item, {force = false}) async {
          calls.add((item, force));
          return force ? OutsideEnd.ended : OutsideEnd.stillRunning;
        }),
      );
      final toggle = find.descendant(of: find.byKey(const ValueKey('flow-web')), matching: find.byTooltip('중지'));
      expect(find.widgetWithText(Btn, '끄기'), findsNothing, reason: '알림에 따로 끄는 버튼을 두지 않는다');
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('터미널에서 켠 web (PID 777)을 끌까요?'), findsOneWidget);
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty, reason: '취소하면 끄지 않는다');

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '끄기'));
      await tester.pumpAndSettle();
      expect(find.text('web (PID 777)이 꺼지지 않았어요'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '강제 종료'));
      await tester.pumpAndSettle();
      expect(calls, [(_web, false), (_web, true)]);
    });

    testWidgets('끄려는 항목이 지금 보는 포폴링을 켠 프로그램이면 확인 창에 같이 꺼진다고 미리 알린다', (tester) async {
      await pumpScreen(
        tester,
        dashboard(_AllReady(projects),
            externalPid: (item) => item == _web ? 777 : null,
            endOutside: (item, {force = false}) async => OutsideEnd.ended,
            containsSelf: (item) async => item == _web),
      );
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('flow-web')), matching: find.byTooltip('중지')));
      await tester.pumpAndSettle();
      expect(find.text('web (PID 777)은 지금 보고 있는 포폴링을 켠 프로그램이에요. 끄면 포폴링도 같이 꺼져요.\n저장하지 않은 내용은 사라질 수 있어요.'), findsOneWidget);
    });

    testWidgets('다른 프로그램이면 같이 꺼진다는 안내가 없다', (tester) async {
      await pumpScreen(
        tester,
        dashboard(_AllReady(projects),
            externalPid: (item) => item == _web ? 777 : null,
            endOutside: (item, {force = false}) async => OutsideEnd.ended,
            containsSelf: (item) async => false),
      );
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('flow-web')), matching: find.byTooltip('중지')));
      await tester.pumpAndSettle();
      expect(find.text('저장하지 않은 내용은 사라질 수 있어요.'), findsOneWidget);
      expect(find.textContaining('포폴링도 같이'), findsNothing);
    });

    testWidgets('[전체 종료]는 터미널에서 켠 항목도 확인 창 한 번을 거쳐 함께 끄고, [취소]면 아무것도 끄지 않는다', (tester) async {
      final calls = <ItemRef>[];
      final runner = _AllReady(projects);
      await pumpScreen(
        tester,
        dashboard(runner, externalPid: (item) => item == _web ? 777 : null, endOutside: (item, {force = false}) async {
          calls.add(item);
          return OutsideEnd.ended;
        }),
      );
      await tester.tap(tip('전체 종료'));
      await tester.pumpAndSettle();
      expect(find.text('터미널에서 켠 web (PID 777)을 끌까요?'), findsOneWidget);
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(runner.stopAlls, 0, reason: '[취소]면 포폴링이 띄운 항목도 끄지 않는다');

      await tester.tap(tip('전체 종료'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '끄기'));
      await tester.pumpAndSettle();
      expect(calls, [_web]);
      expect(runner.stopAlls, 1);
    });

    testWidgets('모든 항목이 터미널에서 켜져 있으면 요약은 실행 중, [전체 실행]은 누를 수 없다', (tester) async {
      await pumpScreen(tester, dashboard(_AllReady(projects), externalPid: (_) => 777));
      expect(find.textContaining('실행 중 ·'), findsWidgets);
      expect(find.text('중지'), findsNothing);
      expect(tester.widget<ButtonStyleButton>(find.descendant(of: tip('전체 실행'), matching: find.bySubtype<ButtonStyleButton>())).onPressed, isNull);
    });

    testWidgets('밖에서 켠 Docker 카드는 `밖에서 켜짐`이고 켜고 끄는 스위치가 없다 (#265)', (tester) async {
      await pumpScreen(tester, dashboard(_AllReady(projects), outsideCompose: (item) => item.serviceId == 'db'));
      final card = find.byKey(const ValueKey('flow-db'));
      expect(find.descendant(of: card, matching: find.text('밖에서 켜짐')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.byTooltip('시작')), findsNothing);
      expect(find.descendant(of: card, matching: find.byTooltip('중지')), findsNothing);
      expect(find.textContaining('터미널에서 끈 뒤 새로고침'), findsOneWidget);
    });

    testWidgets('기록을 지울 수 없는 실행기면 [기록 지우고 다시 시작] 없이 안내만 보여 준다', (tester) async {
      await pumpScreen(tester, dashboard(_UnknownOrchestrator(projects, {_web})));
      expect(find.textContaining('web · 확인 불가'), findsOneWidget);
      expect(find.text('기록 지우고 다시 시작'), findsNothing);
    });

    testWidgets('오른쪽 띠 [사용량]은 화면을 막지 않는 전체 사용량 카드를 띄우고, 다시 누르거나 바깥을 누르면 닫힌다 (FR-21)', (tester) async {
      final usage = UsageTracker(
        events: const Stream.empty(),
        processes: () => const [],
        compose: () => const [],
        readCompose: (_) async => const {},
        totalMemory: () async => null,
      );
      addTearDown(usage.dispose);
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: nav,
        builder: (_, child) => AppShell(
          navigatorKey: nav,
          observer: ShellObserver(),
          showMenu: (_) => false,
          titleBar: const TitleBarStyle(),
          child: UsageTitle(usage: usage, projects: projects, child: child!),
        ),
        home: DashboardScreen(
          projectId: 'my-team-project',
          projects: projects,
          runner: FakeOrchestrator(projects),
          ports: FakePortProbe(),
          runtime: FakeRuntimeQuery(),
          usage: usage,
        ),
      ));
      await tester.pumpAndSettle();
      final icon = find.descendant(of: find.byKey(const ValueKey('folder-rail')), matching: find.byKey(const ValueKey('usage-icon')));
      expect(icon, findsOneWidget, reason: '아이콘은 오른쪽 띠에 있다');
      expect(find.byKey(const ValueKey('usage-panel')), findsNothing);

      await tester.tap(icon);
      await tester.pumpAndSettle();
      expect(find.text('포폴링 사용량'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('usage-project-my-team-project')), matching: find.text('지금 보는 프로젝트')), findsOneWidget,
          reason: '지금 보는 프로젝트를 맨 위에');

      // 카드가 떠 있어도 화면을 막지 않는다: 단축키가 듣는다
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.period);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(find.text('실행 중'), findsNothing);
      expect(find.byKey(const ValueKey('usage-panel')), findsOneWidget);

      await tester.tap(icon);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('usage-panel')), findsNothing, reason: '다시 누르면 닫힌다');

      // 빠르게 두 번 눌러도 카드가 겹쳐 뜨지 않는다(열기 → 닫기)
      await tester.tap(icon);
      await tester.tap(icon);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('usage-panel')), findsNothing);

      // 같은 자리를 쓰는 파일 트리를 열면 닫히고, 사용량을 열면 파일 트리가 닫힌다
      await tester.tap(icon);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open-folder')));
      await tester.pump();
      expect(find.byKey(const ValueKey('usage-panel')), findsNothing);
      expect(find.byKey(const ValueKey('file-tree')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('usage-icon')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('file-tree')), findsNothing);
      expect(find.byKey(const ValueKey('usage-panel')), findsOneWidget);
      await tester.tap(find.byTooltip('사용량 접기'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('usage-panel')), findsNothing);

      // 프로젝트 화면 위에 다른 화면이 떠 있으면 '지금 보는 프로젝트'가 아니다
      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Row(children: [Expanded(child: Text('다른 화면')), SideStrip(children: [])]))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('usage-icon')));
      await tester.pumpAndSettle();
      expect(find.text('지금 보는 프로젝트'), findsNothing);
    });

    testWidgets('다른 탭에서 [전체 실행]하면 실행이 끝나기 전에 로그 탭으로 바뀐다 (#289)', (tester) async {
      final runner = _SlowRunAll(projects);
      await pumpScreen(tester, dashboard(runner, tabs: [ProjectTab(id: 'x', label: '다른 탭', order: 1, build: (_, _) => const Text('다른 탭 내용'))]));
      await tester.tap(find.text('다른 탭'));
      await tester.pumpAndSettle();
      await tester.tap(tip('전체 실행'));
      await tester.pump();
      await tester.pump();
      expect(find.text('다른 탭 내용'), findsNothing);
      expect(find.text('실행 흐름'), findsOneWidget);
      runner.gate.complete();
      await tester.pumpAndSettle();
    });

    group('pull 뒤 바뀐 명령 확인 창 (#103)', () {
      final commit = FileCommit(shortHash: '4d6153a', author: '윤서', committedAt: DateTime(2026, 12, 1, 9, 5), subject: 'web 실행 명령 바꿈');

      DashboardScreen screen(_SyncProjects repo, Orchestrator runner, {List<ProjectTab> tabs = const []}) => DashboardScreen(
            tabs: tabs,
            projectId: 'my-team-project',
            projects: repo,
            runner: runner,
            ports: FakePortProbe(),
            runtime: FakeRuntimeQuery(),
            fileHistory: FakeFileHistory(repo, commits: {('my-team-project', 'popoling.yaml'): commit}),
          );

      testWidgets('받은 코드에서 명령이 바뀌면 바뀐 줄·커밋을 보여 주고 [확인하고 실행]하면 기록하고 다시 실행한다', (tester) async {
        final repo = _SyncProjects();
        final runner = _PullChangesCommands(repo);
        await pumpScreen(tester, screen(repo, runner));
        await tester.tap(tip('전체 실행'));
        await tester.pumpAndSettle();

        expect(find.text('최신 코드에서 실행 명령이 바뀌었어요'), findsOneWidget);
        expect(find.text('4d6153a · web 실행 명령 바꿈'), findsOneWidget);
        expect(find.text('지금: npm run evil · 포트 5173 · 폴더 ./frontend'), findsOneWidget);
        expect(find.text('이전: npm run dev · 포트 5173 · 폴더 ./frontend'), findsOneWidget, reason: '이전 줄에도 포트를 보여 준다');
        expect(find.textContaining('이전: '), findsOneWidget, reason: '바뀐 web 한 항목만 보여 준다');
        await tester.tap(find.text('확인하고 실행'));
        await tester.pumpAndSettle();
        expect(repo.confirmed.single.config!.services.whereType<ProcessService>().firstWhere((s) => s.id == 'web').command, ['npm', 'run', 'evil']);
        expect(runner.runs, 2);
      });

      testWidgets('[취소]하면 확인을 기록하지 않고 다시 실행하지 않는다', (tester) async {
        final repo = _SyncProjects();
        final runner = _PullChangesCommands(repo);
        await pumpScreen(tester, screen(repo, runner));
        await tester.tap(tip('전체 실행'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('취소'));
        await tester.pumpAndSettle();
        expect(repo.confirmed, isEmpty);
        expect(runner.runs, 1);
      });

      testWidgets('이미 명령 확인이 필요하면(Git 탭에서 받은 뒤) 실행하기 전에 묻고, [취소]면 실행하지 않는다', (tester) async {
        final repo = _SyncProjects();
        final runner = _PullChangesCommands(repo);
        await pumpScreen(tester, screen(repo, runner, tabs: [ProjectTab(id: 'x', label: '다른 탭', order: 1, build: (_, _) => const Text('다른 탭 내용'))]));
        repo.changed = await repo.webChanged();
        await tester.tap(find.text('다른 탭'));
        await tester.pumpAndSettle();
        await tester.tap(tip('전체 실행'));
        await tester.pumpAndSettle();
        expect(find.text('최신 코드에서 실행 명령이 바뀌었어요'), findsOneWidget);
        await tester.tap(find.text('취소'));
        await tester.pumpAndSettle();
        expect(runner.runs, 0, reason: '아무것도 실행하지 않는다');
        expect(find.text('다른 탭 내용'), findsOneWidget, reason: '[취소]면 탭을 바꾸지 않는다 (#289)');
      });
    });

    testWidgets('웹 화면이 있는 켜진 항목 카드에만 [열기]가 보이고 누르면 브라우저로 연다', (tester) async {
      final opened = <Uri>[];
      await pumpScreen(
        tester,
        DashboardScreen(
          projectId: 'my-team-project',
          projects: projects,
          runner: FakeOrchestrator(projects),
          ports: FakePortProbe(),
          runtime: FakeRuntimeQuery(),
          webPage: (port) async => port == 5173,
          openUrl: (url) async => opened.add(url),
        ),
      );
      expect(find.text('열기'), findsNothing, reason: '켜기 전');
      await tester.tap(tip('전체 실행'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('열기'));
      expect(opened, [Uri.parse('http://localhost:5173')]);
    });

    testWidgets('포트 주인이 내 다른 항목이면 그 항목 중지 버튼을 보여 준다 (AT-17)', (tester) async {
      final runner = _PortBusyOrchestrator(projects);
      await pumpScreen(
        tester,
        dashboard(
          runner,
          ports: FakePortProbe(inUse: [const PortInUse(5173, pid: 4321, processName: 'node')]),
          runtime: FakeRuntimeQuery(owned: [(port: 5173, pid: 4321, item: _shopWeb)]),
        ),
      );
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('flow-web')), matching: find.byTooltip('시작')));
      await tester.pumpAndSettle();
      expect(find.text('포트 사용 중'), findsOneWidget);
      expect(find.text('web · 포트 5173 · shop-clone 프로젝트에서 사용 중'), findsOneWidget);
      expect(find.text('그 프로젝트로 이동'), findsOneWidget);

      await tester.tap(find.text('중지하고 web 시작'));
      await tester.pumpAndSettle();
      expect(find.text('다른 프로젝트의 shop-clone / web을 중지할까요?'), findsOneWidget);
      expect(runner.stopped, isEmpty, reason: '확인하기 전에는 멈추지 않는다');
      runner.busyAfterEnd = false;
      await tester.tap(find.widgetWithText(FilledButton, '중지'));
      await tester.pumpAndSettle();
      expect(runner.stopped, [_shopWeb]);
      expect(runner.starts, 2, reason: '주인을 멈추면 바로 시작한다');
      expect(find.text('중지하고 web 시작'), findsNothing);
    });

    testWidgets('외부 프로그램이 포트를 쓰면 확인 창을 거쳐 종료하고 시작한다 (AT-03)', (tester) async {
      final runner = _PortBusyOrchestrator(projects);
      final ports = FakePortProbe(inUse: [const PortInUse(5173, pid: 99, processName: 'java')]);
      await pumpScreen(tester, dashboard(runner, ports: ports));
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('flow-web')), matching: find.byTooltip('시작')));
      await tester.pumpAndSettle();
      expect(find.textContaining('중지하고'), findsNothing);
      expect(find.text('포트 5173 를 다른 프로그램 java (PID 99)이 쓰고 있어요.'), findsOneWidget);

      await tester.tap(find.text('java (PID 99) 종료하고 web 시작'));
      await tester.pumpAndSettle();
      expect(ports.ended, isEmpty, reason: '확인하기 전에는 끄지 않는다');
      runner.busyAfterEnd = false;
      await tester.tap(find.widgetWithText(FilledButton, '종료'));
      await tester.pumpAndSettle();
      expect(ports.ended, [(99, false)]);
      expect(runner.starts, 2, reason: '포트가 비면 바로 시작한다');
      expect(find.text('java (PID 99) 종료하고 web 시작'), findsNothing);
    });

    testWidgets('외부 프로그램의 PID 를 모르면 버튼 없이 이유만 보여 준다', (tester) async {
      final runner = _PortBusyOrchestrator(projects);
      await pumpScreen(tester, dashboard(runner, ports: FakePortProbe(inUse: [const PortInUse(5173)])));
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('flow-web')), matching: find.byTooltip('시작')));
      await tester.pumpAndSettle();
      expect(find.textContaining('종료하고'), findsNothing);
      expect(find.text('포트 5173 를 shop-clone / web 항목이 쓰고 있어요.'), findsOneWidget);
    });

    testWidgets('없는 프로젝트면 안내만 보여 준다', (tester) async {
      await pumpScreen(tester, dashboard(FakeOrchestrator(projects), id: 'nope'));
      expect(find.text('목록에 없는 프로젝트예요: nope'), findsOneWidget);
    });
  });

  group('항목 로그', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('popoling_detail_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    testWidgets('로그 파일을 보여 주고 stderr 만 골라 볼 수 있다', (tester) async {
      final projects = FakeProjectRepository.withSamples();
      final logs = LogStore(() async => tmp);
      final web = (await tester.runAsync(() => projects.getProject('my-team-project')))!.config!.services.firstWhere((s) => s.id == 'web');
      await tester.runAsync(() async {
        final f = await logs.fileOf(_web);
        await f.parent.create(recursive: true);
        await f.writeAsString('--- 시작 2026-11-19T10:00:00.000 ---\n'
            '2026-11-19T10:00:01.000 out | VITE ready\n'
            '2026-11-19T10:00:02.000 err | warning: pw=****\n');
      });
      await tester.runAsync(() async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: ItemLogView(item: _web, service: web, runner: FakeOrchestrator(projects), logs: logs, launcher: FakeItemLauncher(projects)),
          ),
        ));
        await Future<void>.delayed(const Duration(milliseconds: 300)); // 파일 읽기
      });
      addTearDown(tester.view.reset);
      await tester.pump();
      expect(find.textContaining('web 로그', findRichText: true), findsOneWidget);
      expect(find.textContaining('VITE ready', findRichText: true), findsOneWidget);
      expect(find.textContaining('warning: pw=****', findRichText: true), findsOneWidget);

      await tester.tap(find.text('stderr'));
      await tester.pump();
      expect(find.textContaining('VITE ready', findRichText: true), findsNothing);
      expect(find.textContaining('warning: pw=****', findRichText: true), findsOneWidget);
      await tester.pumpWidget(const SizedBox()); // 1초 타이머를 멈춘다
    });
  });
}
