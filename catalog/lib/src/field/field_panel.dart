import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/ui.dart';

import 'field_data.dart';
import 'field_lineup.dart';
import 'field_motion.dart';

/// 운동장 레인 하나에 세울 프로젝트(목업 v2 홈 오른쪽).
enum FieldPose {
  /// 달리는 중: 실행 중.
  run,

  /// 넘어짐: 마지막 실행 실패.
  fallen,

  /// 출발선 대기: 중지.
  wait,

  /// 빈 레인: 실행 방법 없음.
  empty,
}

class FieldRunner {
  const FieldRunner({required this.name, required this.status, required this.pose, this.crowd = false, this.projectId});

  /// 누르면 열 프로젝트. "외 n개" 묶음은 여러 프로젝트라 null.
  final String? projectId;

  final String name;

  /// 이름표 둘째 줄. 예: `실행 중 · 1/1`, `실패 · 원인 보기`
  final String status;
  final FieldPose pose;

  /// 레인이 모자라 여러 프로젝트를 한 레인에 묶었다("외 n개"). 캐릭터 셋을 겹쳐 그린다.
  final bool crowd;
}

/// 홈 오른쪽 "운동장": 프로젝트 상태를 픽셀 캐릭터로 보여 준다. 레인 4개 + 벤치(오래된 프로젝트).
///
/// 그림만으로 구분하지 않게 이름표에 상태 글자를 함께 쓴다.
class FieldPanel extends StatefulWidget {
  const FieldPanel({super.key, required this.lineup, this.narrow = false, this.onOpen, this.width = defaultWidth, this.onWidthChanged, this.extraActions = const []});

  static const defaultWidth = 300.0;
  static const minWidth = 240.0;
  static const maxWidth = 420.0;

  /// 접으면 운동장 아이콘 아래에, 펼치면 머리 오른쪽(숨기기 앞)에 놓을 버튼들(예: 프로젝트 화면의 폴더 아이콘).
  final List<Widget> extraActions;

  /// 레인·벤치의 캐릭터를 누르면 그 프로젝트 ID 로 부른다. null 이면 누를 수 없다.
  final void Function(String projectId)? onOpen;

  /// 펼쳤을 때 폭. 왼쪽 경계를 끌어 [minWidth]~[maxWidth] 사이로 바꾼다.
  final double width;

  /// 끌기를 마치면 정한 폭으로 부른다(저장용).
  final void Function(double width)? onWidthChanged;

  /// 레인(앞의 4개만 그린다)·벤치·전광판 숫자.
  final FieldLineup lineup;

  /// 창이 좁아 목록 칸이 모자라면 true. 접힌 채로 시작하고, 넓어지면 펼친다.
  /// 사용자가 직접 접거나 펼친 것은 넓고 좁음이 바뀔 때까지 지킨다.
  final bool narrow;

  @override
  State<FieldPanel> createState() => _FieldPanelState();
}

class _FieldPanelState extends State<FieldPanel> {
  /// 사용자가 직접 고른 접힘. null 이면 [FieldPanel.narrow] 를 따른다.
  bool? _userHidden;
  bool get _hidden => _other?.value != null || (_userHidden ?? widget.narrow);

  /// 같은 자리를 쓰는 다른 패널(사용량). 열리면 운동장을 접는다.
  ValueNotifier<Widget?>? _other;

  void _onOther() {
    if (!mounted) return;
    if (_other?.value != null) _userHidden = true;
    setState(() {});
    _syncTimer();
  }

  /// 끄는 동안의 폭. 부모가 새 폭을 주면 그걸 따른다.
  late double _width = widget.width.clamp(FieldPanel.minWidth, FieldPanel.maxWidth);

  /// 지금 장면 번호. 그림만 다시 그리게 [CustomPaint] 에 바로 넘긴다(화면 전체는 다시 만들지 않는다).
  final _frame = ValueNotifier<int>(0);
  Timer? _timer;

  /// 접었거나 "애니메이션 줄이기"를 켰으면 타이머를 돌리지 않는다(멈춘 그림 그대로).
  void _syncTimer() {
    final animate = !_hidden && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false) && TickerMode.valuesOf(context).enabled;
    if (animate && _timer == null) {
      _timer = Timer.periodic(const Duration(milliseconds: 1000 ~/ fieldFramesPerSecond), (_) => _frame.value = (_frame.value + 1) % fieldFrameCount);
    } else if (!animate && _timer != null) {
      _timer!.cancel();
      _timer = null;
      _frame.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final other = TitleBarScope.of(context)?.panel;
    if (other != _other) {
      _other?.removeListener(_onOther);
      _other = other?..addListener(_onOther);
    }
    _syncTimer();
  }

  @override
  void didUpdateWidget(FieldPanel old) {
    super.didUpdateWidget(old);
    if (old.width != widget.width) _width = widget.width.clamp(FieldPanel.minWidth, FieldPanel.maxWidth);
    if (old.narrow != widget.narrow) {
      _userHidden = null;
      _syncTimer();
    }
  }

  void _setHidden(bool hidden) {
    if (!hidden) _other?.value = null;
    setState(() => _userHidden = hidden);
    _syncTimer();
  }

  @override
  void dispose() {
    _other?.removeListener(_onOther);
    _timer?.cancel();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strip = SideStrip(children: [
      IconButton(
        tooltip: _hidden ? '운동장 보기' : '운동장 접기',
        isSelected: !_hidden,
        onPressed: () => _setHidden(!_hidden),
        icon: Icon(Icons.stadium_outlined, size: 20, color: _hidden ? C.navMuted : Colors.white),
      ),
      ...widget.extraActions,
    ]);
    if (_hidden) return strip;
    final lanes = widget.lineup.lanes.take(fieldLaneCount).toList();
    final bench = widget.lineup.bench;
    final waiting = widget.lineup.waiting;
    final score = widget.lineup.score;
    final panel = Container(
      width: _width,
      color: const Color(0xFF1C1E24),
      child: Stack(children: [
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          height: 44,
          padding: const EdgeInsets.only(left: 16, right: 6),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF2E323C)))),
          child: Row(children: [
            const Expanded(
              child: Text.rich(TextSpan(children: [
                TextSpan(text: '운동장 ', style: TextStyle(fontWeight: FontWeight.w600)),
                TextSpan(text: '· 실시간', style: TextStyle(color: C.navMuted)),
              ]), style: TextStyle(fontSize: 13, color: Color(0xFFE6E8EC))),
            ),
            IconButton(
              tooltip: '운동장 숨기기',
              onPressed: () => _setHidden(true),
              icon: const Icon(Icons.chevron_right, size: 18, color: C.navMuted),
            ),
          ]),
        ),
        // 창이 낮아도 넘치지 않게 남은 높이에 맞춰 줄인다(1280×720 에서 24px 넘쳤다).
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: Semantics(
              label: '운동장 $score: ${[for (final l in lanes) '${l.name} ${l.status}', if (waiting case (final n, final s)?) '$n $s', if (bench case (final n, final s)?) '$n $s'].join(', ')}',
              child: AspectRatio(
                aspectRatio: 90 / 200,
                child: LayoutBuilder(
                  builder: (context, box) => Stack(children: [
                    Positioned.fill(child: CustomPaint(key: const ValueKey('field-paint'), painter: FieldPainter(lanes, bench, score, _frame, waiting: waiting))),
                    ..._tapTargets(lanes, box.maxWidth / 90),
                  ]),
                ),
              ),
            ),
          ),
        ),
        ]),
        // 왼쪽 경계를 끌어 폭을 바꾼다.
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: 6,
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeLeftRight,
            child: GestureDetector(
              key: const ValueKey('field-resize'),
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: (d) => setState(() => _width = (_width - d.delta.dx).clamp(FieldPanel.minWidth, FieldPanel.maxWidth)),
              onHorizontalDragEnd: (_) => widget.onWidthChanged?.call(_width),
            ),
          ),
        ),
      ]),
    );
    return Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [panel, strip]);
  }

  /// 레인마다·벤치에 투명 버튼을 얹는다(그림 위 같은 자리). 키보드·화면 읽기 프로그램에서도 버튼으로 잡힌다.
  List<Widget> _tapTargets(List<FieldRunner> lanes, double scale) {
    final open = widget.onOpen;
    if (open == null) return const [];
    Widget target(Rect grid, String name, String id) => Positioned.fromRect(
          rect: Rect.fromLTWH(grid.left * scale, grid.top * scale, grid.width * scale, grid.height * scale),
          child: Tooltip(
            message: '$name 열기',
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: ValueKey('field-open-$id'),
                onTap: () => open(id),
                hoverColor: const Color(0x14FFFFFF),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );
    return [
      for (final (i, lane) in lanes.indexed)
        if (lane.projectId case final id?) target(FieldPainter.laneRect(i), lane.name, id),
      if ((widget.lineup.bench, widget.lineup.benchProjectId) case ((final name, _), final id?)) target(FieldPainter.benchRect, name, id),
    ];
  }
}

/// 운동장 그림. 장면 번호([frame])가 바뀔 때마다 다시 그린다.
@visibleForTesting
class FieldPainter extends CustomPainter {
  FieldPainter(this.lanes, this.bench, this.score, this.frame, {this.waiting}) : super(repaint: frame);

  final List<FieldRunner> lanes;
  final (String, String)? bench;
  final (String, String)? waiting;
  final String score;

  /// 장면 번호. 바뀌면 다시 그린다.
  final ValueListenable<int> frame;

  static const _trackTop = 52.0; // 트랙(파란 칸) 위·아래 y
  static const _trackBottom = 148.0;
  static const _laneGap = (_trackBottom - _trackTop) / fieldLaneCount;

  /// 레인 [i] 의 자리(격자 단위). 번호 칸(왼쪽 12)은 빼고 누르는 자리로 쓴다.
  static Rect laneRect(int i) => Rect.fromLTWH(13, _trackTop + i * _laneGap + 1, 77, _laneGap - 1);

  /// 벤치(조는 캐릭터와 이름표) 자리.
  static const benchRect = Rect.fromLTWH(10, 152, 75, 30);

  /// 그림마다 원래 그려진 맨 위 y 와 높이. 레인 한가운데로 옮길 때 쓴다.
  static final _spriteBox = {
    for (final pose in FieldPose.values)
      pose: () {
        final s = fieldSprite(pose, 0);
        final top = s.map((r) => r.$2).reduce(min);
        return (top, s.map((r) => r.$2 + r.$4).reduce(max) - top);
      }(),
  };
  static const _barColor = {
    FieldPose.run: Color(0xFF3DBE6B),
    FieldPose.fallen: Color(0xFFE5484D),
    FieldPose.wait: Color(0xFF9AA1AD),
    FieldPose.empty: Color(0xFF5B6270),
  };
  static const _statusColor = {
    FieldPose.run: Color(0xFF7FD69B),
    FieldPose.fallen: Color(0xFFFF8A80),
    FieldPose.wait: Color(0xFFC9CDD4),
    FieldPose.empty: Color(0xFF9AA1AD),
  };

  void _rects(Canvas canvas, List<PixelRect> rects, {double dx = 0, double dy = 0, double opacity = 1}) {
    final paint = Paint()..isAntiAlias = false;
    for (final (x, y, w, h, c) in rects) {
      final color = Color(c);
      canvas.drawRect(Rect.fromLTWH(x + dx, y + dy, w, h), paint..color = color.withValues(alpha: color.a * opacity));
    }
  }

  /// 격자 단위 글자. [maxWidth] 를 넘으면 말줄임.
  double _text(Canvas canvas, String text, Offset at, double size, Color color, {FontWeight weight = FontWeight.w700, double maxWidth = 40, bool center = false}) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: TextStyle(fontFamily: bodyFont, fontSize: size, fontWeight: weight, color: color, height: 1)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    tp.paint(canvas, center ? at - Offset(tp.width / 2, 0) : at);
    return tp.width;
  }

  void _label(Canvas canvas, double x, double y, String name, String status, Color bar, Color statusColor) {
    double width(String t, double size, FontWeight weight) => (TextPainter(
          text: TextSpan(text: t, style: TextStyle(fontFamily: bodyFont, fontSize: size, fontWeight: weight, height: 1)),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: 34))
            .width;
    // 상태 글자("중지 2 · 방법 없음 1")가 이름보다 길 때도 상자 안에 들어가게 둘 중 긴 쪽에 맞춘다.
    final w = (max(width(name, 3.1, FontWeight.w700), width(status, 2.7, FontWeight.w600)) + 3.6).clamp(14.0, 33.0);
    canvas.drawRect(Rect.fromLTWH(x, y, w, 8.5), Paint()..color = const Color(0xE016181D));
    canvas.drawRect(Rect.fromLTWH(x, y, 0.8, 8.5), Paint()..color = bar);
    _text(canvas, name, Offset(x + 1.8, y + 0.9), 3.1, Colors.white, maxWidth: w - 2.4);
    _text(canvas, status, Offset(x + 1.8, y + 4.8), 2.7, statusColor, weight: FontWeight.w600, maxWidth: 34);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 90);
    canvas.clipRect(const Rect.fromLTWH(0, 0, 90, 200));
    _rects(canvas, fieldBackground);
    _text(canvas, '포폴링 운동장', const Offset(45, 4.6), 3, const Color(0xFFFFD27A), center: true);
    _text(canvas, score, const Offset(45, 8.9), 2.6, const Color(0xFF7FD69B), weight: FontWeight.w600, center: true, maxWidth: 32);
    _text(canvas, '포폴링 코치', const Offset(18.8, 44.2), 3.1, Colors.white);
    _text(canvas, '지켜보는 중', const Offset(18.8, 48.1), 2.7, C.navMuted, weight: FontWeight.w600);
    if (waiting case (final name, final status)?) {
      _label(canvas, 56, 43, name, status, _barColor[FieldPose.wait]!, _statusColor[FieldPose.wait]!);
    }
    final line = Paint()..color = const Color(0xFFF4E9E2);
    for (var i = 0; i < fieldLaneCount; i++) {
      final top = _trackTop + i * _laneGap;
      if (i > 0) canvas.drawRect(Rect.fromLTWH(0, top, 90, 1), line);
      _text(canvas, '${i + 1}', Offset(4.8, top + _laneGap / 2 - 1.8), 3.6, const Color(0xB3F4E9E2));
    }
    for (final (i, lane) in lanes.indexed) {
      final top = _trackTop + i * _laneGap;
      final (spriteTop, spriteH) = _spriteBox[lane.pose]!;
      final dy = top + max(0.5, (_laneGap - spriteH) / 2) - spriteTop;
      final sprite = fieldSprite(lane.pose, frame.value);
      if (lane.crowd) {
        _rects(canvas, sprite, dx: -12, dy: dy, opacity: 0.45);
        _rects(canvas, sprite, dx: -6, dy: dy, opacity: 0.7);
      }
      _rects(canvas, sprite, dy: dy);
      _label(canvas, 56, top + (_laneGap - 8.5) / 2, lane.name, lane.status, _barColor[lane.pose]!, _statusColor[lane.pose]!);
    }
    if (bench case (final name, final status)?) {
      _rects(canvas, spriteSleep);
      // z 두 개가 위로 떠오르며 흐려진다.
      final [(rise1, alpha1), (rise2, alpha2)] = fieldSleepZs(frame.value);
      _text(canvas, 'z', Offset(32, 160.5 - rise1), 4, Colors.white.withValues(alpha: alpha1));
      _text(canvas, 'z', Offset(36, 157.3 - rise2), 3, Colors.white.withValues(alpha: alpha2));
      _label(canvas, 52, 156, name, status, const Color(0xFFB7791F), const Color(0xFFE0B36A));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(FieldPainter old) => old.lanes != lanes || old.bench != bench || old.waiting != waiting || old.score != score;
}
