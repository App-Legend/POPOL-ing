import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import 'catalog_view.dart';
import 'field/field_lineup.dart';
import 'field/field_panel.dart';
import 'home_layout.dart';
import 'pin_icon.dart';
import 'run_info.dart';
import 'stale_check.dart';

/// 2. 개발 홈 — 프로젝트 카탈로그(FR-14). 등록한 프로젝트를 카드로 보여 주고 검색·필터·정렬한다.
///
/// 다른 화면으로는 경로 이름으로만 넘어간다: [열기]·[원인 보기] `/dashboard`(`arguments` 로 프로젝트 ID),
/// [프로젝트 추가] `/add-project`. 목업 v2 개발 홈.
/// 카드의 [전체 실행]·[전체 종료]는 [runner] 에 맡기고, 실패하면 카드에 한 줄로 남긴다.
class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key, required this.projects, required this.runs, required this.runner, this.runFlow, this.env, this.qa, this.layout, this.setup, this.clock});

  final ProjectRepository projects;
  final RunInfoSource runs;
  final Orchestrator runner;

  /// 프로젝트 화면과 같은 [전체 실행] 앞단(명령 확인 → 실행). 없으면 [runner] 를 바로 부른다.
  final RunFlow? runFlow;

  /// 오래된 카드의 [실행 점검](FR-17)에 쓴다. 둘 중 하나라도 없으면 그 카드도 [전체 실행]만 보인다.
  final EnvChecker? env;
  final QaRunner? qa;

  /// 홈 묶음·고정(FR-14). 없으면 카드에 핀·묶음 버튼이 없고 한 목록으로 보인다.
  final HomeLayoutStore? layout;

  /// 실행 항목이 없는 카드에 등록 분석 상태를 끼울 자리(FR-23). 없으면 "실행 방법 없음" 그대로.
  final ProjectSetupPanels? setup;

  /// 지금 시각. 테스트에서 고정한다.
  final DateTime Function()? clock;

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  List<Project>? _projects;
  Map<String, RunInfo> _runs = const {};
  Object? _error;
  late StreamSubscription<List<Project>> _projectSub;
  late final StreamSubscription<Map<String, RunInfo>> _runSub;

  var _query = '';
  var _filter = CatalogFilter.all;
  var _sort = CatalogSort.recent;

  /// true 면 카드를 한 줄에 하나씩 세로로 나열한다. 화면 상태에만 두므로 다시 열면 카드 보기로 돌아온다.
  var _listView = false;

  /// 전체 실행·종료를 기다리는 프로젝트 ID → 종료 중인지.
  final Map<String, bool> _busy = {};

  /// [시작 취소]를 누른 프로젝트 ID. 실행이 끝나면 지운다.
  final Set<String> _cancelRequested = {};

  /// 마지막 전체 실행·종료에서 생긴 문제(프로젝트 ID → 한 줄). 그 카드에서 다시 누르면 지운다.
  final Map<String, String> _problems = {};

  /// [실행 점검] 중인 프로젝트 ID.
  final Set<String> _checking = {};

  /// 요청 자체가 예외로 끝난 프로젝트. 원인 볼 실행 결과가 없으니 다시 실행할 수 있게 둔다.
  final Set<String> _requestFailed = {};

  /// 사용자가 끌어서 정한 운동장 폭. [CatalogScreen.layout] 에 저장한다.
  double? _fieldWidth;

  /// 프로젝트 ID → 묶음·고정. [CatalogScreen.layout] 에서 읽는다.
  Map<String, HomePlacement> _placements = const {};

  final _searchFocus = FocusNode(debugLabel: 'catalog-search');

  @override
  void initState() {
    super.initState();
    widget.layout?.fieldWidth().then((w) {
      if (mounted && w != null) setState(() => _fieldWidth = w);
    });
    widget.layout?.load().then((p) {
      if (mounted) setState(() => _placements = p);
    });
    _watchProjects();
    // 실행 정보를 못 받으면 이전 값(처음엔 "실행 기록 없음")을 그대로 둔다.
    _runSub = widget.runs.watchRunInfo().listen((runs) => setState(() => _runs = runs), onError: (Object _) {});
  }

  /// 프로젝트 목록을 구독한다. 읽기에 실패하면 [다시 불러오기]가 다시 부른다(#56).
  void _watchProjects() {
    _projectSub = widget.projects.watchProjects().listen(
      (projects) => setState(() {
        _projects = projects;
        _error = null;
      }),
      onError: (Object e) => setState(() => _error = e),
    );
  }

  void _reloadProjects() {
    unawaited(_projectSub.cancel()); // 끝난 구독이라 기다리지 않는다
    setState(() => _error = null);
    _watchProjects();
  }

  @override
  void dispose() {
    _projectSub.cancel();
    _runSub.cancel();
    _searchFocus.dispose();
    super.dispose();
  }

  void _open(String route, [Object? arguments]) => Navigator.pushNamed(context, route, arguments: arguments);

  void _addProject() => _open('/add-project');

  /// 전체 실행([stop] 이 false) 또는 전체 종료. 카드 상태는 실행 정보 스트림으로 따로 바뀐다.
  Future<void> _runAll(Project p, {required bool stop}) async {
    setState(() {
      _busy[p.id] = stop;
      _problems.remove(p.id);
      _requestFailed.remove(p.id);
    });
    String? problem;
    var cancelled = false; // 명령 확인 [취소] 또는 켜는 중 [전체 종료]
    try {
      final summary = stop
          ? await widget.runner.stopAll(p.id)
          : await (widget.runFlow?.runAll(context, p.id) ?? widget.runner.runAll(p.id));
      cancelled = summary == null || _cancelRequested.remove(p.id);
      if (!cancelled) problem = runProblemText(summary, stopping: stop);
    } catch (e) {
      final what = stop ? '멈추지' : '실행하지';
      problem = e is PopolingException ? '$what 못했어요. ${e.message}' : '$what 못했어요.';
      _requestFailed.add(p.id);
    }
    if (!mounted) return;
    setState(() {
      _busy.remove(p.id);
      if (problem != null) _problems[p.id] = problem;
    });
    if (cancelled) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('${p.name}: 시작을 취소했어요.')));
    } else if (problem == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('${p.name}: ${stop ? '모두 멈췄어요.' : '모두 실행됐어요.'}')));
    }
  }

  /// 켜는 중에 누른 [전체 종료]: 이미 켠 항목까지 모두 멈추고 시작을 끝낸다. 시작 쪽 요청은 취소로 알린다.
  Future<void> _stopWhileStarting(Project p) async {
    _cancelRequested.add(p.id);
    try {
      await widget.runner.stopAll(p.id);
    } catch (e) {
      _cancelRequested.remove(p.id);
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('${p.name}: ${e is PopolingException ? '멈추지 못했어요. ${e.message}' : '멈추지 못했어요.'}')));
    }
  }

  /// 오래된 프로젝트 [실행 점검]: 환경 점검 → 전체 실행 → 헬스체크. 통과하면 알림, 아니면 카드에 한 줄.
  Future<void> _staleCheck(Project p) async {
    setState(() {
      _checking.add(p.id);
      _problems.remove(p.id);
      _requestFailed.remove(p.id);
    });
    StaleCheckResult result;
    try {
      result = await runStaleCheck(p, env: widget.env!, runner: widget.runner, qa: widget.qa!);
    } catch (e) {
      result = (ok: false, message: e is PopolingException ? '실행 점검을 끝내지 못했어요. ${e.message}' : '실행 점검을 끝내지 못했어요.');
      _requestFailed.add(p.id);
    }
    if (!mounted) return;
    setState(() {
      _checking.remove(p.id);
      if (!result.ok) _problems[p.id] = result.message;
    });
    if (result.ok) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('${p.name}: ${result.message}')));
  }

  @override
  Widget build(BuildContext context) {
    final projects = _projects;
    final now = (widget.clock ?? DateTime.now)();
    // 검색 단축키 Ctrl K(macOS Cmd K). OS 를 가리지 않고 둘 다 받는다(화면에 OS 분기를 두지 않으려고).
    // 새로고침 Ctrl R(macOS Cmd R)·F5: 터미널 등에서 켠 항목을 다시 찾는다. 결과는 실행 정보 갱신으로 카드에 온다.
    // 확인 창이 떠 있으면 포커스가 창에 있어 동작하지 않는다(AT-36).
    void refresh() {
      if (widget.runner case final OutsideRunCheck check) unawaited(check.recheckOutside());
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): refresh,
        const SingleActivator(LogicalKeyboardKey.keyR, meta: true): refresh,
        const SingleActivator(LogicalKeyboardKey.f5): refresh,
      },
      // 화면(왼쪽 메뉴 포함) 폭이 이보다 좁으면 운동장을 접는다. 펼친 채면 목록 칸이 카드 한 장보다 좁아진다.
      child: Focus(autofocus: true, child: LayoutBuilder(builder: (context, box) => _page(projects, now, narrow: box.maxWidth < _fieldNarrowBelow))),
    );
  }

  static const _fieldNarrowBelow = 1100.0;

  Widget _page(List<Project>? projects, DateTime now, {required bool narrow}) {
    return AppPage(
      crumbs: const [('내 프로젝트', null)],
      side: projects == null || projects.isEmpty ? null : _field(projects, now, narrow),
      children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
              Text(projects == null ? '내 프로젝트' : '내 프로젝트  ${projects.length}', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
            ]),
          ),
          if (projects != null && projects.isNotEmpty) Btn('프로젝트 추가', primary: true, icon: Icons.add, onPressed: _addProject),
        ]),
        if (_error != null)
          _errorNotice(_error!)
        else if (projects == null)
          const Padding(padding: EdgeInsets.symmetric(vertical: 48), child: Loading('프로젝트를 불러오는 중이에요…', 36, true))
        else if (projects.isEmpty)
          _noProjects()
        else
          ..._catalog(projects, now),
      ],
    );
  }

  /// 오른쪽 운동장(낮 경기장): 레인 4개(실패·실행 중)·출발 대기·벤치(오래된 프로젝트). 선수나 이름표를 누르면 그 프로젝트를 연다.
  Widget _field(List<Project> projects, DateTime now, bool narrow) =>
      FieldPanel(
        lineup: fieldLineup([for (final p in projects) CatalogEntry(p, _runs[p.id] ?? RunInfo.none)], now),
        narrow: narrow,
        onOpen: (id) => _open('/dashboard', id),
        width: _fieldWidth ?? FieldPanel.defaultWidth,
        onWidthChanged: (w) {
          _fieldWidth = w;
          widget.layout?.setFieldWidth(w);
        },
      );

  List<Widget> _catalog(List<Project> projects, DateTime now) {
    final entries = [for (final p in projects) CatalogEntry(p, _runs[p.id] ?? RunInfo.none)];
    final visible = visibleEntries(entries, query: _query, filter: _filter, sort: _sort, now: now);
    // 기술 스택 칩은 두지 않는다. 기술 이름은 검색 칸으로 찾는다(홈을 팀·개인·회사 섹션으로 보는 게 먼저라서).
    final filters = [CatalogFilter.all, CatalogFilter.running, CatalogFilter.stale];
    final searchField = SizedBox(
              height: 38,
              child: TextField(
                key: const Key('catalog-search'),
                focusNode: _searchFocus,
                onChanged: (v) => setState(() => _query = v),
                style: const TextStyle(fontSize: 13.5),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search, size: 16, color: C.muted),
                  isDense: true,
                  filled: true,
                  fillColor: C.surface,
                  contentPadding: EdgeInsets.symmetric(vertical: 10),
                  enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: C.borderStrong), borderRadius: BorderRadius.all(Radius.circular(8))),
                  focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: C.primary), borderRadius: BorderRadius.all(Radius.circular(8))),
                ),
              ),
            );
    final chips = [for (final f in filters) _filterChip(f)];
    final sort = Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
          Container(
            height: 38,
            padding: const EdgeInsets.only(left: 12, right: 6),
            decoration: BoxDecoration(color: C.surface, border: Border.all(color: C.borderStrong), borderRadius: BorderRadius.circular(8)),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<CatalogSort>(
                key: const Key('catalog-sort'),
                value: _sort,
                style: const TextStyle(fontFamily: bodyFont, fontSize: 13.5, color: C.text),
                icon: const Icon(Icons.expand_more, size: 18),
                items: [for (final s in CatalogSort.values) DropdownMenuItem(value: s, child: Text(s.label))],
                onChanged: (v) => setState(() => _sort = v!),
              ),
            ),
          ),
          _viewToggle(),
        ]);
    return [
      // 정렬은 늘 필터 칩과 같은 줄에 둔다(#226). 자리가 모자라면 검색칸이 먼저 줄고(최소 110), 그래도 모자라면 칩이 줄바꿈된다.
      // 넓을 때는 정렬이 오른쪽 끝에 붙는다.
      LayoutBuilder(
        // 760: 검색칸 최소 110 + 칩 3개 + 정렬 줄(약 405) + 간격이 한 줄에 들어가는 폭. 그보다 좁은데 한 줄로 두면 정렬이 밀려 '프로젝트 추가' 오른쪽 끝과 어긋난다.
        builder: (context, box) => box.maxWidth < 760
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
                searchField,
                // 칩과 정렬은 같은 줄. 칩이 길어 모자라면 칩이 줄바꿈된다.
                Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
                  Expanded(child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: chips)),
                  sort,
                ]),
              ])
            // Flexible 과 Spacer 를 한 줄에 두면 남는 폭을 반씩 나눠 가져 정렬이 오른쪽 끝에 못 붙는다. 왼쪽 묶음을 Expanded 로 감싼다.
            : Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
                Expanded(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
                    Flexible(child: ConstrainedBox(constraints: const BoxConstraints(minWidth: 110, maxWidth: 230), child: searchField)),
                    ...chips,
                  ]),
                ),
                sort,
              ]),
      ),
      if (visible.isEmpty)
        _emptyResult()
      else
        ..._sections(visible, now),
    ];
  }

  /// 고정 → 팀 → 개인 → 회사 → 묶음 없음 순으로 나눈다(FR-14). 빈 섹션은 숨긴다.
  /// 고정한 카드는 자기 묶음에도 보인다(AT-35). 묶음이 없으면 고정에만.
  List<Widget> _sections(List<CatalogEntry> visible, DateTime now) {
    HomePlacement placed(CatalogEntry e) => _placements[e.project.id] ?? HomePlacement.none;
    // 목록 보기: 한 줄에 카드 하나. 격자처럼 높이를 맞추지 않고 내용만큼만 높인다.
    Widget list(List<CatalogEntry> entries) => Column(spacing: 12, children: [for (final e in entries) _card(e, now, list: true)]);
    // 묶음·고정 저장소가 없으면(정리할 수 없으면) 한 목록. 있으면 정하지 않은 프로젝트도 '묶음 없음' 섹션으로 나눠 보인다.
    if (widget.layout == null) {
      return [_listView ? list(visible) : AutoGrid(minItemWidth: 240, gap: 12, children: [for (final e in visible) _card(e, now)])];
    }
    // 카드가 적은 묶음도 다른 묶음과 카드 폭이 같게, 한 줄에 들어갈 칸 수만큼 빈 칸을 채운다
    // (AutoGrid 는 칸 수를 카드 수로 줄여서, 고정 카드 하나가 한 줄을 다 차지했다).
    Widget grid(List<CatalogEntry> entries) => LayoutBuilder(builder: (context, box) {
          final fit = ((box.maxWidth + 12) / (240 + 12)).floor();
          return AutoGrid(minItemWidth: 240, gap: 12, children: [
            for (final e in entries) _card(e, now),
            for (var i = entries.length; i < fit; i++) const SizedBox.shrink(),
          ]);
        });
    final sections = <(String, List<CatalogEntry>)>[
      ('고정', [for (final e in visible) if (placed(e).pinned) e]),
      for (final g in HomeGroup.values) (g.label, [for (final e in visible) if (placed(e).group == g) e]),
      ('묶음 없음', [for (final e in visible) if (placed(e).group == null && !placed(e).pinned) e]),
    ];
    return [
      for (final (title, entries) in sections)
        if (entries.isNotEmpty) ...[
          Row(spacing: 6, children: [
            Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: C.text2)),
            Text('${entries.length}', style: const TextStyle(fontSize: 13, color: C.muted)),
          ]),
          _listView ? list(entries) : grid(entries),
        ],
    ];
  }

  Future<void> _place(String projectId, Future<void> Function(HomeLayoutStore) change) async {
    final layout = widget.layout!;
    await change(layout);
    final next = await layout.load();
    if (mounted) setState(() => _placements = next);
  }

  /// 카드 머리의 핀·묶음 버튼.
  List<Widget> _placementButtons(Project p) {
    final placed = _placements[p.id] ?? HomePlacement.none;
    return [
      SizedBox(
        width: 26,
        height: 26,
        child: IconButton(
          padding: EdgeInsets.zero,
          tooltip: placed.pinned ? '고정 풀기' : '고정하기',
          onPressed: () => _place(p.id, (l) => l.setPinned(p.id, !placed.pinned)),
          // 색 없는 선 핀(#302). 글꼴 핀은 Windows 에서 글자로 그려져 직접 그린다. 상태는 선 굵기·툴팁·읽어 주는 이름·'고정' 묶음 제목으로 알 수 있다.
          icon: PinIcon(pinned: placed.pinned),
        ),
      ),
      SizedBox(
        width: 26,
        height: 26,
        child: PopupMenuButton<int>(
          padding: EdgeInsets.zero,
          tooltip: '묶음 정하기',
          icon: const Icon(Icons.more_horiz, size: 16, color: C.muted),
          // 0~2 는 HomeGroup 순서, 3 은 묶음 없음(null 값은 고르지 않은 것으로 취급돼서 번호로 고른다).
          onSelected: (i) => _place(p.id, (l) => l.setGroup(p.id, i < HomeGroup.values.length ? HomeGroup.values[i] : null)),
          itemBuilder: (_) => [
            for (final (i, g) in HomeGroup.values.indexed) CheckedPopupMenuItem(value: i, checked: placed.group == g, child: Text(g.label)),
            CheckedPopupMenuItem(value: HomeGroup.values.length, checked: placed.group == null, child: const Text('묶음 없음')),
          ],
        ),
      ),
    ];
  }

  /// 카드(격자) 보기와 목록 보기를 바꾼다. 검색·필터·정렬은 두 보기가 같이 쓴다.
  Widget _viewToggle() => Container(
        height: 38,
        decoration: BoxDecoration(color: C.surface, border: Border.all(color: C.borderStrong), borderRadius: BorderRadius.circular(8)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final (list, icon, tooltip) in [(false, _listView ? Icons.grid_view_outlined : Icons.grid_view, '카드로 보기'), (true, _listView ? Icons.view_agenda : Icons.view_agenda_outlined, '목록으로 보기')])
            SizedBox(
              width: 38,
              height: 38,
              child: IconButton(
                key: Key(list ? 'catalog-view-list' : 'catalog-view-grid'),
                tooltip: tooltip,
                padding: EdgeInsets.zero,
                onPressed: () => setState(() => _listView = list),
                icon: Icon(icon, size: 18, color: _listView == list ? C.primary : C.muted),
              ),
            ),
        ]),
      );

  /// 목업 v2 필터 칩: 고르면 연한 파랑.
  Widget _filterChip(CatalogFilter f) {
    final on = _filter == f;
    return ChoiceChip(
      label: Text(f.label),
      selected: on,
      showCheckmark: false,
      backgroundColor: C.surface,
      selectedColor: const Color(0xFFECF1FF),
      labelStyle: TextStyle(fontFamily: bodyFont, color: on ? const Color(0xFF1F44C4) : C.text, fontSize: 13.5, fontWeight: on ? FontWeight.w600 : FontWeight.w400),
      labelPadding: const EdgeInsets.symmetric(horizontal: 6),
      shape: StadiumBorder(side: BorderSide(color: on ? const Color(0xFFD9E2FF) : C.border)),
      onSelected: (_) => setState(() => _filter = f),
    );
  }

  /// 보이는 프로젝트가 없을 때. 검색어 없이 [오래됨]·[실행 중]만 눌렀으면 그 이유를 마스코트와 함께 한 줄로 알린다.
  Widget _emptyResult() {
    final (MascotPose, String)? why = _query.trim().isNotEmpty
        ? null
        : _filter == CatalogFilter.stale
            ? (MascotPose.running, '90일 넘게 실행하지 않은 프로젝트가 없어요')
            : _filter == CatalogFilter.running
                ? (MascotPose.resting, '지금 실행 중인 프로젝트가 없어요')
                : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Center(
        child: why == null
            ? const Text('조건에 맞는 프로젝트가 없어요. 검색어나 필터를 바꿔 보세요.', style: TextStyle(fontSize: 14, color: C.muted))
            : Column(spacing: 12, children: [
                Mascot(why.$1, size: 80, plain: true),
                Text(why.$2, style: const TextStyle(fontSize: 15, color: C.text2)),
              ]),
      ),
    );
  }

  Widget _noProjects() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 64),
        child: Column(spacing: 14, children: [
          const Mascot(MascotPose.empty, size: 96),
          const Text('첫 프로젝트를 등록해 주세요', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const Text('프로젝트 폴더를 고르면 실행 방법(popoling.yaml)을 찾아 불러와요. 없으면 실행 방법을 함께 적어요.',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: C.text2)),
          Btn('프로젝트 폴더 고르기', primary: true, icon: Icons.add, onPressed: _addProject),
          const Text('명령은 처음 실행할 때 목록을 보여 주고 확인받은 뒤에만 실행해요.', style: TextStyle(fontSize: 13, color: C.muted)),
        ]),
      );

  Widget _errorNotice(Object error) => Notice(
        bg: C.bad.$1,
        border: C.bad.$2.withValues(alpha: 0.3),
        icon: Icons.error_outline,
        iconColor: C.bad.$2,
        child: Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(error is PopolingException ? '프로젝트 목록을 읽지 못했어요. ${error.message}' : '프로젝트 목록을 읽지 못했어요.'),
          Btn('다시 불러오기', small: true, onPressed: _reloadProjects),
        ]),
      );

  /// 목록에서 빼기(FR-01). 폴더·설정 파일·실행 기록은 지우지 않는다.
  Future<void> _remove(Project p) async {
    final ok = await showDialog<bool>(
          context: context,
          builder: (c) => Dialog(
            child: DialogBody('${p.name}을 목록에서 뺄까요?', maxWidth: 520, [
              const Text('포폴링 목록에서만 빠져요. 폴더·설정 파일·실행 기록은 지우지 않아요.',
                  style: TextStyle(fontSize: 14, color: C.text2, height: 1.6)),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: C.headBg, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(8)),
                child: SelectableText(p.folderPath, style: mono.copyWith(fontSize: 12.5, color: C.text)),
              ),
              const Text('다시 넣고 싶으면 [프로젝트 추가]에서 같은 폴더를 고르면 돼요.', style: TextStyle(fontSize: 13, color: C.muted)),
              Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
                OutlinedButton(autofocus: true, onPressed: () => closeDialog(c, false), child: const Text('취소')),
                FilledButton(onPressed: () => closeDialog(c, true), child: const Text('목록에서 빼기')),
              ]),
            ]),
          ),
        ) ??
        false;
    if (!ok) return;
    try {
      await widget.projects.removeProject(p.id);
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e is PopolingException ? e.message : '목록에서 빼지 못했어요.')));
    }
  }

  Widget _card(CatalogEntry e, DateTime now, {bool list = false}) {
    final p = e.project;
    final label = cardStateLabel(e, now);
    final hasServices = p.config?.services.isNotEmpty ?? false;
    final succeeded = e.run.lastSucceeded;
    // 설정 파일을 읽지 못했으면 실행 방법이 없는 게 아니라 고칠 곳이 있는 것이다.
    // 명령을 아직 확인하지 않은 것(#34)은 고칠 곳이 아니라 확인할 것이라 따로 센다. 진짜 설정 오류가 먼저다.
    final issues = p.configIssues.where((i) => !i.isUnconfirmedCommands).length;
    final needsConfirm = issues == 0 && !e.isRunning && p.configIssues.any((i) => i.isUnconfirmedCommands);
    // 실행 항목이 없으면 등록 분석(FR-23) 상태를 끼운다. 카드 자리는 버튼 없는 전용 위젯이 있으면 그것을 쓴다.
    final panels = widget.setup;
    final setup = !hasServices && issues == 0 && !needsConfirm ? (panels?.cardSetup ?? panels?.setup) : null;
    final chip = issues > 0
        ? const StatusChip('설정 오류', C.bad)
        : needsConfirm
        ? const StatusChip('명령 확인 필요', C.warn)
        : !hasServices
        ? const StatusChip('실행 방법 없음', C.idle)
        // 지금 항목 상태를 알면 프로젝트 화면 머리의 칩과 같은 글·색을 쓴다(일부 실패 · 3/5, 시작 중, 확인 필요 ...). 중지는 아래 오래됨·기록 없음 구분을 따른다.
        : e.run.states.isNotEmpty && projectSummary(e.run.states).label != '중지'
        ? StatusChip(projectSummary(e.run.states).label, projectSummary(e.run.states).tone, loading: e.run.states.any(isStarting))
        : switch (cardStateOf(e, now)) {
            CardState.running => StatusChip(label, C.ok),
            CardState.stale => Tooltip(message: '90일 넘게 실행하지 않았어요.', child: StatusChip(label, (const Color(0xFFF4EDE9), const Color(0xFF7A4A3A)))),
            CardState.stopped => StatusChip(label, C.idle), // 마지막 실행이 실패였어도 지금 멈춰 있으면 프로젝트 화면처럼 `중지`. 실패는 아래 `마지막 실행 · 실패`로 보인다
            CardState.never => StatusChip(label, C.idle),
          };
    final last = lastRunText(e.run, now);
    final problem = _problems[p.id];
    const small = TextStyle(fontSize: 13.5, color: C.text2);

    // 카드 이름·상태 칩. 카드가 좁으면 상태 칩을 이름 아래 줄로 내린다.
    // Wrap 은 자식 폭을 자기 폭까지로 제한해 긴 이름은 말줄임된다. (카드 높이를 맞추는 IntrinsicHeight 안이라 LayoutBuilder 는 못 쓴다.)
    final nameChip = Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      if (setup == null) _waitChip(p) ?? chip,
    ]);

    // 핀·묶음·목록에서 빼기. 격자 보기에서는 이름 옆에, 목록 보기에서는 카드 오른쪽 맨 위에 놓는다.
    final controls = [
      if (widget.layout != null) ..._placementButtons(p),
      SizedBox(
        width: 26,
        height: 26,
        child: IconButton(
          padding: EdgeInsets.zero,
          tooltip: '목록에서 빼기',
          onPressed: () => _remove(p),
          icon: const Icon(Icons.close, size: 15, color: C.muted),
        ),
      ),
    ];

    // 카드 머리(격자 보기): 이름·상태 칩 옆에 핀·묶음·빼기
    final head = Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 10, children: [
      Expanded(child: nameChip),
      ...controls,
    ]);

    // 카드 본문: 설명(30자까지)·기술 스택·안내
    final body = Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
      Text(cardSummary(p.about.summary), style: small),
      if (problem != null) Text(problem, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: C.bad.$2)),
      if (p.about.stack.isNotEmpty) Wrap(spacing: 6, runSpacing: 6, children: [for (final s in p.about.stack) Tag(s)]),
      if (issues > 0)
        Text('설정 파일에 고칠 곳이 $issues개 있어요. [열기]를 눌러 설정 탭에서 확인해 주세요.', style: TextStyle(fontSize: 13.5, color: C.bad.$2))
      else if (needsConfirm)
        Text('처음 실행하기 전에 실행할 명령을 확인해 주세요. [명령 확인]을 누르면 프로젝트 화면이 열려요.', style: TextStyle(fontSize: 13.5, color: C.warn.$2))
      else if (setup != null)
        setup(context, p)
      else if (!hasServices)
        const Text('실행 항목이 아직 없어요', style: small)
      else if (last != null)
        Text.rich(TextSpan(style: small, children: [
          TextSpan(text: succeeded == null ? last : '$last · '),
          if (succeeded != null) TextSpan(text: succeeded ? '성공' : '실패', style: TextStyle(color: succeeded ? C.ok.$2 : C.bad.$2)),
        ])),
    ]);

    // 카드 아래 동작: [열기]·[전체 실행] 등
    final actions = Row(spacing: 8, children: [
      Expanded(child: Btn('열기', primary: e.isRunning, onPressed: () => _open('/dashboard', p.id))),
      if (needsConfirm)
        Expanded(child: Btn('명령 확인', onPressed: () => _open('/dashboard', p.id)))
      else if (hasServices)
        Expanded(
          child: !e.isRunning && _busy[p.id] == null && !_requestFailed.contains(p.id) && (problem != null || succeeded == false)
              ? Btn('원인 보기', onPressed: () => _open('/dashboard', p.id))
              : _runButton(p, running: e.isRunning, stale: cardStateOf(e, now) == CardState.stale),
        ),
    ]);

    // 목록 보기: 이름·설명·기술 스택은 왼쪽, 핀·묶음·빼기는 오른쪽 맨 위, 동작은 그 바로 아래에 놓는다.
    final content = list
        ? Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 16, children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [nameChip, body])),
            Column(crossAxisAlignment: CrossAxisAlignment.end, spacing: 12, children: [
              Row(mainAxisSize: MainAxisSize.min, children: controls),
              SizedBox(width: 260, child: actions),
            ]),
          ])
        : Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
            head,
            body,
            const Spacer(),
            const SizedBox(height: 4),
            actions,
          ]);

    // 카드 어디를 눌러도 [열기]와 같다. 안쪽 버튼은 자기 동작이 먼저다
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _open('/dashboard', p.id),
      child: Container(
      key: ValueKey('catalog-card-${p.id}'),
      padding: EdgeInsets.all(e.isRunning ? 15.5 : 16),
      decoration: BoxDecoration(
        color: C.surface,
        border: Border.all(color: e.isRunning ? C.primary : C.border, width: e.isRunning ? 1.5 : 1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: content,
    )));
  }

  /// 전체 실행·종료·점검을 기다리는 동안 카드에서 상세 화면 없이도 진행 중인 걸 알린다. 기다리지 않으면 null.
  StatusChip? _waitChip(Project p) {
    if (_checking.contains(p.id)) return const StatusChip('점검하는 중…', C.warn, loading: true);
    return switch (_busy[p.id]) {
      true => const StatusChip('멈추는 중…', C.warn, loading: true),
      false => const StatusChip('시작하는 중…', C.warn, loading: true),
      null => null,
    };
  }

  /// 떠 있으면 [전체 종료], 오래됐으면 [실행 점검], 아니면 [전체 실행]. 기다리는 동안은 눌리지 않는다.
  Widget _runButton(Project p, {required bool running, required bool stale}) {
    if (_checking.contains(p.id)) return const Btn('점검하는 중…', onPressed: null);
    final canCheck = widget.env != null && widget.qa != null;
    return switch (_busy[p.id]) {
      true => const Btn('멈추는 중…', onPressed: null),
      false => Btn('전체 종료', onPressed: () => _stopWhileStarting(p)),
      null when running => Btn('전체 종료', onPressed: () => _runAll(p, stop: true)),
      null when stale && canCheck => Btn('실행 점검', onPressed: () => _staleCheck(p)),
      null => Btn('전체 실행', onPressed: () => _runAll(p, stop: false)),
    };
  }
}
