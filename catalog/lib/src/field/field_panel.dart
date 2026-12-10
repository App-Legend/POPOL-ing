import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/ui.dart';

import 'field_art.dart';
import 'field_lineup.dart';
import 'field_motion.dart';

/// 운동장 레인 하나에 세울 프로젝트.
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

  /// 레인이 모자라 여러 프로젝트를 한 레인에 묶었다("외 n개"). 선수 셋을 겹쳐 그린다.
  final bool crowd;
}

/// 홈 오른쪽 "운동장"(낮 경기장, #216): 프로젝트 상태를 도트 선수로 보여 준다.
/// 레인 4개(넘어짐·달리는 중) + 잔디 출발 대기 + 벤치(오래된 프로젝트) + 코치.
///
/// 그림만으로 구분하지 않게 이름표에 상태 글자를 함께 쓴다. 이름표·전광판은 그림이 아니라 글자 위젯이다.
class FieldPanel extends StatefulWidget {
  const FieldPanel({super.key, required this.lineup, this.narrow = false, this.onOpen, this.width = defaultWidth, this.onWidthChanged, this.extraActions = const []});

  static const defaultWidth = 300.0;
  static const minWidth = 240.0;
  static const maxWidth = 420.0;

  /// 접으면 운동장 아이콘 아래에, 펼치면 머리 오른쪽(숨기기 앞)에 놓을 버튼들(예: 프로젝트 화면의 폴더 아이콘).
  final List<Widget> extraActions;

  /// 레인·벤치의 선수나 이름표를 누르면 그 프로젝트 ID 로 부른다. null 이면 누를 수 없다.
  final void Function(String projectId)? onOpen;

  /// 펼쳤을 때 폭. 왼쪽 경계를 끌어 [minWidth]~[maxWidth] 사이로 바꾼다.
  final double width;

  /// 끌기를 마치면 정한 폭으로 부른다(저장용).
  final void Function(double width)? onWidthChanged;

  /// 레인(앞의 [fieldLaneCount] 개만 그린다)·출발 대기·벤치·전광판 숫자.
  final FieldLineup lineup;

  /// 창이 좁아 목록 칸이 모자라면 true. 접힌 채로 시작하고, 넓어지면 펼친다.
  /// 사용자가 직접 접거나 펼친 것은 넓고 좁음이 바뀔 때까지 지킨다.
  final bool narrow;

  @override
  State<FieldPanel> createState() => _FieldPanelState();
}

const _panelColor = Color(0xFF1C1E24);

/// 이름표 상태 글자 색(앱의 상태 색과 같은 계열).
const _runColor = Color(0xFF7FD69B);
const _failColor = Color(0xFFFF8A80);
const _waitColor = Color(0xFFC9CDD4);
const _mutedColor = Color(0xFF9AA1AD);

/// 이름표 높이(두 줄). 자리를 잡을 때 쓴다.
const _plateHeight = 44.0;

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

  /// 운동장 시계. 그림만 다시 그리게 [CustomPaint] 에 바로 넘긴다(화면 전체는 다시 만들지 않는다).
  final _tick = ValueNotifier<int>(0);
  Timer? _timer;

  /// 그림. 다 읽기 전에는 null 이고, 그동안은 글자(이름표·전광판)만 보인다.
  FieldArt? _art;
  bool _loading = false;

  /// 접었거나 "애니메이션 줄이기"를 켰으면 시계를 돌리지 않는다(멈춘 그림 그대로).
  void _syncTimer() {
    final animate = !_hidden && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false) && TickerMode.valuesOf(context).enabled;
    if (animate && _timer == null) {
      _timer = Timer.periodic(const Duration(milliseconds: 1000 ~/ fieldTicksPerSecond), (_) => _tick.value++);
    } else if (!animate && _timer != null) {
      _timer!.cancel();
      _timer = null;
      _tick.value = 0;
    }
  }

  void _loadArt() {
    if (_loading) return;
    _loading = true;
    FieldArt.load(DefaultAssetBundle.of(context)).then(
      (art) {
        if (mounted) {
          setState(() => _art = art);
        } else {
          art.dispose();
        }
      },
      // 그림을 못 읽어도 이름표·전광판 글자는 그대로 보인다.
      onError: (Object error, StackTrace stack) => debugPrint('운동장 그림을 읽지 못했어요: $error'),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadArt();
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
    _tick.dispose();
    _art?.dispose();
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
    final lineup = widget.lineup;
    final lanes = lineup.lanes.take(fieldLaneCount).toList();
    final bench = lineup.bench;
    final waiting = lineup.waiting;
    final panel = Container(
      width: _width,
      color: _panelColor,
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
          // 그림은 남은 칸을 빈칸 없이 채운다([fieldLayout]): 길면 잔디를 늘리고, 짧으면 줄여 가운데에 두고 양옆을 채운다.
          Expanded(
            child: LayoutBuilder(builder: (context, box) {
              final layout = fieldLayout(box.biggest);
              final s = layout.scale;
              return Semantics(
                label: '운동장 ${lineup.score}: ${[for (final l in lanes) '${l.name} ${l.status}', if (waiting case (final n, final st)?) '$n $st', if (bench case (final n, final st)?) '$n $st'].join(', ')}',
                child: Stack(children: [
                  // 그림(양옆 채우기 포함)은 칸 전체에 그린다
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        key: const ValueKey('field-paint'),
                        painter: FieldPainter(lanes, lineup.waitingCount, bench != null, _art, _tick),
                      ),
                    ),
                  ),
                  // 이름표·누를 자리는 그림 좌표(가운데 둔 그림 안)에 얹는다
                  Positioned(
                    left: layout.left,
                    top: 0,
                    width: fieldArtWidth * s,
                    height: layout.height * s,
                    child: Stack(children: [
                      ..._labels(lineup, lanes, s, layout.height),
                      ..._tapTargets(lanes, s, layout.height),
                    ]),
                  ),
                ]),
              );
            }),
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

  /// 전광판 글자와 이름표. 그림 좌표([s] 배, 그림 높이 [h])에 얹는다. 글자 크기는 그림을 따라 줄지 않는다(읽히게).
  /// 벤치·코치는 그림 바닥에 붙어 있어서 바닥([h])에서 잰다.
  List<Widget> _labels(FieldLineup lineup, List<FieldRunner> lanes, double s, double h) {
    Widget at(double left, double top, double width, Widget child) => Positioned(left: left, top: top, width: width, child: ExcludeSemantics(child: child));
    final benchTop = (h - 59) * s;
    return [
      // 전광판(그림의 틀 23,2 크기 60×22 안쪽)
      Positioned(
        left: 25 * s,
        top: 4 * s,
        width: 56 * s,
        height: 18 * s,
        child: ExcludeSemantics(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(mainAxisSize: MainAxisSize.min, spacing: 3, children: [
              const Text('포폴링 운동장', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFFFD27A), height: 1.2)),
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: '${lineup.running}', style: const TextStyle(color: _runColor, fontWeight: FontWeight.w700)),
                  const TextSpan(text: ' 실행 · '),
                  TextSpan(text: '${lineup.fallen}', style: const TextStyle(color: _failColor, fontWeight: FontWeight.w700)),
                  const TextSpan(text: ' 실패 · '),
                  TextSpan(text: '${lineup.waitingCount}', style: const TextStyle(color: _waitColor, fontWeight: FontWeight.w700)),
                  const TextSpan(text: ' 대기'),
                ]),
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: _waitColor, height: 1.2),
              ),
            ]),
          ),
        ),
      ),
      // 레인 이름표: 레인 오른쪽 절반, 레인 한가운데
      for (final (i, lane) in lanes.indexed)
        at(52 * s, (fieldLaneTop + i * fieldLaneHeight) * s + (fieldLaneHeight * s - _plateHeight) / 2, 52 * s,
            _Plate(lane.name, lane.status, lane.pose == FieldPose.fallen ? _failColor : (lane.pose == FieldPose.run ? _runColor : _mutedColor))),
      // 출발 대기: 잔디의 대기 선수 옆. 벤치 이름표와 겹치지 않게 그 위에 둔다.
      if (lineup.waiting case (final name, final status)?) at(52 * s, min((fieldGrassTop + 6) * s, benchTop - _plateHeight - 4), 52 * s, _Plate(name, status, _waitColor)),
      if (lineup.bench case (final name, final status)?) at(54 * s, benchTop, 46 * s, _Plate(name, status, _waitColor)),
      // 코치: 머리(바닥에서 28칸) 위에. 벤치 이름표(x 54~) 앞까지 넓혀 가장 좁은 폭에서도 글자가 잘리지 않게
      at(2 * s, min((h - 46) * s, (h - 28) * s - _plateHeight - 2), 48 * s, const _Plate('포폴링 코치', '지켜보는 중', _mutedColor)),
    ];
  }

  /// 레인마다·벤치에 투명 버튼을 얹는다(선수와 이름표 자리). 키보드·화면 읽기 프로그램에서도 버튼으로 잡힌다.
  List<Widget> _tapTargets(List<FieldRunner> lanes, double s, double h) {
    final open = widget.onOpen;
    if (open == null) return const [];
    Widget target(Rect art, String name, String id) => Positioned.fromRect(
          rect: Rect.fromLTRB(art.left * s, art.top * s, art.right * s, art.bottom * s),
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
        if (lane.projectId case final id?) target(Rect.fromLTWH(11, fieldLaneTop + i * fieldLaneHeight, fieldArtWidth - 11, fieldLaneHeight), lane.name, id),
      if ((widget.lineup.bench, widget.lineup.benchProjectId) case ((final name, _), final id?)) target(Rect.fromLTRB(52, h - 59, 104, h - 4), name, id),
    ];
  }
}

/// 이름표: 남색 판에 이름(굵게)과 상태(색 네모 + 글자). 색만으로 구분하지 않게 글자를 함께 쓴다.
class _Plate extends StatelessWidget {
  const _Plate(this.name, this.status, this.color);

  final String name;
  final String status;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('field-plate'),
        constraints: const BoxConstraints(minHeight: _plateHeight),
        padding: const EdgeInsets.fromLTRB(9, 5, 9, 5),
        decoration: const BoxDecoration(
          color: Color(0xFF1A1C2C),
          border: Border.fromBorderSide(BorderSide(color: Color(0xFF333C57), width: 2)),
          boxShadow: [BoxShadow(color: Color(0x8C08090E), offset: Offset(0, 3))],
        ),
        child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
          Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white, height: 1.2)),
          Row(spacing: 5, children: [
            Container(width: 6, height: 6, color: color),
            Flexible(child: Text(status, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color, height: 1.2))),
          ]),
        ]),
      );
}

/// 운동장 그림: 배경·관중·속도선·그림자·선수. 시계([tick])가 넘어갈 때마다 다시 그린다.
/// 그림([art])을 다 읽기 전에는 아무것도 그리지 않는다(패널 바탕색).
@visibleForTesting
class FieldPainter extends CustomPainter {
  FieldPainter(this.lanes, this.waitingCount, this.hasBench, this.art, this.tick) : super(repaint: tick);

  final List<FieldRunner> lanes;
  final int waitingCount;
  final bool hasBench;
  final FieldArt? art;

  /// 운동장 시계. 바뀌면 다시 그린다.
  final ValueListenable<int> tick;

  /// 겹쳐 달리는 "외 n개" 세 선수: (x, 위로 올림, 팀). 뒤에 선 선수부터 그린다.
  static const _crowd = [(14.0, 2.0, FieldTeam.violet), (21.0, 1.0, FieldTeam.gold), (28.0, 0.0, FieldTeam.teal)];

  @override
  void paint(Canvas canvas, Size size) {
    final art = this.art;
    if (art == null) return;
    final t = tick.value;
    final paint = Paint()
      ..filterQuality = FilterQuality.none
      ..isAntiAlias = false;
    void sprite(FieldSheet sheet, double x, double y, {int offset = 0}) {
      final f = fieldFrame(sheet, t, offset: offset);
      final w = sheet.frameWidth.toDouble(), h = sheet.frameHeight.toDouble();
      canvas.drawImageRect(art.sheet(sheet), Rect.fromLTWH(f * w, 0, w, h), Rect.fromLTWH(x, y, w, h), paint);
    }

    void shadow(double cx, double y, int w) {
      final p = Paint()
        ..color = fieldShadowColor(y)
        ..isAntiAlias = false;
      for (final r in fieldShadowRects(cx, y, w)) {
        canvas.drawRect(r, p);
      }
    }

    final layout = fieldLayout(size);
    if (layout.scale <= 0) return;
    final h = layout.height;
    canvas.save();
    canvas.translate(layout.left, 0);
    canvas.scale(layout.scale);
    if (layout.left > 0) {
      // 양옆: 배경 맨 가장자리 한 줄을 늘려 하늘·관중석·트랙·잔디가 이어져 보이게 채운다
      final side = layout.left / layout.scale;
      canvas.drawImageRect(art.background, const Rect.fromLTWH(0, 0, 1, fieldArtHeight), Rect.fromLTWH(-side, 0, side, fieldArtHeight), paint);
      canvas.drawImageRect(art.background, const Rect.fromLTWH(fieldArtWidth - 1, 0, 1, fieldArtHeight), Rect.fromLTWH(fieldArtWidth, 0, side, fieldArtHeight), paint);
    }
    canvas.clipRect(Rect.fromLTWH(0, 0, fieldArtWidth, h));
    // 배경: 위(출발 대기 자리까지)는 위에, 아래(벤치·코치 자리)는 바닥에 붙이고, 사이는 잔디 조각을 이어 붙인다
    const bottom = fieldArtHeight - fieldGrassSplit;
    canvas.drawImageRect(art.background, const Rect.fromLTWH(0, 0, fieldArtWidth, fieldGrassSplit), const Rect.fromLTWH(0, 0, fieldArtWidth, fieldGrassSplit), paint);
    for (var y = fieldGrassSplit; y < h - bottom; y += fieldGrassTileHeight) {
      canvas.drawImage(art.grass, Offset(0, y), paint);
    }
    canvas.drawImageRect(art.background, const Rect.fromLTWH(0, fieldGrassSplit, fieldArtWidth, bottom), Rect.fromLTWH(0, h - bottom, fieldArtWidth, bottom), paint);
    sprite(fieldCrowdSheet, 0, 16);

    for (final (i, lane) in lanes.indexed) {
      final top = fieldLaneTop + i * fieldLaneHeight;
      final feet = fieldFeetTop(i);
      final ground = feet + 27;
      if (lane.pose == FieldPose.run) {
        // 속도선: 출발선(x 11)부터 결승선 앞(x 101)까지 왼쪽으로 흐른다.
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(11, top, 90, fieldLaneHeight));
        final tile = fieldSpeedSheet.frameWidth.toDouble();
        for (var x = 11 - fieldSpeedShift(t); x < 101; x += tile) {
          canvas.drawImage(art.sheet(fieldSpeedSheet), Offset(x, top), paint);
        }
        canvas.restore();
      }
      switch ((lane.pose, lane.crowd)) {
        case (FieldPose.run, true):
          for (final (x, _, _) in _crowd) {
            shadow(x + 12, ground, 9);
          }
          for (final (k, (x, lift, team)) in _crowd.indexed) {
            sprite(fieldRunSheets[team]!, x, feet - lift, offset: k * 2);
          }
        case (FieldPose.run, false):
          shadow(38, ground, 9);
          sprite(fieldRunSheets[fieldTeamOf(lane.projectId ?? lane.name)]!, 26, feet);
        case (FieldPose.fallen, true):
          for (final (k, x) in [6.0, 36.0].indexed) {
            shadow(x + 14, ground, 18);
            sprite(fieldDazedSheet, x, feet, offset: k * 2);
          }
        case (FieldPose.fallen, false):
          shadow(26, ground, 18);
          sprite(fieldDazedSheet, 12, feet);
        case _:
          break; // 레인에는 넘어짐·달리는 중만 선다
      }
    }

    // 잔디 출발 대기: 많아야 둘
    for (final (k, x) in [14.0, 28.0].take(min(waitingCount, 2)).indexed) {
      const y = fieldGrassTop + 4;
      shadow(x + 11, y + 27, 9);
      sprite(fieldIdleSheets[k], x, y, offset: k);
    }
    // 벤치·코치는 그림 바닥([h])에 붙어 있다
    if (hasBench) sprite(fieldSleepSheet, 58, h - 44);
    shadow(13, h - 3, 9);
    sprite(fieldCoachSheet, 2, h - 30);
    canvas.restore();
  }

  @override
  bool shouldRepaint(FieldPainter old) => old.lanes != lanes || old.waitingCount != waitingCount || old.hasBench != hasBench || old.art != art;
}
