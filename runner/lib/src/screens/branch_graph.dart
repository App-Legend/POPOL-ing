import 'package:flutter/material.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../git/git_adapter.dart';
import 'ci_style.dart';

/// 그래프에 그릴 줄·점·선. 칸 번호는 [BranchHistory.commits] 의 인덱스다.
class GraphLayout {
  const GraphLayout({required this.lanes, required this.dots, required this.edges});

  /// 줄 이름. 어느 브랜치에도 없는 커밋이 있으면 마지막 줄이 '다른 브랜치'.
  final List<String> lanes;
  final List<({int lane, int column, bool merge, GraphCommit commit})> dots;

  /// 부모 → 자식.
  final List<({int fromLane, int fromColumn, int toLane, int toColumn})> edges;
}

/// 보여 주는 브랜치 줄에 없는 커밋(지운 브랜치나 11번째 뒤 브랜치에서 합쳐진 커밋).
const otherLane = '다른 브랜치';

/// 브랜치 순서대로 끝에서 첫 부모를 따라가며, 아직 줄이 없는 커밋을 그 브랜치 줄에 넣는다.
GraphLayout layoutGraph(BranchHistory h) {
  final column = {for (final (i, c) in h.commits.indexed) c.id: i};
  final byId = {for (final c in h.commits) c.id: c};
  final lane = <String, int>{};
  final lanes = <String>[];
  for (final b in h.branches) {
    if (!lanes.contains(b.name)) lanes.add(b.name);
    final i = lanes.indexOf(b.name); // 같은 이름의 끝 두 개(로컬·origin/)는 한 줄
    for (var id = b.tip; byId.containsKey(id) && !lane.containsKey(id);) {
      lane[id] = i;
      final parents = byId[id]!.parents;
      if (parents.isEmpty) break;
      id = parents.first;
    }
  }
  if (h.commits.any((c) => !lane.containsKey(c.id))) {
    for (final c in h.commits) {
      lane.putIfAbsent(c.id, () => lanes.length);
    }
    lanes.add(otherLane);
  }
  return GraphLayout(
    lanes: lanes,
    dots: [for (final c in h.commits) (lane: lane[c.id]!, column: column[c.id]!, merge: c.parents.length > 1, commit: c)],
    edges: [
      for (final c in h.commits)
        for (final p in c.parents)
          if (column[p] case final from?) (fromLane: lane[p]!, fromColumn: from, toLane: lane[c.id]!, toColumn: column[c.id]!),
    ],
  );
}

/// Git 탭 "브랜치 흐름"(FR-20, 목업 v2 G). 이름 칸은 고정하고 그래프만 가로로 넘긴다. 처음엔 오른쪽(최근)을 보인다.
class BranchGraph extends StatefulWidget {
  const BranchGraph({super.key, required this.history, this.pulls = const {}, this.selected, this.onSelect});

  final BranchHistory history;

  /// 브랜치 이름 → 그 브랜치를 합칠 PR(CI 결과 포함). 줄 이름 옆에 PR 번호·CI 결과를, 그 PR 의 마지막 커밋에 CI 결과 고리를 붙인다.
  final Map<String, PullCi> pulls;

  /// 고른 PR 의 브랜치 이름. 그 줄을 강조한다.
  final String? selected;

  /// PR 이 있는 줄을 눌렀다. 없으면 줄을 누를 수 없다.
  final void Function(String head)? onSelect;

  @override
  State<BranchGraph> createState() => _BranchGraphState();
}

const _col = 28.0, _row = 36.0, _axis = 22.0, _names = 260.0;

class _BranchGraphState extends State<BranchGraph> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// 줄 이름 칸. PR 이 있으면 번호와 CI 결과 글자를 붙이고, [BranchGraph.onSelect] 가 있으면 눌러 고른다.
  Widget _lane(String name, BranchHistory h) {
    final pr = widget.pulls[name];
    final row = SizedBox(
      height: _row,
      child: Row(children: [
        Flexible(
          child: Text(name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: name == otherLane ? C.muted : C.text, fontWeight: FontWeight.w600)),
        ),
        if (name == h.current) ...[const SizedBox(width: 6), const Tag('지금 내 브랜치', tone: C.remote)],
        if (pr != null) ...[const SizedBox(width: 6), Tag('PR ${pr.number} · ${ciStates[pr.state]!.$1}', tone: ciStates[pr.state]!.$2)],
      ]),
    );
    if (pr == null || widget.onSelect == null) return row;
    return InkWell(
      key: ValueKey('lane-$name'),
      borderRadius: BorderRadius.circular(6),
      onTap: () => widget.onSelect!(name),
      child: Container(
        decoration: widget.selected == name ? BoxDecoration(color: C.headBg, borderRadius: BorderRadius.circular(6)) : null,
        child: row,
      ),
    );
  }

  /// CI 결과 고리를 그릴 커밋과 색. PR 의 마지막 커밋을 알면 그 커밋에, 모르면 그 브랜치 끝 커밋에 그린다. CI 가 없으면 그리지 않는다.
  Map<String, Color> _rings(GraphLayout layout, BranchHistory h) {
    final ids = {for (final c in h.commits) c.id};
    final rings = <String, Color>{};
    for (final MapEntry(key: head, value: pr) in widget.pulls.entries) {
      if (pr.state == CiState.none) continue;
      final color = ciStates[pr.state]!.$2.$2;
      if (ids.contains(pr.headSha)) {
        rings[pr.headSha] = color;
      } else {
        for (final b in h.branches) {
          if (b.name == head && ids.contains(b.tip)) rings[b.tip] = color;
        }
      }
    }
    return rings;
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.history;
    if (h.commits.isEmpty) return const Text('최근 30일 동안 커밋이 없어요', style: TextStyle(fontSize: 13.5, color: C.muted));
    final layout = layoutGraph(h);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: _names,
        child: Column(children: [
          for (final name in layout.lanes) _lane(name, h),
        ]),
      ),
      Expanded(
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          child: CustomPaint(
            size: Size(h.commits.length * _col, layout.lanes.length * _row + _axis),
            painter: _GraphPainter(layout, h.commits, _rings(layout, h)),
          ),
        ),
      ),
    ]);
  }
}

class _GraphPainter extends CustomPainter {
  _GraphPainter(this.layout, this.commits, this.rings);

  final GraphLayout layout;
  final List<GraphCommit> commits;

  /// 커밋 id → CI 결과 고리 색.
  final Map<String, Color> rings;

  static final _palette = [C.primary, C.ok.$2, C.warn.$2, C.bad.$2, C.remote.$2, C.port.$2, C.text2];

  Color _color(int lane) => layout.lanes[lane] == otherLane ? C.borderStrong : _palette[lane % _palette.length];
  static Offset _at(int lane, int column) => Offset(column * _col + _col / 2, lane * _row + _row / 2);

  @override
  void paint(Canvas canvas, Size size) {
    for (final e in layout.edges) {
      final a = _at(e.fromLane, e.fromColumn), b = _at(e.toLane, e.toColumn);
      final path = Path()..moveTo(a.dx, a.dy);
      final branchOff = commits[e.toColumn].parents.first == commits[e.fromColumn].id;
      if (e.fromLane == e.toLane) {
        path.lineTo(b.dx, b.dy);
      } else if (branchOff) {
        // 갈라짐: 부모 바로 옆에서 꺾고 새 줄을 따라간다
        path
          ..cubicTo(a.dx + _col / 2, a.dy, a.dx + _col / 2, b.dy, a.dx + _col, b.dy)
          ..lineTo(b.dx, b.dy);
      } else {
        // 합침: 원래 줄을 따라오다 합친 커밋 바로 앞에서 꺾는다
        path
          ..lineTo(b.dx - _col, a.dy)
          ..cubicTo(b.dx - _col / 2, a.dy, b.dx - _col / 2, b.dy, b.dx, b.dy);
      }
      // 선은 그 선이 이어 가는 브랜치 색: 갈라짐은 새 브랜치, 합침은 합쳐지는 브랜치
      canvas.drawPath(path, Paint()..color = _color(branchOff ? e.toLane : e.fromLane)..style = PaintingStyle.stroke..strokeWidth = 2);
    }
    for (final d in layout.dots) {
      final p = _at(d.lane, d.column), paint = Paint()..color = _color(d.lane);
      if (d.merge) {
        canvas.drawPath(
            Path()
              ..moveTo(p.dx, p.dy - 6)
              ..lineTo(p.dx + 6, p.dy)
              ..lineTo(p.dx, p.dy + 6)
              ..lineTo(p.dx - 6, p.dy)
              ..close(),
            paint);
      } else {
        canvas.drawCircle(p, 4.5, paint);
      }
      if (rings[d.commit.id] case final ring?) {
        canvas.drawCircle(p, 9, Paint()..color = ring..style = PaintingStyle.stroke..strokeWidth = 2);
      }
    }
    _paintDates(canvas, layout.lanes.length * _row);
  }

  /// 날이 바뀌는 칸에 M/D. 앞 글자와 4칸 이상 떨어질 때만, 마지막 칸이 오늘이면 '오늘'.
  void _paintDates(Canvas canvas, double top) {
    final now = DateTime.now();
    bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
    void label(String text, int column) {
      final tp = TextPainter(text: TextSpan(text: text, style: const TextStyle(fontSize: 11, color: C.muted)), textDirection: TextDirection.ltr)
        ..layout();
      final x = (column * _col + _col / 2 - tp.width / 2).clamp(0.0, (commits.length * _col - tp.width).clamp(0.0, double.infinity)); // 칸이 글자보다 좁아도 던지지 않게
      tp.paint(canvas, Offset(x, top + 4));
    }

    var last = -99;
    for (var i = 0; i < commits.length; i++) {
      final t = commits[i].time;
      if (i > 0 && sameDay(t, commits[i - 1].time)) continue;
      if (sameDay(t, now) || i - last < 4) continue;
      label('${t.month}/${t.day}', i);
      last = i;
    }
    if (sameDay(commits.last.time, now)) label('오늘', commits.length - 1);
  }

  @override
  bool shouldRepaint(_GraphPainter old) => old.layout != layout || old.rings.length != rings.length || !old.rings.entries.every((e) => rings[e.key] == e.value);
}

/// 그래프 아래 범례: 커밋·합친 지점, PR 이 있으면 CI 결과 고리. 고리는 색과 함께 글자로도 적는다.
class GraphLegend extends StatelessWidget {
  const GraphLegend({super.key, required this.pulls});

  final Iterable<PullCi> pulls;

  @override
  Widget build(BuildContext context) {
    final states = {for (final p in pulls) p.state}..remove(CiState.none);
    Widget item(Widget mark, String text) =>
        Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [mark, Text(text, style: const TextStyle(fontSize: 12, color: C.muted))]);
    Widget ring(Color c) => Container(width: 12, height: 12, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: c, width: 2)));
    return Wrap(spacing: 16, runSpacing: 6, children: [
      item(Container(width: 9, height: 9, decoration: const BoxDecoration(color: C.primary, shape: BoxShape.circle)), '커밋'),
      item(Transform.rotate(angle: 0.785398, child: Container(width: 8, height: 8, color: C.primary)), '합친 지점'),
      for (final s in [CiState.passed, CiState.failed, CiState.running])
        if (states.contains(s)) item(ring(ciStates[s]!.$2.$2), 'CI ${ciStates[s]!.$1}'),
    ]);
  }
}
