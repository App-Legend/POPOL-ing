import 'dart:async';

import 'package:flutter/material.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import 'architecture.dart';

/// 프로젝트 화면의 `구조` 탭(FR-24, AT-43). 등록 분석 결과와 `popoling.yaml` 로 구조도를 그린다.
///
/// 새로 분석하거나 AI 를 부르지 않는다. 분석이 새로 저장되거나 설정·실행 상태가 바뀌면 다시 그린다.
class ArchitectureTab extends StatefulWidget {
  const ArchitectureTab({super.key, required this.projectId, required this.projects, required this.analyses, required this.runner});

  final String projectId;
  final ProjectRepository projects;

  /// 아직 붙지 않았으면 null. 그때는 "아직 구조를 파악하지 않았어요" 로 보인다.
  final ProjectAnalysisStore? analyses;
  final Orchestrator runner;

  @override
  State<ArchitectureTab> createState() => _ArchitectureTabState();
}

class _ArchitectureTabState extends State<ArchitectureTab> {
  bool _loading = true;
  Object? _error;
  ProjectAnalysis? _analysis;
  ProjectConfig? _config;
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

  @override
  Widget build(BuildContext context) {
    if (_loading) return const _Pad(child: Text('구조를 불러오는 중이에요…', style: TextStyle(color: C.muted)));
    if (_error != null) {
      return _Pad(
        child: Notice(
          bg: C.bad.$1,
          border: const Color(0xFFF6CFCB),
          icon: Icons.error_outline,
          iconColor: C.bad.$2,
          trailing: [Btn('다시 불러오기', small: true, onPressed: _reload)],
          child: const Text('구조를 불러오지 못했어요. 다시 불러와 주세요.'),
        ),
      );
    }
    final analysis = _analysis;
    if (analysis == null) return const _Empty(title: '아직 구조를 파악하지 않았어요', body: '설정 탭에서 [다시 분석]을 누르면 폴더를 읽어 구조를 찾아요.');
    final diagram = buildArchitecture(analysis, _config);
    if (diagram.isEmpty) {
      return const _Empty(title: '구조에서 찾은 부분이 없어요', body: '프론트엔드·백엔드·DB 를 찾지 못했어요. 설정 탭에서 다시 분석하거나 [AI로 더 파악하기]를 써 보세요.');
    }
    final selected = diagram.boxes.where((b) => b.id == _selected).firstOrNull;
    return _Pad(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
        Wrap(spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          const Text('시스템 아키텍처', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          Text('${_date(analysis.analyzedAt)} 분석 · 화살표 ${diagram.arrows.length}개', style: const TextStyle(fontSize: 13, color: C.muted)),
          const Text('화살표는 근거가 확실한 곳만 그려요. 상자를 누르면 근거가 보여요.', style: TextStyle(fontSize: 13, color: C.muted)),
        ]),
        _Diagram(
          diagram: diagram,
          selected: _selected,
          onTap: (id) => setState(() => _selected = _selected == id ? null : id),
          stateOf: (serviceId) => widget.runner.stateOf(ItemRef(projectId: widget.projectId, serviceId: serviceId)),
        ),
        if (selected != null) _Detail(box: selected, diagram: diagram),
      ]),
    );
  }
}

String _date(DateTime t) => '${t.month}월 ${t.day}일 ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class _Pad extends StatelessWidget {
  const _Pad({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.fromLTRB(28, 20, 28, 28), child: child);
}

class _Empty extends StatelessWidget {
  const _Empty({required this.title, required this.body});
  final String title, body;

  @override
  Widget build(BuildContext context) {
    final opener = ProjectTabOpener.maybeOf(context);
    return _Pad(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
        Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        Text(body, style: const TextStyle(color: C.text2)),
        if (opener != null) ...[const SizedBox(height: 4), Btn('다시 분석', icon: Icons.refresh, onPressed: () => opener.open('settings'))],
      ]),
    );
  }
}

/// 상태 라벨. 색만으로 구분하지 않게 글자를 함께 쓴다(기획서 §6).
StatusChip _chip(ItemState s, String? name) {
  final (label, tone) = switch (s) {
    ItemState.stopped => ('중지', C.idle),
    ItemState.starting => ('시작 중', C.warn),
    ItemState.running => ('실행 중 · 준비 대기', C.warn),
    ItemState.ready => ('준비 완료', C.ok),
    ItemState.stopping => ('종료 중', C.warn),
    ItemState.failed => ('실패', C.bad),
    ItemState.connected => ('연결됨', C.ok),
    ItemState.disconnected => ('연결 안 됨', C.bad),
    ItemState.portBusy => ('포트 사용 중', C.port),
    ItemState.unknown => ('확인 불가', C.idle),
    ItemState.waiting => ('대기 중', C.idle),
    ItemState.skipped => ('건너뜀', C.idle),
    ItemState.startFailed => ('시작 실패', C.bad),
    ItemState.readyTimeout => ('준비 시간 초과', C.bad),
    ItemState.crashed => ('멈춤', C.bad),
  };
  return StatusChip(name == null ? label : '$name · $label', tone);
}

const _columnTitles = {
  ArchColumn.client: '화면 (프론트엔드·앱)',
  ArchColumn.server: '서버 (백엔드)',
  ArchColumn.data: 'DB · 외부 연결',
};

/// 세 줄 상자 + 그 위에 덧그린 화살표. 좁으면 한 줄로 쌓고 화살표는 상자 아래 글로만 남긴다.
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
  Map<String, Rect> _rects = const {};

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

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    return LayoutBuilder(builder: (context, c) {
      final narrow = c.maxWidth < 640;
      Widget column(ArchColumn col) {
        final boxes = widget.diagram.boxes.where((b) => b.column == col).toList();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [
          Text(_columnTitles[col]!, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: C.muted)),
          if (boxes.isEmpty) const Text('없음', style: TextStyle(fontSize: 13, color: C.muted)),
          for (final b in boxes)
            _BoxView(
              key: _keyOf(b.id),
              box: b,
              selected: widget.selected == b.id,
              onTap: () => widget.onTap(b.id),
              stateOf: widget.stateOf,
            ),
        ]);
      }

      final body = narrow
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 20, children: [for (final col in ArchColumn.values) column(col)])
          : Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 56, children: [
              for (final col in ArchColumn.values) Expanded(child: column(col)),
            ]);
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: C.headBg, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(12)),
        child: Stack(key: _stackKey, children: [
          body,
          if (!narrow)
            Positioned.fill(
              child: IgnorePointer(child: CustomPaint(painter: _ArrowPainter(widget.diagram.arrows, _rects, widget.selected))),
            ),
        ]),
      );
    });
  }
}

class _BoxView extends StatelessWidget {
  const _BoxView({super.key, required this.box, required this.selected, required this.onTap, required this.stateOf});
  final ArchBox box;
  final bool selected;
  final VoidCallback onTap;
  final ItemState Function(String serviceId) stateOf;

  @override
  Widget build(BuildContext context) {
    final kind = switch (box.kind) {
      ArchKind.part => null,
      ArchKind.database => 'DB',
      ArchKind.external => '외부 연결',
    };
    final many = box.serviceIds.length > 1;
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
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
              Row(spacing: 6, children: [
                Icon(
                  switch (box.kind) {
                    ArchKind.part => Icons.folder_outlined,
                    ArchKind.database => Icons.storage_outlined,
                    ArchKind.external => Icons.cloud_outlined,
                  },
                  size: 16,
                  color: C.text2,
                ),
                Expanded(
                  child: Text(box.title, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                ),
                if (kind != null) Text(kind, style: const TextStyle(fontSize: 12, color: C.muted)),
              ]),
              if (box.stack.isNotEmpty) Wrap(spacing: 6, runSpacing: 6, children: [for (final s in box.stack) Tag(s)]),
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
  _ArrowPainter(this.arrows, this.rects, this.selected);
  final List<ArchArrow> arrows;
  final Map<String, Rect> rects;
  final String? selected;

  @override
  void paint(Canvas canvas, Size size) {
    for (final a in arrows) {
      final from = rects[a.from], to = rects[a.to];
      if (from == null || to == null) continue;
      final hot = selected != null && (a.from == selected || a.to == selected);
      final paint = Paint()
        ..color = hot ? C.primary : const Color(0xFF7D8492)
        ..strokeWidth = hot ? 2.2 : 1.6
        ..style = PaintingStyle.stroke;

      late Offset start, end;
      late Path path;
      if (to.left > from.right) {
        start = Offset(from.right, from.center.dy);
        end = Offset(to.left, to.center.dy);
        final mid = (start.dx + end.dx) / 2;
        path = Path()
          ..moveTo(start.dx, start.dy)
          ..cubicTo(mid, start.dy, mid, end.dy, end.dx, end.dy);
      } else if (to.right < from.left) {
        start = Offset(from.left, from.center.dy);
        end = Offset(to.right, to.center.dy);
        final mid = (start.dx + end.dx) / 2;
        path = Path()
          ..moveTo(start.dx, start.dy)
          ..cubicTo(mid, start.dy, mid, end.dy, end.dx, end.dy);
      } else {
        // 같은 줄: 오른쪽 바깥으로 돌아간다
        start = Offset(from.right, from.center.dy);
        end = Offset(to.right, to.center.dy);
        final out = from.right + 28;
        path = Path()
          ..moveTo(start.dx, start.dy)
          ..cubicTo(out, start.dy, out, end.dy, end.dx, end.dy);
      }
      canvas.drawPath(path, paint);
      _head(canvas, path, paint.color);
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
  bool shouldRepaint(_ArrowPainter old) => old.arrows != arrows || old.rects != rects || old.selected != selected;
}

/// 고른 상자의 근거와 이어진 화살표.
class _Detail extends StatelessWidget {
  const _Detail({required this.box, required this.diagram});
  final ArchBox box;
  final ArchDiagram diagram;

  @override
  Widget build(BuildContext context) {
    String title(String id) => diagram.boxes.firstWhere((b) => b.id == id).title;
    final links = [
      for (final a in diagram.arrows)
        if (a.from == box.id || a.to == box.id)
          '${title(a.from)} → ${title(a.to)} · ${a.why == ArrowWhy.dependsOn ? '설정에 "먼저 시작할 항목"으로 적혀 있어요' : '근거 파일이 ${title(a.from)} 폴더 안에 있어요'}',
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
