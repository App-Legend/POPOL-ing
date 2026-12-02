import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show GestureBinding, PointerScrollEvent;
import 'package:flutter/services.dart' show HardwareKeyboard;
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

/// 그래프 줄로 그리지 않은 브랜치와, 지운 브랜치에서 합쳐진 커밋이 모이는 줄. 알약을 누르면 그 브랜치 목록이 펼쳐진다.
const otherLane = '이외 브랜치';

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

/// 그래프 화면의 상태: `이외 브랜치` 목록을 열었는지, 목록에서 눌러 그래프 줄로 올린 브랜치들, 확대 배율. 카드와 전체 화면 창이 같이 쓴다.
class GraphController extends ChangeNotifier {
  /// 확대 배율의 범위. 버튼 한 번은 1.25배, Ctrl/Cmd+휠은 1.1배씩 바뀐다.
  static const minZoom = 0.5, maxZoom = 2.0;

  final _pinned = <String>[];
  var _showOthers = false;
  var _revealSerial = 0;
  String? _revealName;
  var _zoom = 1.0;

  /// 목록에서 눌러 그래프 줄로 올린 브랜치(올린 순서).
  List<String> get pinned => List.unmodifiable(_pinned);

  /// `이외 브랜치` 목록을 펼쳤는가.
  bool get showOthers => _showOthers;

  /// 방금 올린 브랜치와 그 번호. 번호가 바뀌면 그래프가 그 줄이 보이게 스크롤한다(그래프마다 한 번씩).
  int get revealSerial => _revealSerial;
  String? get revealName => _revealName;

  /// 확대 배율(1.0 이 원래 크기).
  double get zoom => _zoom;
  bool get canZoomIn => _zoom < maxZoom - 0.001;
  bool get canZoomOut => _zoom > minZoom + 0.001;

  void toggleOthers() {
    _showOthers = !_showOthers;
    notifyListeners();
  }

  /// [name] 을 그래프 줄로 올린다. 이미 올렸으면 아무것도 하지 않는다.
  void pin(String name) {
    if (_pinned.contains(name)) return;
    _pinned.add(name);
    _revealName = name;
    _revealSerial++;
    notifyListeners();
  }

  /// 올린 줄을 내려 다시 `이외 브랜치` 목록으로 돌려보낸다.
  void unpin(String name) {
    if (_pinned.remove(name)) notifyListeners();
  }

  /// 배율을 [value] 로(범위 안으로 맞춘다). 같으면 아무것도 하지 않는다.
  void setZoom(double value) {
    final v = value.clamp(minZoom, maxZoom).toDouble();
    if ((v - _zoom).abs() < 0.001) return;
    _zoom = v;
    notifyListeners();
  }

  void zoomIn() => setZoom(_zoom * 1.25);
  void zoomOut() => setZoom(_zoom / 1.25);
  void resetZoom() => setZoom(1);
}

/// Git 탭 "브랜치 흐름"(FR-20, 목업 v2 6-1). 어두운 카드에 줄마다 색을 입힌 선을 긋고, 줄 끝에 이름·PR·CI 결과 알약을 단다.
/// 가로·세로로 넘기고 확대·축소할 수 있고, 처음엔 오른쪽(최근)을 보인다. `main`·`dev` 줄은 세로로 넘겨도 맨 위에 고정하고,
/// 가로로 밀려 알약이 화면 밖으로 나가면 같은 알약이 왼쪽에 따라온다.
class BranchGraph extends StatefulWidget {
  const BranchGraph({super.key, required this.history, this.pulls = const {}, this.selected, this.onSelect, this.controller, this.maxHeight = _maxCardHeight, this.onFullscreen});

  final BranchHistory history;

  /// 브랜치 이름 → 그 브랜치를 합칠 PR(CI 결과 포함). 줄 끝 알약에 CI 배지와 PR 번호·결과를 붙인다.
  final Map<String, PullCi> pulls;

  /// 고른 PR 의 브랜치 이름. 그 알약에 테두리와 후광을 둔다.
  final String? selected;

  /// PR 이 있는 알약을 눌렀다. 없으면 누를 수 없다.
  final void Function(String head)? onSelect;

  /// 올린 브랜치·목록 펼침·확대 배율. 없으면 이 그래프만의 상태를 쓴다(전체 화면 창과 나눠 쓰려면 같은 것을 넘긴다).
  final GraphController? controller;

  /// 그래프 영역 높이 상한. 줄이 더 많으면 세로로 넘긴다. 작은 화면이면 줄이고, 전체 화면이면 키운다.
  final double maxHeight;

  /// 카드 오른쪽 위 [전체 화면] 아이콘을 눌렀을 때. 없으면(이미 전체 화면이면) 아이콘을 그리지 않는다.
  final VoidCallback? onFullscreen;

  @override
  State<BranchGraph> createState() => _BranchGraphState();
}

const _col = 36.0, _row = 54.0, _axis = 28.0, _tail = 300.0;
const _bg = Color(0xFF141821), _pillBg = Color(0xFF232836);
const _pillHover = Color(0xFF2E3548), _pillPressed = Color(0xFF3A4156);
const _nameColor = Color(0xFFF2F4F8), _infoColor = Color(0xFF9AA3B5), _axisColor = Color(0xFF6B7385);

/// 그래프에 줄로 그리는 브랜치 최대 수. 나머지는 `이외 브랜치` 목록에 둔다.
const maxGraphLanes = 8;

/// 그래프 영역 높이 상한의 기본값. 줄이 더 많으면 세로로 넘긴다.
const _maxCardHeight = 300.0;

/// 줄 색: main 회색, dev 파랑, 청록, 주황 순(목업). 줄이 더 많으면 돌려 쓴다.
const _laneColors = [Color(0xFFA7B0C0), Color(0xFF5B8CFF), Color(0xFF2DD4BF), Color(0xFFFF8A4C), Color(0xFFB58CFF), Color(0xFFF2C94C), Color(0xFFFF6B9A), Color(0xFF7CE8D8)];
const _otherColor = Color(0xFF4A5164);

/// 그래프 줄로 그릴 브랜치 이름(위에서 아래 순서). 우선순위: `main` → `dev` → 지금 브랜치 → 열린 PR 이 있는 브랜치 → 마지막 커밋이 최근인 순. 최대 [max]개.
/// 목록에서 눌러 올린 [pinned] 는 그 개수 제한과 상관없이 뒤에 붙인다.
List<String> graphLaneNames(BranchHistory h, Map<String, PullCi> pulls, {int max = maxGraphLanes, List<String> pinned = const []}) {
  final names = <String>[];
  for (final b in h.branches) {
    if (!names.contains(b.name)) names.add(b.name);
  }
  int time(String n) => h.lastCommits[n]?.millisecondsSinceEpoch ?? 0;
  int newest(String a, String b) => time(b) - time(a);
  final out = <String>[];
  void add(String n) {
    if (names.contains(n) && !out.contains(n)) out.add(n);
  }

  add('main');
  add('dev');
  if (h.current != null) add(h.current!);
  for (final n in pulls.keys.where(names.contains).toList()..sort(newest)) {
    add(n);
  }
  for (final n in [...names]..sort(newest)) {
    add(n);
  }
  final lanes = out.take(max).toList();
  for (final n in pinned) {
    if (names.contains(n) && !lanes.contains(n)) lanes.add(n);
  }
  return lanes;
}

/// 맨 위에 고정하는 줄 수: 줄 앞쪽에서 `main`·`dev` 가 이어지는 만큼(0~2).
int stickyLaneCount(List<String> lanes) {
  var n = 0;
  while (n < lanes.length && (lanes[n] == 'main' || lanes[n] == 'dev')) {
    n++;
  }
  return n;
}

/// 줄로 그리지 못한 브랜치 이름([lanes] 밖). 마지막 커밋이 최근인 순이고, 이 목록이 `이외 브랜치` 를 눌렀을 때 펼쳐진다.
List<String> otherBranchNames(BranchHistory h, List<String> lanes) {
  final names = <String>{for (final b in h.branches) b.name}.where((n) => !lanes.contains(n)).toList();
  int time(String n) => h.lastCommits[n]?.millisecondsSinceEpoch ?? 0;
  return names..sort((a, b) => time(b) - time(a));
}

/// 마지막 커밋 날: `오늘`·`어제`·`3일 전`(30일 안), 그보다 오래면 `11월 3일`.
String commitDayLabel(DateTime at, DateTime now) {
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(at.year, at.month, at.day)).inDays;
  if (days <= 0) return '오늘';
  if (days == 1) return '어제';
  if (days < 30) return '$days일 전';
  return '${at.month}월 ${at.day}일';
}

/// 눌리는 느낌을 주는 감싸개: 손 모양 커서, 올리면 [hovered]·누르는 동안 [pressed] 를 builder 에 알려 색을 바꾸게 하고, 누르는 동안 살짝 작아진다.
/// [onTap] 이 null 이면 눌리지 않는 것으로 보고 아무 효과도 주지 않는다.
class _Tappable extends StatefulWidget {
  const _Tappable({super.key, required this.onTap, required this.builder, this.tooltip});

  final VoidCallback? onTap;
  final Widget Function(BuildContext context, bool hovered, bool pressed) builder;
  final String? tooltip;

  @override
  State<_Tappable> createState() => _TappableState();
}

class _TappableState extends State<_Tappable> {
  var _hover = false;
  var _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final child = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() {
        _hover = false;
        _down = false;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapUp: enabled ? (_) => setState(() => _down = false) : null,
        onTapCancel: enabled ? () => setState(() => _down = false) : null,
        onTap: widget.onTap,
        child: AnimatedScale(scale: _down ? .95 : 1, duration: const Duration(milliseconds: 90), child: widget.builder(context, enabled && _hover, enabled && _down)),
      ),
    );
    return widget.tooltip == null ? child : Tooltip(message: widget.tooltip!, child: child);
  }
}

/// 카드 안 아이콘 버튼(확대·축소·전체 화면). 올리면 밝아지고 누르면 더 밝아진다. [onTap] 이 null 이면 흐리게(비활성).
class _IconBtn extends StatelessWidget {
  const _IconBtn({super.key, required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _Tappable(
        onTap: onTap,
        tooltip: tooltip,
        builder: (context, hovered, pressed) => AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: pressed ? Colors.white.withValues(alpha: .22) : (hovered ? Colors.white.withValues(alpha: .13) : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 16, color: onTap == null ? const Color(0x55FFFFFF) : const Color(0xFFD5DBE8)),
        ),
      );
}

class _BranchGraphState extends State<BranchGraph> {
  final _scroll = ScrollController();
  final _vscroll = ScrollController();
  GraphController? _own;
  GraphController get _c => widget.controller ?? (_own ??= GraphController());
  late int _seenReveal;
  var _pinchBase = 1.0;

  // 마지막으로 그린 배치. 새로 올린 줄로 스크롤할 때 쓴다.
  List<String> _lanes = const [];
  Map<int, int> _tips = const {};
  double _viewHeight = 0;

  @override
  void initState() {
    super.initState();
    _seenReveal = _c.revealSerial; // 이 그래프가 생기기 전에 올린 줄로는 스크롤하지 않는다
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _vscroll.dispose();
    _own?.dispose();
    super.dispose();
  }

  static Offset _at(int lane, int column) => Offset(column * _col + _col / 2, lane * _row + _row / 2);

  Color _color(GraphLayout layout, int lane) => layout.lanes[lane] == otherLane ? _otherColor : _laneColors[lane % _laneColors.length];

  /// 새로 올린 줄이 가운데 오게 세로·가로로 스크롤한다(확대 배율을 곱한 위치로).
  void _reveal(String name) {
    final lane = _lanes.indexOf(name);
    if (!mounted || lane < 0) return;
    final z = _c.zoom;
    if (_vscroll.hasClients) {
      final target = ((lane * _row + _row / 2) * z - _viewHeight / 2).clamp(0.0, _vscroll.position.maxScrollExtent);
      _vscroll.animateTo(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
    final col = _tips[lane];
    if (col != null && _scroll.hasClients) {
      final target = (_at(lane, col).dx * z - _scroll.position.viewportDimension / 2).clamp(0.0, _scroll.position.maxScrollExtent);
      _scroll.animateTo(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  /// [child] 를 세로 스크롤 양만큼 아래로 밀어, 스크롤해도 제자리에 붙어 있게 한다(고정 줄용). 확대된 좌표 안이라 배율로 나눈다.
  Widget _stuck(Widget child) => ListenableBuilder(
        listenable: _vscroll,
        builder: (context, child) => Transform.translate(offset: Offset(0, _vscroll.hasClients && _vscroll.offset > 0 ? _vscroll.offset / _c.zoom : 0), child: child),
        child: child,
      );

  /// 알약 한 개의 모양. 눌리는 알약은 올리면 밝아지고 누르면 더 밝아진다([hovered]·[pressed]).
  Widget _pillBody(GraphLayout layout, int lane, List<String> others, {required bool hovered, required bool pressed}) {
    final name = layout.lanes[lane];
    final isOther = name == otherLane;
    final pr = widget.pulls[name];
    final selected = pr != null && widget.selected == name;
    final pinned = _c.pinned.contains(name);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 100),
      height: 24,
      padding: EdgeInsets.fromLTRB(pr != null && ciBadgeColors.containsKey(pr.state) ? 5 : 10, 0, pinned ? 4 : 10, 0),
      decoration: BoxDecoration(
        color: pressed ? _pillPressed : (hovered ? _pillHover : _pillBg),
        borderRadius: BorderRadius.circular(12),
        border: selected || (isOther && _c.showOthers)
            ? Border.all(color: _color(layout, lane), width: 2)
            : (hovered ? Border.all(color: Colors.white.withValues(alpha: .30), width: 1.5) : null),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
        if (pr != null) CiBadge(pr.state, size: 14),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 200),
          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: mono.copyWith(fontSize: 12, fontWeight: FontWeight.w600, color: isOther ? _infoColor : _nameColor)),
        ),
        if (pr != null) Text('PR ${pr.number} · ${ciStates[pr.state]!.$1}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: _infoColor)),
        if (isOther && others.isNotEmpty) Text('${others.length}개 ${_c.showOthers ? '▴' : '▾'}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: _infoColor)),
        if (pinned)
          _Tappable(
            key: ValueKey('unpin-$name'),
            onTap: () => _c.unpin(name),
            tooltip: '그래프에서 내리기',
            builder: (context, h, p) => AnimatedContainer(
              duration: const Duration(milliseconds: 100),
              width: 18,
              height: 18,
              decoration: BoxDecoration(shape: BoxShape.circle, color: p ? Colors.white.withValues(alpha: .25) : (h ? Colors.white.withValues(alpha: .15) : Colors.transparent)),
              child: Icon(Icons.close, size: 12, color: h ? Colors.white : _infoColor),
            ),
          ),
      ]),
    );
  }

  /// 줄 끝 알약: [CI 배지] 이름 [PR 번호 · 결과]. PR 이 있고 [BranchGraph.onSelect] 가 있으면 눌러 고른다.
  /// `이외 브랜치` 알약은 [others] 개수를 적고, 있으면 눌러 목록을 펼친다. 목록에서 올린 줄은 ✕ 로 내린다.
  Widget _pill(GraphLayout layout, int lane, List<String> others) {
    final name = layout.lanes[lane];
    final pr = widget.pulls[name];
    if (name == otherLane && others.isNotEmpty) {
      return _Tappable(
        key: const ValueKey('others-lane'),
        onTap: _c.toggleOthers,
        tooltip: _c.showOthers ? '목록 접기' : '이외 브랜치 목록 열기',
        builder: (context, h, p) => _pillBody(layout, lane, others, hovered: h, pressed: p),
      );
    }
    if (pr != null && widget.onSelect != null) {
      return _Tappable(
        key: ValueKey('lane-$name'),
        onTap: () => widget.onSelect!(name),
        builder: (context, h, p) => _pillBody(layout, lane, others, hovered: h, pressed: p),
      );
    }
    return _pillBody(layout, lane, others, hovered: false, pressed: false);
  }

  /// 카드 아래의 `이외 브랜치 N개 ▾` 버튼. 누르면 [_othersList] 를 펼치고 다시 누르면 접는다.
  Widget _othersToggle(int count) => _Tappable(
        key: const ValueKey('others'),
        onTap: _c.toggleOthers,
        tooltip: _c.showOthers ? '목록 접기' : '이외 브랜치 목록 열기',
        builder: (context, hovered, pressed) => AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: pressed ? _pillPressed : (hovered ? _pillHover : _pillBg),
            borderRadius: BorderRadius.circular(13),
            border: _c.showOthers ? Border.all(color: _infoColor, width: 1.5) : (hovered ? Border.all(color: Colors.white.withValues(alpha: .30), width: 1.5) : null),
          ),
          // 알약이 카드 폭 전체로 늘어나지 않게 글자 폭에 맞춘다
          child: Center(
            widthFactor: 1,
            child: Text('이외 브랜치 $count개 ${_c.showOthers ? '▴' : '▾'}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: hovered ? _nameColor : _infoColor)),
          ),
        ),
      );

  /// `이외 브랜치` 를 누르면 그래프 아래에 펼치는 목록: 줄로 그리지 못한 브랜치를 마지막 커밋이 최근인 순으로.
  /// 행을 누르면 그 브랜치를 다른 줄들과 똑같이 그래프 줄로 올리고(PR 이 있으면 그 PR 도 고른다), 올린 줄은 알약의 ✕ 로 내린다.
  /// 행에 올리면 배경이 바뀌고 `＋ 그래프에 보기` 가 진해져서 눌러서 줄로 올리는 것임을 알 수 있다.
  Widget _othersList(List<String> others, BranchHistory h) {
    final now = DateTime.now();
    Widget row(String name) {
      final pr = widget.pulls[name];
      final last = h.lastCommits[name];
      return Container(
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.divider))),
        child: _Tappable(
          key: ValueKey('other-$name'),
          onTap: () {
            _c.pin(name);
            if (pr != null) widget.onSelect?.call(name);
          },
          builder: (context, hovered, pressed) => AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            color: pressed ? const Color(0xFFE3E9F7) : (hovered ? C.headBg : Colors.transparent),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(spacing: 10, children: [
              Expanded(child: Text(name, overflow: TextOverflow.ellipsis, style: mono.copyWith(fontSize: 12.5, fontWeight: FontWeight.w600, color: C.text))),
              if (pr != null) ...[
                CiBadge(pr.state, size: 14),
                Text('PR ${pr.number} · ${ciStates[pr.state]!.$1}', style: const TextStyle(fontSize: 12, color: C.text2)),
              ],
              SizedBox(width: 64, child: Text(last == null ? '' : commitDayLabel(last, now), textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: C.muted))),
              Icon(Icons.add_circle_outline, size: 18, color: hovered ? C.primary : C.muted),
            ]),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(border: Border.all(color: C.border), borderRadius: BorderRadius.circular(10)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: Text('이외 브랜치 ${others.length}개 · 마지막 커밋이 최근인 순 · 누르면 그래프 줄로 보여요', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: C.text2)),
        ),
        ConstrainedBox(constraints: const BoxConstraints(maxHeight: 260), child: ListView(shrinkWrap: true, children: [for (final n in others) row(n)])),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: _c, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final h = widget.history;
    if (h.commits.isEmpty) {
      // 30일 안에 커밋이 없어도 브랜치 이름은 알려 준다
      final all = otherBranchNames(h, const []);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
        const Text('최근 30일 동안 커밋이 없어요', style: TextStyle(fontSize: 13.5, color: C.muted)),
        if (all.isNotEmpty) _othersList(all, h),
      ]);
    }
    final lanes = graphLaneNames(h, widget.pulls, pinned: _c.pinned);
    final others = otherBranchNames(h, lanes);
    // 줄로 그리는 브랜치만 넘긴다. 나머지 브랜치의 커밋은 `이외 브랜치` 줄에 모인다.
    final laneHistory = BranchHistory(
      branches: [for (final n in lanes) for (final b in h.branches) if (b.name == n) b],
      commits: h.commits,
      current: h.current,
      lastCommits: h.lastCommits,
    );
    var layout = layoutGraph(laneHistory);
    // 줄로 못 그린 브랜치가 있으면 커밋이 없어도 `이외 브랜치` 줄(알약만)을 둔다
    if (others.isNotEmpty && !layout.lanes.contains(otherLane)) {
      layout = GraphLayout(lanes: [...layout.lanes, otherLane], dots: layout.dots, edges: layout.edges);
    }
    final column = {for (final (i, c) in h.commits.indexed) c.id: i};
    // 줄마다 가장 오른쪽 끝 칸. 로컬과 origin/ 끝이 다르면 더 최근 쪽에 알약을 단다. 이외 브랜치 줄은 그 줄의 마지막 커밋에(없으면 맨 앞).
    final tips = <int, int>{};
    for (final b in laneHistory.branches) {
      final lane = layout.lanes.indexOf(b.name), col = column[b.tip];
      if (lane >= 0 && col != null && col > (tips[lane] ?? -1)) tips[lane] = col;
    }
    final otherIndex = layout.lanes.indexOf(otherLane);
    if (otherIndex >= 0) {
      tips[otherIndex] = 0;
      for (final d in layout.dots) {
        if (d.lane == otherIndex && d.column > tips[otherIndex]!) tips[otherIndex] = d.column;
      }
    }
    final selectedLane = widget.selected == null ? -1 : layout.lanes.indexOf(widget.selected!);
    final currentLane = h.current == null ? -1 : layout.lanes.indexOf(h.current!);
    final sticky = stickyLaneCount(layout.lanes);
    final z = _c.zoom;
    final contentHeight = layout.lanes.length * _row + _axis;
    final viewHeight = contentHeight * z < widget.maxHeight ? contentHeight * z : widget.maxHeight;
    _lanes = layout.lanes;
    _tips = tips;
    _viewHeight = viewHeight;
    // 목록에서 새로 올린 줄이 있으면 그 줄이 보이게 스크롤한다(그래프마다 한 번)
    if (_c.revealSerial != _seenReveal) {
      _seenReveal = _c.revealSerial;
      final name = _c.revealName;
      if (name != null) WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(name));
    }
    // 카드가 그래프보다 넓으면 띠와 선이 카드 끝까지 닿게 폭을 맞춘다(확대 전 좌표 기준)
    return LayoutBuilder(builder: (context, box) {
      final width = max(h.commits.length * _col + _tail, (box.maxWidth - 28) / z);
      Widget pill(int lane, Widget child) => Positioned(left: _at(lane, tips[lane]!).dx + 16, top: _at(lane, tips[lane]!).dy - 12, child: lane < sticky ? _stuck(child) : child);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
        Container(
          decoration: BoxDecoration(color: _bg, borderRadius: BorderRadius.circular(14)),
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
            SizedBox(
              height: viewHeight,
              child: Stack(children: [
                Positioned.fill(
                  child: ScrollbarTheme(
                    data: ScrollbarThemeData(thumbColor: WidgetStatePropertyAll(Colors.white.withValues(alpha: .35))),
                    child: Scrollbar(
                      controller: _vscroll,
                      thumbVisibility: contentHeight * z > viewHeight,
                      child: SingleChildScrollView(
                        controller: _vscroll,
                        child: SingleChildScrollView(
                          controller: _scroll,
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: width * z,
                            height: contentHeight * z,
                            // Ctrl/Cmd+휠, 트랙패드 핀치로 확대·축소
                            child: Listener(
                              onPointerSignal: (e) {
                                if (e is PointerScrollEvent && (HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed)) {
                                  GestureBinding.instance.pointerSignalResolver.register(e, (_) => _c.setZoom(_c.zoom * (e.scrollDelta.dy < 0 ? 1.1 : 1 / 1.1)));
                                }
                              },
                              onPointerPanZoomStart: (_) => _pinchBase = _c.zoom,
                              onPointerPanZoomUpdate: (e) => _c.setZoom(_pinchBase * e.scale),
                              // 배율만큼 늘려 그린다. 눌러 보는 위치도 같이 변환된다.
                              child: FittedBox(
                                fit: BoxFit.fill,
                                alignment: Alignment.topLeft,
                                child: SizedBox(
                                  width: width,
                                  height: contentHeight,
                                  child: Stack(children: [
                                    CustomPaint(size: Size(width, contentHeight), painter: _GraphPainter(layout, h.commits, tips, selectedLane, _color)),
                                    // 일반 줄의 알약. 세로로 넘기면 고정 줄 가림판 밑으로 들어간다
                                    for (final lane in tips.keys)
                                      if (lane >= sticky) pill(lane, _pill(layout, lane, others)),
                                    // 지금 보고 있는 브랜치의 마지막 커밋 아래에 표시
                                    if (currentLane >= sticky && tips.containsKey(currentLane))
                                      Positioned(left: _at(currentLane, tips[currentLane]!).dx - 46, top: _at(currentLane, tips[currentLane]!).dy + 14, child: _currentTag()),
                                    // 세로로 넘겼을 때만: 위쪽 고정 줄 자리를 불투명하게 가리고, 그 위에 고정 줄(선·점)을 다시 그린다
                                    if (sticky > 0)
                                      Positioned(
                                        left: 0,
                                        top: 0,
                                        child: ListenableBuilder(
                                          listenable: _vscroll,
                                          builder: (context, _) {
                                            final shift = _vscroll.hasClients && _vscroll.offset > 0 ? _vscroll.offset / z : 0.0;
                                            if (shift <= 0) return const SizedBox.shrink();
                                            return Transform.translate(
                                              offset: Offset(0, shift),
                                              child: SizedBox(
                                                width: width,
                                                height: sticky * _row,
                                                child: Stack(children: [
                                                  const Positioned.fill(child: ColoredBox(color: _bg)),
                                                  Positioned.fill(child: CustomPaint(painter: _GraphPainter(layout, h.commits, tips, selectedLane, _color, topOnly: sticky))),
                                                ]),
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                    // 고정 줄의 알약(항상 가림판 위)
                                    for (final lane in tips.keys)
                                      if (lane < sticky) pill(lane, _pill(layout, lane, others)),
                                    if (currentLane >= 0 && currentLane < sticky && tips.containsKey(currentLane))
                                      Positioned(left: _at(currentLane, tips[currentLane]!).dx - 46, top: _at(currentLane, tips[currentLane]!).dy + 14, child: _stuck(_currentTag())),
                                  ]),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // 가로로 밀려 고정 줄(main·dev)의 알약이 왼쪽으로 나가기 시작하면, 같은 알약이 왼쪽에 따라온다(잔해도 가려진다)
                for (var lane = 0; lane < sticky; lane++)
                  if (tips.containsKey(lane))
                    Positioned(
                      left: 0,
                      top: (_at(lane, 0).dy - 12) * z,
                      child: ListenableBuilder(
                        listenable: _scroll,
                        builder: (context, _) {
                          final off = _scroll.hasClients ? _scroll.offset : 0.0;
                          if (off <= (_at(lane, tips[lane]!).dx + 16) * z) return const SizedBox.shrink();
                          return Transform.scale(
                            scale: z,
                            alignment: Alignment.topLeft,
                            child: KeyedSubtree(key: ValueKey('sticky-${layout.lanes[lane]}'), child: _pill(layout, lane, others)),
                          );
                        },
                      ),
                    ),
                // 카드 오른쪽 위: 확대·축소와 전체 화면
                Positioned(top: 0, right: 14, child: _controls()),
              ]),
            ),
            // 줄이 많아 `이외 브랜치` 줄이 스크롤 밖으로 밀려도 목록을 열 수 있게, 스크롤 영역 밖에 버튼을 둔다
            if (others.isNotEmpty) Align(alignment: Alignment.centerLeft, child: _othersToggle(others.length)),
          ]),
        ),
        if (_c.showOthers && others.isNotEmpty) _othersList(others, h),
      ]);
    });
  }

  /// 카드 오른쪽 위 조작: `− 100% ＋` 확대·축소(퍼센트를 누르면 원래 크기)와, 있으면 [전체 화면] 아이콘.
  Widget _controls() {
    final bar = BoxDecoration(color: const Color(0xE6232836), borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.white.withValues(alpha: .10)));
    return Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
      Container(
        decoration: bar,
        padding: const EdgeInsets.all(2),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          _IconBtn(key: const ValueKey('zoom-out'), icon: Icons.remove, tooltip: '축소', onTap: _c.canZoomOut ? _c.zoomOut : null),
          _Tappable(
            key: const ValueKey('zoom-reset'),
            onTap: _c.zoom == 1 ? null : _c.resetZoom,
            tooltip: '원래 크기로',
            builder: (context, hovered, pressed) => Container(
              width: 46,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: pressed ? Colors.white.withValues(alpha: .22) : (hovered ? Colors.white.withValues(alpha: .13) : Colors.transparent), borderRadius: BorderRadius.circular(8)),
              child: Text('${(_c.zoom * 100).round()}%', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFD5DBE8))),
            ),
          ),
          _IconBtn(key: const ValueKey('zoom-in'), icon: Icons.add, tooltip: '확대', onTap: _c.canZoomIn ? _c.zoomIn : null),
        ]),
      ),
      if (widget.onFullscreen != null)
        Container(decoration: bar, padding: const EdgeInsets.all(2), child: _IconBtn(key: const ValueKey('graph-fullscreen'), icon: Icons.open_in_full, tooltip: '전체 화면으로 보기', onTap: widget.onFullscreen)),
    ]);
  }

  Widget _currentTag() => Container(
        height: 20,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: const Color(0x292DD4BF), borderRadius: BorderRadius.circular(10)),
        child: const Text('지금 내 브랜치', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Color(0xFF7CE8D8))),
      );
}

class _GraphPainter extends CustomPainter {
  _GraphPainter(this.layout, this.commits, this.tips, this.selectedLane, this.laneColor, {this.topOnly});

  final GraphLayout layout;
  final List<GraphCommit> commits;

  /// 줄 번호 → 그 줄 끝 칸.
  final Map<int, int> tips;
  final int selectedLane;
  final Color Function(GraphLayout layout, int lane) laneColor;

  /// 값이 있으면 위쪽 그 줄 수만 그린다(날짜 눈금 제외). 세로로 넘겼을 때 맨 위에 붙이는 `main`·`dev` 줄을 따로 그릴 때 쓴다.
  final int? topOnly;

  Color _color(int lane) => laneColor(layout, lane);
  static Offset _at(int lane, int column) => _BranchGraphState._at(lane, column);

  @override
  void paint(Canvas canvas, Size size) {
    final lanes = topOnly ?? layout.lanes.length;
    _bands(canvas, size.width, lanes);
    _edges(canvas, lanes);
    _dots(canvas, lanes);
    if (topOnly == null) _paintDates(canvas, layout.lanes.length * _row, size.width);
  }

  /// 한 줄 건너 옅은 띠(위쪽 [lanes] 줄만).
  void _bands(Canvas canvas, double width, int lanes) {
    final band = Paint()..color = const Color(0x06FFFFFF);
    for (var lane = 0; lane < lanes; lane += 2) {
      canvas.drawRect(Rect.fromLTWH(0, lane * _row, width, _row), band);
    }
  }

  /// 선(양 끝이 모두 위쪽 [lanes] 줄 안인 것만).
  void _edges(Canvas canvas, int lanes) {
    for (final e in layout.edges) {
      if (e.fromLane >= lanes || e.toLane >= lanes) continue;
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
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  /// 점(위쪽 [lanes] 줄만).
  void _dots(Canvas canvas, int lanes) {
    for (final d in layout.dots) {
      if (d.lane >= lanes) continue;
      final p = _at(d.lane, d.column), color = _color(d.lane);
      if (tips[d.lane] == d.column) {
        // 줄 끝: 꽉 찬 점. 고른 줄이면 후광을 둔다
        if (d.lane == selectedLane) canvas.drawCircle(p, 13, Paint()..color = color.withValues(alpha: .18));
        canvas.drawCircle(p, 7.5, Paint()..color = color);
        canvas.drawCircle(p, 7.5, Paint()..color = _bg..style = PaintingStyle.stroke..strokeWidth = 2.5);
      } else if (d.merge) {
        // 합친 지점: 도넛
        canvas.drawCircle(p, 7, Paint()..color = color);
        canvas.drawCircle(p, 2.7, Paint()..color = _bg);
      } else {
        // 커밋: 속 빈 점
        canvas.drawCircle(p, 5, Paint()..color = _bg);
        canvas.drawCircle(p, 5, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 2.5);
      }
    }
  }

  /// 아래 날짜 눈금: 날이 바뀌는 칸에 M/D, 앞 글자와 2칸 이상 떨어질 때만, 마지막 칸이 오늘이면 '오늘'.
  void _paintDates(Canvas canvas, double top, double width) {
    final now = DateTime.now();
    final base = top + 4;
    canvas.drawLine(Offset(0, base), Offset(width, base), Paint()..color = const Color(0xFF2A3040)..strokeWidth = 1.5);
    bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
    void label(String text, int column) {
      final x0 = column * _col + _col / 2;
      canvas.drawLine(Offset(x0, base - 3), Offset(x0, base + 3), Paint()..color = const Color(0xFF3A4152)..strokeWidth = 1.5);
      final tp = TextPainter(text: TextSpan(text: text, style: const TextStyle(fontSize: 11, color: _axisColor)), textDirection: TextDirection.ltr)..layout();
      final x = (x0 - tp.width / 2).clamp(0.0, (commits.length * _col - tp.width).clamp(0.0, double.infinity)); // 칸이 글자보다 좁아도 던지지 않게
      tp.paint(canvas, Offset(x, base + 8));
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
  bool shouldRepaint(_GraphPainter old) => old.layout != layout || old.selectedLane != selectedLane || old.topOnly != topOnly;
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
