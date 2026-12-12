import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../log/log_line.dart';
import '../log/log_store.dart';
import 'item_status.dart';
import 'log_tab.dart';

/// 오류로 보이는 로그 줄(#219). stderr 가 아니라 단어로 가른다: flutter·npm·Docker 는 오류도 stdout 에 찍는 경우가 많다.
// shortcut: "0 errors" 같은 줄도 걸린다. 오탐이 거슬리면 제외 규칙을 더한다.
// 줄 머리에 WARNING·INFO·DEBUG 수준이 있으면 오류가 아니다(vLLM 의 "ulimit ... failed to automatically increase" 경고가 매번 빨갛게 칠해졌다). 머리 앞에 `(APIServer pid=1)` 같은 꼬리표는 올 수 있다.
bool isErrorLine(String text) => !_notError.hasMatch(text) && _errorWord.hasMatch(text);
// 컴파일러 경고(`file:1:2: warning: ...`)와 "앞으로 오류가 된다" 안내도 오류가 아니다(Swift·Flutter 빌드 로그에 많다).
final _notError = RegExp(r'^(\([^)]*\)\s+)?(WARNING|WARN|INFO|DEBUG)\b|\bwarning:|will become an error');
final _errorWord = RegExp(r'\b(error|exception|fatal|panic|failed|traceback)\b', caseSensitive: false);

/// 프로젝트 화면 로그 탭의 항목 로그(목업 v2). 항목이 바뀌면 `key` 로 새로 만든다.
///
/// 프로세스 로그는 [LogStore] 파일 끝을 1초마다 다시 읽고(비밀값은 이미 가려져 있다), Compose 로그는 [ItemLauncher.logs] 를 구독한다.
class ItemLogView extends StatefulWidget {
  const ItemLogView({super.key, required this.item, required this.service, required this.runner, required this.logs, required this.launcher, this.failure});

  final ItemRef item;
  final ServiceConfig service;
  final Orchestrator runner;
  final LogStore logs;
  final ItemLauncher? launcher;

  /// 시작하지 못한 이유(실패 상태일 때만 쓴다). Docker 항목은 시작 전에 실패하면 컨테이너가 로그를 못 남기니, 그 이유를 로그 끝에 한 줄로 보인다.
  final String? failure;

  @override
  State<ItemLogView> createState() => _ItemLogViewState();
}

/// 화면에 보여 주는 최근 줄 수.
const _maxLines = 5000;

class _ItemLogViewState extends State<ItemLogView> {
  var _lines = <LogLine>[];

  /// Docker 항목을 다시 구독하기 직전의 줄. 새 컨테이너가 아직 아무것도 안 찍었으면(포트 충돌처럼 시작 전에 실패) 이걸 보여 줘서 로그가 갑자기 비지 않게 한다.
  var _stale = <LogLine>[];
  var _filter = 0; // 0 전체, 1 stdout, 2 stderr
  var _query = '';
  var _autoScroll = true;

  /// [화면 지우기] 때의 마지막 줄. 여기까지는 화면에서만 숨긴다(로그 파일은 그대로).
  LogLine? _clearedAt;
  final _scroll = ScrollController();
  StreamSubscription<RunEvent>? _eventSub;
  StreamSubscription<String>? _composeSub;
  Timer? _poll;

  ItemRef get _item => widget.item;

  @override
  void initState() {
    super.initState();
    _eventSub = widget.runner.events.listen((e) {
      // Compose 는 새로 띄우면 컨테이너가 바뀌니 다시 구독한다.
      if (e case ItemStateChanged(:final item) when item == _item) {
        if (widget.service case final ComposeService s when isUp(widget.runner.stateOf(_item))) _followCompose(s);
      }
    });
    switch (widget.service) {
      case ProcessService():
        _readProcessLog();
        // 다른 화면에 가려져 있으면 읽지 않는다. 화면이 여러 개 쌓여도 매초 큰 파일을 겹쳐 읽지 않게.
        _poll = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted && ModalRoute.of(context)?.isCurrent != false) _readProcessLog();
        });
      case final ComposeService s:
        _followCompose(s);
      case RemoteService():
        break;
    }
  }

  @override
  void didUpdateWidget(ItemLogView old) {
    super.didUpdateWidget(old);
    if (old.failure != widget.failure) _scrollToEnd(); // 끝에 붙는 실패 이유 줄이 보이게
  }

  @override
  void dispose() {
    _poll?.cancel();
    _eventSub?.cancel();
    _composeSub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _readProcessLog() async {
    final List<String> raw;
    try {
      raw = await widget.logs.tail(_item, lines: _maxLines);
    } catch (_) {
      return; // 읽지 못하면(권한·잠금) 이번 차례는 건너뛰고 다음 1초에 다시 읽는다
    }
    if (!mounted) return;
    final lines = [for (final l in raw) parseLogLine(l)];
    if (lines.length == _lines.length && (lines.isEmpty || lines.last == _lines.last)) return;
    setState(() => _lines = lines);
    _scrollToEnd();
  }

  void _followCompose(ComposeService s) {
    final launcher = widget.launcher;
    if (launcher == null) return;
    _composeSub?.cancel();
    setState(() {
      if (_lines.isNotEmpty) _stale = _lines;
      _lines = [];
    });
    _composeSub = launcher.logs(_item.projectId, s).listen((l) {
      if (!mounted) return;
      setState(() {
        _lines.add((time: '', stream: 'out', text: l));
        if (_lines.length > _maxLines) _lines.removeRange(0, _lines.length - _maxLines);
      });
      _scrollToEnd();
    }, onError: (Object e) {
      if (mounted) setState(() => _lines.add((time: '', stream: '포폴링', text: errorText(e))));
    });
  }

  /// 위로 올리면 자동 스크롤을 끄고, 맨 아래까지 내려오면 다시 켠다. 켜 둔 채 위로 올리면 새 줄마다 아래로 끌려가 화면이 튄다.
  bool _followUserScroll(ScrollUpdateNotification n) {
    final delta = n.scrollDelta ?? 0;
    final atEnd = n.metrics.pixels >= n.metrics.maxScrollExtent - 8;
    if (delta < 0 && _autoScroll) {
      setState(() => _autoScroll = false);
    } else if (delta > 0 && !_autoScroll && atEnd) {
      setState(() => _autoScroll = true);
    }
    return false;
  }

  void _scrollToEnd() {
    if (!_autoScroll) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  /// 새 줄이 있으면 새 줄, 없으면 다시 구독하기 전의 줄. 시작에 실패했으면 이유를 맨 끝에 붙인다.
  List<LogLine> get _shown {
    final lines = _lines.isEmpty ? _stale : _lines;
    final state = widget.runner.stateOf(_item);
    if (widget.service is! ComposeService || !(state.isFailure || state == ItemState.portBusy)) return lines;
    return [...lines, (time: '', stream: '포폴링', text: '${stateChip(state).label} · ${widget.failure ?? '이유를 알 수 없어요.'}')];
  }

  List<LogLine> get _visible => [
        // 지운 줄이 최근 줄 밖으로 밀려났으면(-1) 남은 줄은 모두 새 줄이다
        for (final l in _clearedAt == null ? _shown : _shown.skip(_shown.lastIndexOf(_clearedAt!) + 1))
          if ((_filter == 0 || l.stream == (_filter == 1 ? 'out' : 'err') || l.stream == '포폴링') &&
              (_query.isEmpty || l.text.toLowerCase().contains(_query.toLowerCase())))
            l,
      ];

  // shortcut: logLine 이 끝에 붙이는 줄바꿈 조각(마지막 자식)을 뗀다. 줄마다 위젯이라 줄바꿈이 있으면 빈 줄이 생긴다. logLine 구조가 바뀌면 같이 고친다.
  TextSpan _lineSpan(LogLine l) {
    final s = logLine(l.time, l.stream == 'out' ? '' : l.stream, l.text);
    return TextSpan(children: [...s.children!.take(s.children!.length - 1)]);
  }

  /// 스크롤바 옆 눈금 띠(VS Code 의 오른쪽 눈금처럼). 빨간 눈금은 로그 전체에서 오류 줄의 위치, 밝은 막대는 지금 보고 있는 범위다.
  /// 누르면 그 위치가 화면 가운데 오게 간다. 오류가 없어도 지금 위치는 보인다. [ticks] 는 오류 줄의 위치(0~1, 전체 높이 대비).
  Widget _errorRail(List<double> ticks) => SizedBox(
        width: 12,
        child: LayoutBuilder(
          builder: (_, box) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) {
              if (!_scroll.hasClients) return;
              final pos = _scroll.position;
              // 옮기면 곧바로 맨 아래로 되돌아가지 않게 자동 스크롤을 끈다.
              setState(() => _autoScroll = false);
              final total = pos.maxScrollExtent + pos.viewportDimension;
              _scroll.jumpTo((d.localPosition.dy / box.maxHeight * total - pos.viewportDimension / 2).clamp(0.0, pos.maxScrollExtent));
            },
            child: CustomPaint(size: Size(12, box.maxHeight), painter: _LogRailPainter(ticks, _scroll)),
          ),
        ),
      );

  final _cellWidths = <String, double>{};

  /// 로그 글꼴로 글자 [ch] 한 칸의 너비. 모노스페이스라 'M' 한 칸이 영문·숫자 한 글자 너비다.
  double _cell(String ch) => _cellWidths[ch] ??=
      (TextPainter(text: TextSpan(text: ch, style: mono.copyWith(fontSize: 12.5)), textDirection: TextDirection.ltr)..layout()).width;

  /// 오류 줄의 위치(0~1). 줄이 길어 여러 줄로 접히는 것까지 헤아려 줄마다 높이를 어림한다.
  // shortcut: 접히는 줄 수는 글자 폭으로 어림한다(단어 단위로 접히면 실제는 조금 더 높다). 어긋남이 거슬리면 줄 높이를 직접 재서 모은다.
  List<double> _errorTicks(List<LogLine> lines, double width) {
    const lineHeight = 12.5 * 1.8, pad = 14.0;
    final ascii = _cell('M');
    final wide = _cell('가') / ascii; // 한글·한자는 영문보다 넓다
    final cols = math.max(1, (width / ascii).floor());
    var offset = pad;
    final centers = <double>[];
    for (final l in lines) {
      var units = (l.time.length + 2 + (l.stream == 'out' ? 0 : l.stream.length + 2)).toDouble();
      for (final c in l.text.codeUnits) {
        units += c < 0x2E80 ? 1 : wide;
      }
      final h = math.max(1, (units / cols).ceil()) * lineHeight;
      if (isErrorLine(l.text)) centers.add(offset + h / 2);
      offset += h;
    }
    final total = offset + pad;
    return [for (final c in centers) c / total];
  }

  @override
  Widget build(BuildContext context) => _logBox(widget.service);

  Widget _logBox(ServiceConfig s) {
    Widget tab(String label, int i) => LogTab(label, selected: _filter == i, onPressed: () => setState(() => _filter = i));
    final visible = _visible;
    final empty = switch (s) {
      RemoteService() => '원격 항목은 포폴링이 띄우지 않아 로그가 없어요.',
      _ when _shown.isEmpty => '아직 로그가 없어요. 항목을 시작하면 여기에 출력이 보여요.',
      _ when _clearedAt != null && _query.isEmpty && _filter == 0 => '화면에서 지움 · 새 출력부터 표시',
      _ => '검색 결과가 없어요.',
    };
    Widget darkButton(String label, VoidCallback? onPressed, {bool on = false, IconData? icon}) => OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            backgroundColor: on ? C.darkLine : Colors.transparent,
            foregroundColor: const Color(0xFFE6E8EC),
            disabledForegroundColor: const Color(0xFF6B717C),
            side: const BorderSide(color: Color(0xFF3A3E48)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            textStyle: const TextStyle(fontFamily: bodyFont, fontSize: 13, fontWeight: FontWeight.w500),
          ),
          child: icon == null ? Text(label) : Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [Icon(icon, size: 15), Text(label)]),
        );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: C.dark, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.darkLine))),
          // 넓으면 한 줄(이름·탭은 왼쪽, 찾기·버튼은 오른쪽), 좁으면 두 줄로 나누고 도구는 그대로 오른쪽에 둔다
          child: LayoutBuilder(builder: (context, box) {
            final name = Text.rich(
              TextSpan(children: [
                TextSpan(text: '${s.id} 로그', style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.white)),
                TextSpan(text: s is ProcessService ? '  · 실시간' : '', style: const TextStyle(color: Color(0xFF8A909C))),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5),
            );
            final tabs = [tab('전체', 0), if (s is ProcessService) ...[tab('stdout', 1), tab('stderr', 2)]];
            final search = SizedBox(
              width: 200,
              height: 32,
              child: TextField(
                onChanged: (v) => setState(() => _query = v),
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: const InputDecoration(
                  hintText: '로그에서 찾기',
                  hintStyle: TextStyle(color: Color(0xFF8A909C), fontSize: 13),
                  prefixIcon: Icon(Icons.search, size: 16, color: Color(0xFF8A909C)),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(vertical: 8),
                  enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF3A3E48)), borderRadius: BorderRadius.all(Radius.circular(6))),
                  focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: C.primary), borderRadius: BorderRadius.all(Radius.circular(6))),
                ),
              ),
            );
            final buttons = [
              // 켜짐·꺼짐을 색만이 아니라 글자와 체크 모양으로 보인다
              darkButton(
                _autoScroll ? '자동 스크롤 켜짐' : '자동 스크롤 꺼짐',
                () {
                  setState(() => _autoScroll = !_autoScroll);
                  _scrollToEnd();
                },
                on: _autoScroll,
                icon: _autoScroll ? Icons.check_box : Icons.check_box_outline_blank,
              ),
              darkButton(
                '화면 지우기',
                visible.isEmpty
                    ? null
                    : () => setState(() {
                          if (s is ComposeService) {
                            _lines = [];
                            _stale = [];
                          } else {
                            _clearedAt = _lines.last;
                          }
                        }),
              ),
              darkButton(
                '복사',
                visible.isEmpty
                    ? null
                    : () {
                        Clipboard.setData(ClipboardData(text: visible.map((l) => '${l.time} ${l.text}').join('\n')));
                        toast(context, '보이는 로그 ${visible.length}줄을 복사했어요.');
                      },
              ),
            ];
            if (box.maxWidth >= 760) {
              // 남는 폭은 왼쪽 묶음(이름·탭)이 다 차지해서 찾기·버튼이 맨 오른쪽 끝에 붙는다
              return Row(spacing: 6, children: [
                Expanded(child: Row(spacing: 6, children: [Flexible(child: name), const SizedBox(width: 4), ...tabs])),
                search,
                ...buttons,
              ]);
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
              Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [name, const SizedBox(width: 4), ...tabs]),
              Wrap(alignment: WrapAlignment.end, spacing: 6, runSpacing: 6, children: [search, ...buttons]),
            ]);
          }),
        ),
        SizedBox(
          height: 300,
          child: visible.isEmpty
              ? Center(child: Text(empty, style: const TextStyle(color: Color(0xFF8A909C))))
              // 보이는 줄만 그린다. 5,000줄을 통째로 그리면 로그가 쏟아질 때 1초마다 앱이 CPU 를 많이 썼다(#47).
              : LayoutBuilder(builder: (_, box) => Row(children: [
                  Expanded(
                    child: SelectionArea(
                      child: DefaultTextStyle(
                        style: mono.copyWith(fontSize: 12.5, height: 1.8, color: C.logText),
                        child: NotificationListener<ScrollUpdateNotification>(
                          onNotification: _followUserScroll,
                          child: ListView.builder(
                          controller: _scroll,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          itemCount: visible.length,
                          itemBuilder: (_, i) {
                            final line = Text.rich(_lineSpan(visible[i]));
                            if (!isErrorLine(visible[i].text)) return Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: line);
                            // 오류 줄: 줄 전체를 빨간 띠로 칠하고 왼쪽에 진한 막대를 둔다(가로를 꽉 채우려고 여백은 줄마다 준다).
                            return Container(
                              padding: const EdgeInsets.only(left: 13, right: 16),
                              decoration: const BoxDecoration(
                                color: Color(0x40FF5A5A),
                                border: Border(left: BorderSide(color: Color(0xFFFF6B6B), width: 3)),
                              ),
                              child: DefaultTextStyle.merge(style: const TextStyle(color: Color(0xFFFFC9C9)), child: line),
                            );
                          },
                        ),
                        ),
                      ),
                    ),
                  ),
                  // 글이 들어가는 너비 = 전체 - 눈금 띠(12) - 좌우 여백(32)
                  _errorRail(_errorTicks(visible, box.maxWidth - 12 - 32)),
                ])),
        ),
      ]),
    );
  }
}

class _LogRailPainter extends CustomPainter {
  // 스크롤이 움직일 때마다 다시 그리도록 컨트롤러를 repaint 로 넘긴다.
  _LogRailPainter(this.ticks, this.scroll) : super(repaint: scroll);

  /// 오류 줄의 위치(0~1).
  final List<double> ticks;
  final ScrollController scroll;

  @override
  void paint(Canvas canvas, Size size) {
    // 지금 보는 범위: 전체 길이 대비 화면이 차지하는 비율. 오류 눈금과 같은 비율로 그려야 눈금이 막대 안에 들어올 때 지금 화면에 보인다.
    if (scroll.hasClients && scroll.position.hasContentDimensions) {
      final pos = scroll.position;
      final total = pos.maxScrollExtent + pos.viewportDimension;
      final h = (pos.viewportDimension / total * size.height).clamp(12.0, size.height);
      final top = (pos.pixels / total * size.height).clamp(0.0, size.height - h);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, top, size.width, h), const Radius.circular(3)),
        Paint()..color = const Color(0x55FFFFFF),
      );
    }
    final paint = Paint()..color = const Color(0xFFFF6B6B);
    for (final t in ticks) {
      canvas.drawRect(Rect.fromLTWH(2, (t * size.height - 1.5).clamp(0.0, size.height - 3), size.width - 4, 3), paint);
    }
  }

  @override
  bool shouldRepaint(_LogRailPainter old) => !listEquals(old.ticks, ticks) || old.scroll != scroll;
}
