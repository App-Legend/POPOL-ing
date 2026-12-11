import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import 'architecture.dart';
import 'pipeline_list.dart';

/// 프로젝트 화면의 `구조` 탭(FR-24, AT-43). 등록 분석 결과와 `popoling.yaml` 로 구조도를 그린다.
///
/// 분석 결과가 있으면 그것과 popoling.yaml 만으로 그리고, AI 는 [AI로 더 파악하기]를 누를 때만 부른다.
/// 분석 결과가 없으면 등록할 때와 같은 규칙 분석(AI 없음)을 그 자리에서 돌린다([setup]).
/// 분석이 새로 저장되거나 설정·실행 상태가 바뀌면 다시 그린다.
class ArchitectureTab extends StatefulWidget {
  const ArchitectureTab({super.key, required this.projectId, required this.projects, required this.analyses, required this.runner, this.setup});

  final String projectId;
  final ProjectRepository projects;

  /// 아직 붙지 않았으면 null. 그때는 "아직 구조를 파악하지 않았어요" 로 보인다.
  final ProjectAnalysisStore? analyses;
  final Orchestrator runner;

  /// 등록 분석 위젯 자리(`project/` 가 채움). 없으면 분석이 없을 때 "아직 구조를 파악하지 않았어요"와 [다시 분석]만 보인다.
  final ProjectSetupPanels? setup;

  @override
  State<ArchitectureTab> createState() => _ArchitectureTabState();
}

class _ArchitectureTabState extends State<ArchitectureTab> {
  bool _loading = true;
  Object? _error;
  ProjectAnalysis? _analysis;
  ProjectConfig? _config;
  Project? _project;
  bool _aiBusy = false;
  String? _selected;
  final _subs = <StreamSubscription<Object?>>[];

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.analyses case final store?) {
      _subs.add(store.changes.where((id) => id == widget.projectId).listen((_) => _load()));
    }
    _subs.add(widget.projects.watchProjects().listen((list) {
      for (final p in list) {
        if (p.id == widget.projectId && p.config != _config) setState(() => _config = p.config);
      }
    }));
    _subs.add(widget.runner.events.listen((e) {
      if (e is ItemStateChanged && e.item.projectId == widget.projectId && mounted) setState(() {});
    }));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final project = await widget.projects.getProject(widget.projectId);
      final analysis = await widget.analyses?.get(widget.projectId);
      if (!mounted) return;
      setState(() {
        _project = project;
        _config = project.config;
        _analysis = analysis;
        _error = null;
        _loading = false;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  void _reload() {
    setState(() => _loading = true);
    _load();
  }

  /// [AI로 더 파악하기]: 설정 탭의 같은 버튼과 같은 길(확인 창 → AI-01 → 저장). 기다리는 동안 캐릭터와 글자로 알린다.
  Future<void> _ai() async {
    final aiMore = widget.setup?.aiMore;
    final project = _project;
    if (aiMore == null || project == null || _aiBusy) return;
    setState(() => _aiBusy = true);
    try {
      await aiMore(context, project);
    } on Object {
      // 확인 창·키 오류는 AI 쪽이 이미 알린다. 그 밖의 뜻밖의 오류도 조용히 끝내지 않는다
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('AI로 더 파악하지 못했어요. 잠시 뒤 다시 해 주세요.')));
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  /// 머리줄 오른쪽의 AI 버튼(AI 를 부르는 버튼은 이름에 AI 와 ✦). 자리가 없거나 프로젝트를 못 읽었으면 null.
  Widget? _aiButton() {
    if (widget.setup?.aiMore == null || _project == null) return null;
    if (_aiBusy) {
      return const Row(
        key: ValueKey('arch-ai-busy'),
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [RunnerLoader(size: 24), Text('AI가 프로젝트를 읽고 있어요…', style: TextStyle(fontSize: 13, color: C.text2))],
      );
    }
    return Btn('AI로 더 파악하기', key: const ValueKey('arch-ai'), icon: Icons.auto_awesome, small: true, onPressed: _ai);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const _Pad(child: Text('구조를 불러오는 중이에요…', style: TextStyle(color: C.muted)));
    if (_error != null) {
      return _Pad(
        child: Notice(
          bg: C.bad.$1,
          border: C.bad.$2.withValues(alpha: 0.3),
          icon: Icons.error_outline,
          iconColor: C.bad.$2,
          trailing: [Btn('다시 불러오기', small: true, onPressed: _reload)],
          child: const Text('구조를 불러오지 못했어요. 다시 불러와 주세요.'),
        ),
      );
    }
    final analysis = _analysis;
    final project = _project;
    if (analysis == null) {
      // 분석이 없으면 등록할 때와 같은 방식으로 그 자리에서 분석한다. 단계(기술 스택 → 구조 → 실행 방법)는 카드와 같은 위젯이 보여 준다.
      if (widget.setup?.setup case final setup? when project != null) {
        return _Pad(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
            const Text('구조를 파악하고 있어요', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const Text('등록할 때와 같은 방식으로 폴더를 읽어요. 내 컴퓨터에서 읽기만 하고 AI는 부르지 않아요.', style: TextStyle(color: C.text2)),
            setup(context, project),
          ]),
        );
      }
      return const _Empty(title: '아직 구조를 파악하지 않았어요', body: '설정 탭에서 [다시 분석]을 누르면 폴더를 읽어 구조를 찾아요.');
    }
    final diagram = buildArchitecture(analysis, _config);
    if (diagram.isEmpty) {
      return _Empty(title: '구조에서 찾은 부분이 없어요', body: '프론트엔드·백엔드·DB를 찾지 못했어요. 설정 탭에서 다시 분석하거나 [AI로 더 파악하기]를 써 보세요.', action: _aiButton());
    }
    final selected = diagram.boxes.where((b) => b.id == _selected).firstOrNull;
    return _Pad(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
          Expanded(
            child: Wrap(spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              const Text('시스템 아키텍처', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              Text('${_date(analysis.analyzedAt)} 분석', style: const TextStyle(fontSize: 13, color: C.muted)),
            ]),
          ),
          ?_aiButton(),
        ]),
        _Diagram(
          diagram: diagram,
          selected: _selected,
          onTap: (id) => setState(() => _selected = _selected == id ? null : id),
          stateOf: (serviceId) => widget.runner.stateOf(ItemRef(projectId: widget.projectId, serviceId: serviceId)),
        ),
        if (selected != null)
          _Detail(
            box: selected,
            diagram: diagram,
            pipelines: [
              if (selected.path case final path?)
                for (final p in analysis.pipelines)
                  if (p.partPaths.any((x) => x == path || x == './$path')) p,
            ],
          ),
        if (analysis.pipelines.isNotEmpty) PipelineList(analysis.pipelines),
      ]),
    );
  }
}

String _date(DateTime t) => '${t.month}월 ${t.day}일 ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class _Pad extends StatelessWidget {
  const _Pad({required this.child});
  final Widget child;

  @override
  // 좌우 여백은 프로젝트 화면(AppPage)이 이미 준다. 여기서 또 주면 구조도 폭이 줄어 상자 이름이 잘린다.
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(bottom: 8), child: child);
}

class _Empty extends StatelessWidget {
  const _Empty({required this.title, required this.body, this.action});
  final String title, body;

  /// 빈 화면에서도 바로 누를 수 있는 버튼(예: [AI로 더 파악하기]).
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final opener = ProjectTabOpener.maybeOf(context);
    return _Pad(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
        Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        Text(body, style: const TextStyle(color: C.text2)),
        if (opener != null || action != null)
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (opener != null) Btn('다시 분석', icon: Icons.refresh, onPressed: () => opener.open('settings')),
            ?action,
          ]),
      ]),
    );
  }
}

/// 상태 라벨. 항목 상태 칩(`stateChip`)을 그대로 쓰고, 항목이 여럿이면 이름을 앞에 붙인다.
StatusChip _chip(ItemState s, String? name) {
  final chip = stateChip(s);
  return name == null ? chip : StatusChip('$name · ${chip.label}', chip.tone, loading: chip.loading);
}

// 구조도 치수. 화면·서버·DB 칸은 [_colMin] 보다 좁아지지 않는다(상자 이름이 잘리지 않게).
// 창 1280px 에서 프로젝트 화면 본문은 약 990px 이라 이 값들로 한 줄에 들어간다.
const _colMin = 168.0;
const _colGap = 28.0;
const _groupPad = 28.0; // 점선 묶음 좌우 여백(14 + 14)
const _outerGap = 32.0;
const _userW = 84.0;
const _cloudW = 176.0;

const _columnTitles = {
  ArchColumn.client: '화면',
  ArchColumn.server: '서버',
  ArchColumn.data: 'DB',
};

/// 사용자 → [내 컴퓨터: 화면 · 서버 · (Docker) DB] → [클라우드] 배치와 그 위에 덧그린 화살표·연결 방식 라벨.
class _Diagram extends StatefulWidget {
  const _Diagram({required this.diagram, required this.selected, required this.onTap, required this.stateOf});
  final ArchDiagram diagram;
  final String? selected;
  final void Function(String id) onTap;
  final ItemState Function(String serviceId) stateOf;

  @override
  State<_Diagram> createState() => _DiagramState();
}

class _DiagramState extends State<_Diagram> {
  final _stackKey = GlobalKey();
  final _keys = <String, GlobalKey>{};
  final _hScroll = ScrollController();
  Map<String, Rect> _rects = const {};

  @override
  void dispose() {
    _hScroll.dispose();
    super.dispose();
  }

  GlobalKey _keyOf(String id) => _keys[id] ??= GlobalKey();

  void _measure() {
    final stack = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (stack == null || !stack.hasSize) return;
    final rects = <String, Rect>{};
    for (final b in widget.diagram.boxes) {
      final box = _keys[b.id]?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      rects[b.id] = box.localToGlobal(Offset.zero, ancestor: stack) & box.size;
    }
    if (!_sameRects(rects, _rects) && mounted) setState(() => _rects = rects);
  }

  static bool _sameRects(Map<String, Rect> a, Map<String, Rect> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  Widget _box(ArchBox b) => _BoxView(
        key: _keyOf(b.id),
        box: b,
        selected: widget.selected == b.id,
        onTap: () => widget.onTap(b.id),
        stateOf: widget.stateOf,
      );

  List<ArchBox> _where(bool Function(ArchBox) test) => widget.diagram.boxes.where(test).toList();

  Widget _column(ArchColumn col, List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [
        Text(_columnTitles[col]!, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: C.muted)),
        if (children.isEmpty) const Text('없음', style: TextStyle(fontSize: 13, color: C.muted)) else ...children,
      ]);

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    final user = _where((b) => b.kind == ArchKind.user).firstOrNull;
    final clients = _where((b) => b.column == ArchColumn.client);
    final servers = _where((b) => b.column == ArchColumn.server);
    final dockerData = _where((b) => b.column == ArchColumn.data && b.place == ArchPlace.docker);
    final localData = _where((b) => b.column == ArchColumn.data && b.place == ArchPlace.local);
    final cloud = _where((b) => b.place == ArchPlace.cloud);

    final local = _Group(
      icon: Icons.computer_outlined,
      label: '내 컴퓨터',
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: _colGap, children: [
        Expanded(flex: _colMin.toInt(), child: _column(ArchColumn.client, [for (final b in clients) _box(b)])),
        Expanded(flex: _colMin.toInt(), child: _column(ArchColumn.server, [for (final b in servers) _box(b)])),
        Expanded(
          // Docker 묶음 안 상자도 다른 칸만큼 넓게: 묶음 여백만큼 칸을 넓힌다
          flex: (_colMin + (dockerData.isEmpty ? 0 : _groupPad)).toInt(),
          child: _column(ArchColumn.data, [
            if (dockerData.isNotEmpty)
              _Group(
                icon: Icons.directions_boat_outlined,
                label: 'Docker Compose',
                tone: C.text2, // 누를 수 없는 묶음이라 파랑(누르는 것)은 쓰지 않는다
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [for (final b in dockerData) _box(b)]),
              ),
            for (final b in localData) _box(b),
          ]),
        ),
      ]),
    );

    final cloudGroup = cloud.isEmpty
        ? null
        : _Group(
            icon: Icons.cloud_outlined,
            label: '클라우드 · 외부 서비스',
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [for (final b in cloud) _box(b)]),
          );

    // 칸이 [_colMin] 보다 좁아지지 않게 필요한 폭을 센다(상자 이름이 잘리지 않게).
    const pad = 40.0; // 구조도 상자 안쪽 여백(좌우 20)
    final userW = user == null ? 0.0 : _userW + _outerGap;
    final localMin = 3 * _colMin + 2 * _colGap + _groupPad + (dockerData.isEmpty ? 0 : _groupPad);
    final cloudW = cloudGroup == null ? 0.0 : _outerGap + _cloudW;

    final routes = _routes(widget.diagram.arrows, _rects);
    final lanes = routes.where((r) => r.lane).length;

    return LayoutBuilder(builder: (context, c) {
      // 오른쪽에 둘 자리가 없으면 클라우드 묶음을 아래로 내린다
      final cloudRight = c.maxWidth >= pad + userW + localMin + cloudW;
      final minWidth = pad + userW + localMin + (cloudRight ? cloudW : 0);
      final scroll = c.maxWidth < minWidth;
      final width = scroll ? minWidth : c.maxWidth;
      final userBox = user == null ? null : SizedBox(width: _userW, child: Padding(padding: const EdgeInsets.only(top: 62), child: _box(user)));
      final body = cloudRight || cloudGroup == null
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: _outerGap, children: [
              ?userBox,
              Expanded(child: local),
              if (cloudGroup != null) SizedBox(width: _cloudW, child: Padding(padding: const EdgeInsets.only(top: 40), child: cloudGroup)),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.end, spacing: 20, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: _outerGap, children: [?userBox, Expanded(child: local)]),
              SizedBox(width: _cloudW + _colMin, child: cloudGroup),
            ]);
      final diagram = Container(
        width: width,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: C.headBg, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(12)),
        child: Stack(key: _stackKey, clipBehavior: Clip.none, children: [
          // 상자 아래로 돌아가는 화살표 자리
          Padding(padding: EdgeInsets.only(bottom: lanes == 0 ? 0 : 40.0 + lanes * 14), child: body),
          Positioned.fill(
            child: IgnorePointer(child: CustomPaint(painter: _ArrowPainter(routes, widget.selected))),
          ),
          for (final r in routes)
            if (r.arrow.label case final text?)
              Positioned(
                left: r.labelAt.dx,
                top: r.labelAt.dy,
                child: FractionalTranslation(
                  translation: Offset(-0.5, r.lane ? -0.5 : -1.15),
                  child: IgnorePointer(child: _ArrowLabel(text, hot: _hot(r.arrow, widget.selected))),
                ),
              ),
        ]),
      );
      if (!scroll) return diagram;
      // 데스크톱은 스크롤 막대가 평소에 숨어 있어 잘린 것처럼 보인다. 막대를 늘 보이고 글로도 알린다.
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
        const Row(spacing: 4, children: [
          Icon(Icons.swap_horiz, size: 16, color: C.muted),
          Text('옆으로 밀어서 더 보기', style: TextStyle(fontSize: 12.5, color: C.muted)),
        ]),
        Scrollbar(
          controller: _hScroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _hScroll,
            scrollDirection: Axis.horizontal,
            child: Padding(padding: const EdgeInsets.only(bottom: 14), child: diagram),
          ),
        ),
      ]);
    });
  }
}

bool _hot(ArchArrow a, String? selected) => selected != null && (a.from == selected || a.to == selected);

/// 화살표 하나의 선과 라벨 자리. [lane] 이면 상자 아래 빈 줄로 돌아간다.
class _Route {
  const _Route(this.arrow, this.path, this.labelAt, {this.lane = false});
  final ArchArrow arrow;
  final Path path;
  final Offset labelAt;
  final bool lane;
}

/// 곧게(곡선으로) 가면 다른 상자를 가로지르는 화살표는 모든 상자 아래 빈 줄로 돌려 보낸다.
List<_Route> _routes(List<ArchArrow> arrows, Map<String, Rect> rects) {
  if (rects.isEmpty) return const [];
  final bottom = rects.values.map((r) => r.bottom).reduce((a, b) => a > b ? a : b);
  var lane = 0;
  final out = <_Route>[];
  for (final a in arrows) {
    final from = rects[a.from], to = rects[a.to];
    if (from == null || to == null) continue;
    final (start, end) = _ends(from, to);
    final sideways = to.left > from.right || to.right < from.left;
    if (!sideways && (to.top > from.bottom || to.bottom < from.top)) {
      // 아래(위)에 있는 상자(예: 아래로 내린 클라우드 묶음): 오른쪽 틈으로 내려가 상자 위(아래) 변으로 들어간다
      final k = lane++;
      final down = to.top > from.bottom;
      final x1 = from.right + 14 + k * 6;
      final y = down ? to.top - 6 - k * 3 : to.bottom + 6 + k * 3; // 묶음 제목 글자와 겹치지 않게 상자에 붙여서
      final tip = Offset(to.center.dx, down ? to.top : to.bottom);
      final start = Offset(from.right, from.center.dy);
      out.add(_Route(
        a,
        Path()
          ..moveTo(start.dx, start.dy)
          ..lineTo(x1, start.dy)
          ..lineTo(x1, y)
          ..lineTo(tip.dx, y)
          ..lineTo(tip.dx, tip.dy),
        Offset(x1, (start.dy + y) / 2),
        lane: true,
      ));
      continue;
    }
    if (!sideways) {
      // 같은 줄: 오른쪽 바깥으로 돌아간다
      final out_ = from.right + 28;
      out.add(_Route(
        a,
        Path()
          ..moveTo(start.dx, start.dy)
          ..cubicTo(out_, start.dy, out_, end.dy, end.dx, end.dy),
        Offset(out_, (start.dy + end.dy) / 2),
      ));
      continue;
    }
    final mid = (start.dx + end.dx) / 2;
    final curve = Path()
      ..moveTo(start.dx, start.dy)
      ..cubicTo(mid, start.dy, mid, end.dy, end.dx, end.dy);
    final others = [
      for (final e in rects.entries)
        if (e.key != a.from && e.key != a.to) e.value.inflate(3),
    ];
    if (!_hits(curve, others)) {
      out.add(_Route(a, curve, Offset(mid, (start.dy + end.dy) / 2)));
      continue;
    }
    final right = to.left > from.right;
    // 묶음 점선(상자 아래 약 30px)보다 아래, 화살표마다 한 칸씩 띄운다
    final k = lane++;
    final y = bottom + 46 + k * 14;
    final x1 = right ? from.right + 14 + k * 6 : from.left - 14 - k * 6;
    final x2 = right ? to.left - 14 - k * 8 : to.right + 14 + k * 8;
    out.add(_Route(
      a,
      Path()
        ..moveTo(start.dx, start.dy)
        ..lineTo(x1, start.dy)
        ..lineTo(x1, y)
        ..lineTo(x2, y)
        ..lineTo(x2, end.dy)
        ..lineTo(end.dx, end.dy),
      Offset((x1 + x2) / 2, y),
      lane: true,
    ));
  }
  return out;
}

/// 곡선이 [rects] 중 하나를 지나는가. 곡선 위 점을 촘촘히 짚어 본다.
bool _hits(Path path, List<Rect> rects) {
  for (final m in path.computeMetrics()) {
    for (var d = 0.0; d <= m.length; d += 6) {
      final p = m.getTangentForOffset(d)?.position;
      if (p != null && rects.any((r) => r.contains(p))) return true;
    }
  }
  return false;
}

/// 화살표 양 끝. 오른쪽으로 가면 오른쪽 변 → 왼쪽 변, 같은 줄이면 오른쪽으로 돌아간다.
(Offset, Offset) _ends(Rect from, Rect to) {
  if (to.left > from.right) return (Offset(from.right, from.center.dy), Offset(to.left, to.center.dy));
  if (to.right < from.left) return (Offset(from.left, from.center.dy), Offset(to.right, to.center.dy));
  return (Offset(from.right, from.center.dy), Offset(to.right, to.center.dy));
}

/// 점선 묶음(내 컴퓨터·Docker·클라우드).
class _Group extends StatelessWidget {
  const _Group({required this.icon, required this.label, required this.child, this.tone = C.muted});
  final IconData icon;
  final String label;
  final Widget child;
  final Color tone;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _DashedBorder(tone.withValues(alpha: 0.7)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
            Row(spacing: 6, children: [
              Icon(icon, size: 15, color: tone),
              Flexible(child: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: tone))),
            ]),
            child,
          ]),
        ),
      );
}

class _DashedBorder extends CustomPainter {
  _DashedBorder(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(12)));
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, d + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) => old.color != color;
}

class _ArrowLabel extends StatelessWidget {
  const _ArrowLabel(this.text, {required this.hot});
  final String text;
  final bool hot;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: C.surface,
          border: Border.all(color: hot ? C.primary : C.border),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(text, style: mono.copyWith(fontSize: 11.5, color: hot ? C.primary : C.text2)),
      );
}

/// 기술 로고. 없으면 이름 앞 글자 배지.
class _Logo extends StatelessWidget {
  const _Logo(this.box);
  final ArchBox box;

  @override
  Widget build(BuildContext context) {
    final logo = box.logo;
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(color: C.headBg, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(8)),
      alignment: Alignment.center,
      child: switch (box.kind) {
        ArchKind.user => const Icon(Icons.person_outline, size: 20, color: C.text2),
        _ when logo != null => Image.asset('assets/tech/$logo.png', package: 'popoling_catalog', width: 22, height: 22, semanticLabel: '${techLogos.entries.firstWhere((e) => e.value == logo).key} 로고'),
        _ => Text(_initials(box), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: C.text2)),
      },
    );
  }
}

String _initials(ArchBox b) {
  final name = b.kind == ArchKind.part ? (b.stack.firstOrNull ?? b.title) : b.title;
  final caps = name.replaceAll(RegExp('[^A-Za-z0-9]'), '');
  if (caps.isEmpty) return name.characters.take(1).toString();
  return caps.length <= 3 && caps.toUpperCase() == caps ? caps : caps.substring(0, 1).toUpperCase();
}

String _subtitle(ArchBox b, ArchDiagram d) => switch (b.kind) {
      ArchKind.user => d.arrows.any((a) => a.from == b.id && a.label == 'HTTP') ? '브라우저' : '앱 실행',
      ArchKind.part => switch (b.column) {
          ArchColumn.client => '화면',
          _ => '서버',
        },
      ArchKind.database => b.place == ArchPlace.docker ? 'DB · Docker' : 'DB',
      ArchKind.external => '외부 서비스',
      ArchKind.deploy => '배포 대상',
    };

class _BoxView extends StatelessWidget {
  const _BoxView({super.key, required this.box, required this.selected, required this.onTap, required this.stateOf});
  final ArchBox box;
  final bool selected;
  final VoidCallback onTap;
  final ItemState Function(String serviceId) stateOf;

  @override
  Widget build(BuildContext context) {
    final diagram = context.findAncestorStateOfType<_DiagramState>()!.widget.diagram;
    final many = box.serviceIds.length > 1;
    final user = box.kind == ArchKind.user;
    // Compose 근거(`db: mysql:8`)에서 이미지만 부제목에 쓴다
    final image = box.evidence.map((e) => e.detail).whereType<String>().where((d) => d.contains(':')).map((d) => composeDbDetail(d).image).firstOrNull;
    return Semantics(
      button: true,
      selected: selected,
      label: '${box.title} 근거 보기',
      child: Material(
        key: ValueKey('arch-box-${box.id}'),
        color: C.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: selected ? C.primary : C.borderStrong, width: selected ? 2 : 1.2),
          borderRadius: BorderRadius.circular(10),
        ),
        child: InkWell(
          onTap: user ? null : onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: user
                ? Column(spacing: 6, children: [
                    _Logo(box),
                    Text(box.title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                    Text(_subtitle(box, diagram), style: const TextStyle(fontSize: 12, color: C.muted)),
                  ])
                : Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
                    Row(spacing: 8, children: [
                      _Logo(box),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(box.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                          Text(
                            box.kind == ArchKind.database && image != null ? 'DB · $image' : _subtitle(box, diagram),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: C.muted),
                          ),
                        ]),
                      ),
                    ]),
                    if (box.stack.isNotEmpty) Wrap(spacing: 6, runSpacing: 6, children: [for (final s in box.stack) Tag(s)]),
                    if (box.badges.isNotEmpty) Wrap(spacing: 6, runSpacing: 6, children: [for (final b in box.badges) PipelineBadge(b)]),
                    if (box.serviceIds.isNotEmpty || box.ports.isNotEmpty)
                      Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                        for (final id in box.serviceIds) _chip(stateOf(id), many ? id : null),
                        for (final p in box.ports) Text(':$p', style: mono.copyWith(fontSize: 12.5, color: C.text2)),
                      ]),
                  ]),
          ),
        ),
      ),
    );
  }
}

class _ArrowPainter extends CustomPainter {
  _ArrowPainter(this.routes, this.selected);
  final List<_Route> routes;
  final String? selected;

  @override
  void paint(Canvas canvas, Size size) {
    // 강조한 화살표를 맨 위에
    for (final r in [...routes.where((r) => !_hot(r.arrow, selected)), ...routes.where((r) => _hot(r.arrow, selected))]) {
      final hot = _hot(r.arrow, selected);
      final paint = Paint()
        ..color = hot ? C.primary : C.muted
        ..strokeWidth = hot ? 2.2 : 1.6
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      if (r.arrow.why == ArrowWhy.deploy) {
        // 배포는 실행 때 부르는 연결(실선)과 구분해 점선으로
        for (final m in r.path.computeMetrics()) {
          for (var d = 0.0; d < m.length; d += 10) {
            canvas.drawPath(m.extractPath(d, d + 6), paint);
          }
        }
      } else {
        canvas.drawPath(r.path, paint);
      }
      _head(canvas, r.path, paint.color);
    }
  }

  void _head(Canvas canvas, Path path, Color color) {
    final metric = path.computeMetrics().lastOrNull;
    if (metric == null) return;
    final tip = metric.getTangentForOffset(metric.length);
    if (tip == null) return;
    final dir = tip.vector / tip.vector.distance;
    final normal = Offset(-dir.dy, dir.dx);
    final base = tip.position - dir * 9;
    canvas.drawPath(
      Path()
        ..moveTo(tip.position.dx, tip.position.dy)
        ..lineTo((base + normal * 4.5).dx, (base + normal * 4.5).dy)
        ..lineTo((base - normal * 4.5).dx, (base - normal * 4.5).dy)
        ..close(),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_ArrowPainter old) => true; // 경로를 그릴 때마다 새로 만든다(상자 위치가 같으면 결과도 같다)
}

/// 고른 상자의 근거와 이어진 화살표.
class _Detail extends StatelessWidget {
  const _Detail({required this.box, required this.diagram, this.pipelines = const []});
  final ArchBox box;
  final ArchDiagram diagram;

  /// 이 부분 폴더를 다루는 워크플로.
  final List<Pipeline> pipelines;

  @override
  Widget build(BuildContext context) {
    String title(String id) => diagram.boxes.firstWhere((b) => b.id == id).title;
    final links = [
      for (final a in diagram.arrows)
        if (a.from == box.id || a.to == box.id)
          [
            '${title(a.from)} → ${title(a.to)}',
            ?a.label,
            switch (a.why) {
              ArrowWhy.entry => '사용자가 이 화면을 열어요',
              ArrowWhy.dependsOn => '설정에 "먼저 시작할 항목"으로 적혀 있어요',
              ArrowWhy.evidence => '근거 파일이 ${title(a.from)} 폴더 안에 있어요',
              ArrowWhy.deploy => '배포 워크플로가 ${title(a.from)} 폴더를 다뤄요',
            },
          ].join(' · '),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
      decoration: BoxDecoration(color: C.surface, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
        Text('${box.title} · 찾은 근거', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        for (final e in box.evidence)
          Wrap(spacing: 10, children: [
            Text(e.path, style: mono.copyWith(fontSize: 13)),
            if (e.detail case final d?) Text(d, style: mono.copyWith(fontSize: 13, color: C.muted)),
          ]),
        if (box.serviceIds.isNotEmpty) Text('실행 항목: ${box.serviceIds.join(', ')}', style: const TextStyle(fontSize: 13, color: C.text2)),
        if (pipelines.isNotEmpty) Text('CI/CD: ${pipelines.map((p) => p.name).join(', ')}', style: const TextStyle(fontSize: 13, color: C.text2)),
        if (links.isNotEmpty) ...[
          const SizedBox(height: 2),
          const Text('이어진 화살표', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.text2)),
          for (final l in links) Text(l, style: const TextStyle(fontSize: 13, color: C.text2)),
        ] else
          const Text('이 상자에는 확실한 근거가 있는 화살표가 없어요.', style: TextStyle(fontSize: 13, color: C.muted)),
      ]),
    );
  }
}
