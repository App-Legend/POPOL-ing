import 'dart:math' show max;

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

/// Git 탭 "브랜치 흐름"(FR-20, 목업 v2 6-1). 어두운 카드에 줄마다 색을 입힌 선을 긋고, 줄 끝에 이름·PR·CI 결과 알약을 단다.
/// 그래프만 가로로 넘기고 처음엔 오른쪽(최근)을 보인다.
class BranchGraph extends StatefulWidget {
  const BranchGraph({super.key, required this.history, this.pulls = const {}, this.selected, this.onSelect});

  final BranchHistory history;

  /// 브랜치 이름 → 그 브랜치를 합칠 PR(CI 결과 포함). 줄 끝 알약에 CI 배지와 PR 번호·결과를 붙인다.
  final Map<String, PullCi> pulls;

  /// 고른 PR 의 브랜치 이름. 그 알약에 테두리와 후광을 둔다.
  final String? selected;

  /// PR 이 있는 알약을 눌렀다. 없으면 누를 수 없다.
  final void Function(String head)? onSelect;

  @override
  State<BranchGraph> createState() => _BranchGraphState();
}

const _col = 48.0, _row = 72.0, _axis = 34.0, _tail = 380.0;
const _bg = Color(0xFF141821), _pillBg = Color(0xFF232836);
const _nameColor = Color(0xFFF2F4F8), _infoColor = Color(0xFF9AA3B5), _axisColor = Color(0xFF6B7385);

/// 줄 색: main 회색, dev 파랑, 청록, 주황 순(목업). 줄이 더 많으면 돌려 쓴다.
const _laneColors = [Color(0xFFA7B0C0), Color(0xFF5B8CFF), Color(0xFF2DD4BF), Color(0xFFFF8A4C), Color(0xFFB58CFF), Color(0xFFF2C94C), Color(0xFFFF6B9A), Color(0xFF7CE8D8)];
const _otherColor = Color(0xFF4A5164);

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

  static Offset _at(int lane, int column) => Offset(column * _col + _col / 2, lane * _row + _row / 2);

  Color _color(GraphLayout layout, int lane) => layout.lanes[lane] == otherLane ? _otherColor : _laneColors[lane % _laneColors.length];

  /// 줄 끝 알약: [CI 배지] 이름 [PR 번호 · 결과]. PR 이 있고 [BranchGraph.onSelect] 가 있으면 눌러 고른다.
  Widget _pill(GraphLayout layout, int lane) {
    final name = layout.lanes[lane];
    final pr = widget.pulls[name];
    final selected = pr != null && widget.selected == name;
    final content = Container(
      height: 28,
      padding: EdgeInsets.fromLTRB(pr != null && ciBadgeColors.containsKey(pr.state) ? 6 : 12, 0, 12, 0),
      decoration: BoxDecoration(
        color: _pillBg,
        borderRadius: BorderRadius.circular(14),
        border: selected ? Border.all(color: _color(layout, lane), width: 2) : null,
      ),
      child: Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
        if (pr != null) CiBadge(pr.state, size: 16),
        Text(name, style: mono.copyWith(fontSize: 13, fontWeight: FontWeight.w600, color: name == otherLane ? _infoColor : _nameColor)),
        if (pr != null) Text('PR ${pr.number} · ${ciStates[pr.state]!.$1}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _infoColor)),
      ]),
    );
    if (pr == null || widget.onSelect == null) return content;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(key: ValueKey('lane-$name'), behavior: HitTestBehavior.opaque, onTap: () => widget.onSelect!(name), child: content),
    );
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.history;
    if (h.commits.isEmpty) return const Text('최근 30일 동안 커밋이 없어요', style: TextStyle(fontSize: 13.5, color: C.muted));
    final layout = layoutGraph(h);
    final column = {for (final (i, c) in h.commits.indexed) c.id: i};
    // 줄마다 가장 오른쪽 끝 칸. 로컬과 origin/ 끝이 다르면 더 최근 쪽에 알약을 단다. 줄이 없는 커밋 모음은 마지막 커밋에.
    final tips = <int, int>{};
    for (final b in h.branches) {
      final lane = layout.lanes.indexOf(b.name), col = column[b.tip];
      if (lane >= 0 && col != null && col > (tips[lane] ?? -1)) tips[lane] = col;
    }
    final otherIndex = layout.lanes.indexOf(otherLane);
    if (otherIndex >= 0) {
      for (final d in layout.dots) {
        if (d.lane == otherIndex && d.column > (tips[otherIndex] ?? -1)) tips[otherIndex] = d.column;
      }
    }
    final selectedLane = widget.selected == null ? -1 : layout.lanes.indexOf(widget.selected!);
    final currentLane = h.current == null ? -1 : layout.lanes.indexOf(h.current!);
    final height = layout.lanes.length * _row + _axis;
    // 카드가 그래프보다 넓으면 띠와 선이 카드 끝까지 닿게 폭을 맞춘다
    return LayoutBuilder(builder: (context, box) {
      final width = max(h.commits.length * _col + _tail, box.maxWidth - 32);
      return Container(
        decoration: BoxDecoration(color: _bg, borderRadius: BorderRadius.circular(14)),
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            height: height,
            child: Stack(children: [
              CustomPaint(size: Size(width, height), painter: _GraphPainter(layout, h.commits, tips, selectedLane, _color)),
              for (final MapEntry(key: lane, value: col) in tips.entries)
                Positioned(left: _at(lane, col).dx + 20, top: _at(lane, col).dy - 14, child: _pill(layout, lane)),
              // 지금 보고 있는 브랜치의 마지막 커밋 아래에 표시
              if (currentLane >= 0 && tips.containsKey(currentLane))
                Positioned(
                  left: _at(currentLane, tips[currentLane]!).dx - 56,
                  top: _at(currentLane, tips[currentLane]!).dy + 18,
                  child: Container(
                    height: 22,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: const Color(0x292DD4BF), borderRadius: BorderRadius.circular(11)),
                    child: const Text('지금 내 브랜치', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF7CE8D8))),
                  ),
                ),
            ]),
          ),
        ),
      );
    });
  }
}

class _GraphPainter extends CustomPainter {
  _GraphPainter(this.layout, this.commits, this.tips, this.selectedLane, this.laneColor);

  final GraphLayout layout;
  final List<GraphCommit> commits;

  /// 줄 번호 → 그 줄 끝 칸.
  final Map<int, int> tips;
  final int selectedLane;
  final Color Function(GraphLayout layout, int lane) laneColor;

  Color _color(int lane) => laneColor(layout, lane);
  static Offset _at(int lane, int column) => _BranchGraphState._at(lane, column);

  @override
  void paint(Canvas canvas, Size size) {
    // 한 줄 건너 옅은 띠
    final band = Paint()..color = const Color(0x06FFFFFF);
    for (var lane = 0; lane < layout.lanes.length; lane += 2) {
      canvas.drawRect(Rect.fromLTWH(0, lane * _row, size.width, _row), band);
    }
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
      canvas.drawPath(
        path,
        Paint()
          ..color = _color(branchOff ? e.toLane : e.fromLane)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    for (final d in layout.dots) {
      final p = _at(d.lane, d.column), color = _color(d.lane);
      if (tips[d.lane] == d.column) {
        // 줄 끝: 꽉 찬 점. 고른 줄이면 후광을 둔다
        if (d.lane == selectedLane) canvas.drawCircle(p, 17, Paint()..color = color.withValues(alpha: .18));
        canvas.drawCircle(p, 9.5, Paint()..color = color);
        canvas.drawCircle(p, 9.5, Paint()..color = _bg..style = PaintingStyle.stroke..strokeWidth = 3);
      } else if (d.merge) {
        // 합친 지점: 도넛
        canvas.drawCircle(p, 9, Paint()..color = color);
        canvas.drawCircle(p, 3.5, Paint()..color = _bg);
      } else {
        // 커밋: 속 빈 점
        canvas.drawCircle(p, 6.5, Paint()..color = _bg);
        canvas.drawCircle(p, 6.5, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 3);
      }
    }
    _paintDates(canvas, layout.lanes.length * _row, size.width);
  }

  /// 아래 날짜 눈금: 날이 바뀌는 칸에 M/D, 앞 글자와 2칸 이상 떨어질 때만, 마지막 칸이 오늘이면 '오늘'.
  void _paintDates(Canvas canvas, double top, double width) {
    final now = DateTime.now();
    final base = top + 6;
    canvas.drawLine(Offset(0, base), Offset(width, base), Paint()..color = const Color(0xFF2A3040)..strokeWidth = 2);
    bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
    void label(String text, int column) {
      final x0 = column * _col + _col / 2;
      canvas.drawLine(Offset(x0, base - 4), Offset(x0, base + 4), Paint()..color = const Color(0xFF3A4152)..strokeWidth = 2);
      final tp = TextPainter(text: TextSpan(text: text, style: const TextStyle(fontSize: 12, color: _axisColor)), textDirection: TextDirection.ltr)..layout();
      final x = (x0 - tp.width / 2).clamp(0.0, (commits.length * _col - tp.width).clamp(0.0, double.infinity)); // 칸이 글자보다 좁아도 던지지 않게
      tp.paint(canvas, Offset(x, base + 10));
    }

    var last = -99;
    for (var i = 0; i < commits.length; i++) {
      final t = commits[i].time;
      if (i > 0 && sameDay(t, commits[i - 1].time)) continue;
      if (sameDay(t, now) || i - last < 2) continue;
      label('${t.month}/${t.day}', i);
      last = i;
    }
    if (sameDay(commits.last.time, now)) label('오늘', commits.length - 1);
  }

  @override
  bool shouldRepaint(_GraphPainter old) => old.layout != layout || old.selectedLane != selectedLane;
}

/// 그래프 아래 범례(목업 6-1): 커밋·합친 지점·CI 결과 점. 색과 함께 글자로 적는다.
class GraphLegend extends StatelessWidget {
  const GraphLegend({super.key});

  @override
  Widget build(BuildContext context) {
    const text = TextStyle(fontSize: 13, color: Color(0xFF4A5164));
    Widget item(Widget mark, String label) => Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [mark, Text(label, style: text)]);
    Widget dot(Color c) => Container(width: 14, height: 14, decoration: BoxDecoration(color: c, shape: BoxShape.circle));
    return Wrap(spacing: 18, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      item(Container(width: 12, height: 12, decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: const Color(0xFF4A5164), width: 2.5))), '커밋'),
      item(
          Container(
            width: 16,
            height: 16,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: Color(0xFF4A5164), shape: BoxShape.circle),
            child: Container(width: 6, height: 6, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle)),
          ),
          '합친 지점'),
      item(dot(ciBadgeColors[CiState.passed]!), 'CI 통과'),
      item(dot(ciBadgeColors[CiState.failed]!), 'CI 실패'),
      item(dot(ciBadgeColors[CiState.running]!), 'CI 도는 중'),
    ]);
  }
}
