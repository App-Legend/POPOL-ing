import 'package:flutter/material.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../usage/usage_tracker.dart';
import 'item_status.dart';

/// 제목 줄의 사용량 아이콘에서 여는 떠 있는 카드(FR-21, AT-34, 목업 v2 `v2_03u`).
/// CPU·메모리 합계와 최근 5분/30분 흐름, 실행 항목별 사용량(많이 쓰는 순).
class UsagePanel extends StatefulWidget {
  const UsagePanel({super.key, required this.projectId, required this.title, required this.services, required this.usage});

  final String projectId;

  /// 제목 앞에 붙는 프로젝트 이름.
  final String title;
  final List<ServiceConfig> services;
  final UsageTracker usage;

  @override
  State<UsagePanel> createState() => _UsagePanelState();
}

class _UsagePanelState extends State<UsagePanel> {
  var _minutes = 5;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.usage,
        builder: (context, _) {
          final items = widget.usage.itemsOf(widget.projectId);
          final cpu = items.values.fold(0.0, (sum, u) => sum + u.cpu);
          final memory = items.values.fold(0, (sum, u) => sum + u.memory);
          final total = widget.usage.memoryTotal;
          final since = DateTime.now().subtract(Duration(minutes: _minutes));
          final points = [for (final p in widget.usage.historyOf(widget.projectId)) if (p.at.isAfter(since)) p];
          final rows = items.entries.toList()
            ..sort((a, b) {
              final byCpu = b.value.cpu.compareTo(a.value.cpu);
              return byCpu != 0 ? byCpu : b.value.memory.compareTo(a.value.memory);
            });
          final remotes = [for (final s in widget.services) if (s is RemoteService) s.id];
          final byId = {for (final s in widget.services) s.id: s};
          // 화면 위에 떠 있어 바탕 Material 이 없으니 직접 깐다(버튼 물결 효과용).
          return DecoratedBox(
            key: const ValueKey('usage-panel'),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              boxShadow: const [BoxShadow(color: Color(0x3816181D), blurRadius: 40, offset: Offset(0, 16))],
            ),
            child: Material(
              color: C.surface,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(side: const BorderSide(color: C.border), borderRadius: BorderRadius.circular(14)),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                padding: const EdgeInsets.fromLTRB(18, 10, 12, 10),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.divider))),
                child: Row(children: [
                  Expanded(child: Text('${widget.title} 사용량', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700))),
                  _Range(minutes: _minutes, onChanged: (m) => setState(() => _minutes = m)),
                ]),
              ),
              _Row(
                icon: Icons.memory,
                children: [
                  _Value('CPU', percent(cpu)),
                  const Text('컴퓨터 전체 CPU 중 이 프로젝트가 쓰는 몫', style: _note),
                  const SizedBox(height: 2),
                  SizedBox(
                    height: 36,
                    width: double.infinity,
                    child: points.length < 2
                        ? const Align(alignment: Alignment.centerLeft, child: Text('흐름을 모으는 중이에요', style: _note))
                        : CustomPaint(painter: _Line([for (final p in points) p.cpu])),
                  ),
                ],
              ),
              _Row(
                icon: Icons.storage,
                children: [
                  _Value('메모리', bytes(memory)),
                  Text(
                    total == null ? '실행 항목 ${items.length}개 합계' : '실행 항목 ${items.length}개 합계 · 컴퓨터 메모리 ${bytes(total)} 중',
                    style: _note,
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: total == null || total == 0 ? 0 : (memory / total).clamp(0, 1),
                      minHeight: 8,
                      color: const Color(0xFF0F9D8A),
                      backgroundColor: C.divider,
                    ),
                  ),
                ],
              ),
              _Row(
                icon: Icons.dns_outlined,
                children: [
                  const Text('실행 항목별', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const Padding(
                    padding: EdgeInsets.only(top: 4, bottom: 2),
                    child: Row(spacing: 10, children: [
                      Expanded(child: Text('많이 쓰는 순', style: _note)),
                      SizedBox(width: 48, child: Text('CPU', textAlign: TextAlign.right, style: _note)),
                      SizedBox(width: 64, child: Text('메모리', textAlign: TextAlign.right, style: _note)),
                    ]),
                  ),
                  if (rows.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('켜져 있는 항목이 없어요. 지금 사용량은 0이에요.', style: _note)),
                  for (final (i, MapEntry(key: id, value: u)) in rows.indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(spacing: 10, children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 1, children: [
                            Text(id, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                            Text.rich(
                              TextSpan(children: [
                                TextSpan(text: _kind(byId[id])),
                                if (i == 0 && rows.length > 1) const TextSpan(text: ' · 가장 많이 써요', style: TextStyle(fontWeight: FontWeight.w700, color: C.text2)),
                              ]),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: _note,
                            ),
                          ]),
                        ),
                        SizedBox(width: 48, child: Text(percent(u.cpu), textAlign: TextAlign.right, style: mono.copyWith(fontSize: 13))),
                        SizedBox(width: 64, child: Text(bytes(u.memory), textAlign: TextAlign.right, style: mono.copyWith(fontSize: 13))),
                      ]),
                    ),
                  if (remotes.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${remotes.join(', ')}는 원격이라 사용량을 재지 않아요.', style: _note)),
                ],
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                decoration: const BoxDecoration(color: C.headBg, border: Border(top: BorderSide(color: C.divider))),
                child: const Text('포폴링이 띄운 항목만 보여요 · 2초마다 새로 읽어요', style: _note),
              ),
            ]),
            ),
          );
        },
      );

  static String _kind(ServiceConfig? s) => switch (s) {
        ProcessService(:final ports) when ports.isNotEmpty => '${kindOf(s)} · ${ports.join(', ')}',
        null => '',
        _ => kindOf(s),
      };
}

const _note = TextStyle(fontSize: 12.5, color: C.muted);

/// 0~1 비율을 `15%`(10% 미만은 `4.2%`)로.
String percent(double ratio) {
  final p = ratio * 100;
  return '${p.toStringAsFixed(p < 10 ? 1 : 0)}%';
}

/// 바이트를 `640MB`·`1.1GB` 로.
String bytes(int n) {
  final mb = n / (1024 * 1024);
  return mb >= 1024 ? '${(mb / 1024).toStringAsFixed(1)}GB' : '${mb.round()}MB';
}

/// 목업의 한 줄: 왼쪽 아이콘 칸과 내용.
class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.children});

  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.divider))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: C.bg, borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, size: 20, color: C.text2),
          ),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: children)),
        ]),
      );
}

/// `CPU 15%` 처럼 이름과 굵은 숫자.
class _Value extends StatelessWidget {
  const _Value(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(children: [
          TextSpan(text: '$label '),
          TextSpan(text: value, style: mono.copyWith(fontSize: 16, fontWeight: FontWeight.w700)),
        ]),
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      );
}

/// 5분·30분 고르기(회색 바탕의 두 칸).
class _Range extends StatelessWidget {
  const _Range({required this.minutes, required this.onChanged});

  final int minutes;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: C.divider, borderRadius: BorderRadius.circular(8)),
        child: Row(mainAxisSize: MainAxisSize.min, spacing: 2, children: [
          for (final m in const [5, 30])
            Semantics(
              selected: m == minutes,
              button: true,
              child: InkWell(
                onTap: () => onChanged(m),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  height: 26,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: m == minutes ? C.surface : Colors.transparent, borderRadius: BorderRadius.circular(6)),
                  child: Text('$m분', style: TextStyle(fontSize: 13, fontWeight: m == minutes ? FontWeight.w600 : FontWeight.w400, color: m == minutes ? C.text : C.text2)),
                ),
              ),
            ),
        ]),
      );
}

/// 아래를 옅게 칠한 꺾은선.
class _Line extends CustomPainter {
  _Line(this.values);

  final List<double> values;

  @override
  void paint(Canvas canvas, Size size) {
    final top = values.reduce((a, b) => a > b ? a : b);
    // 값이 거의 없어도 바닥에 붙지 않게 위쪽 여유를 둔다
    final scale = top <= 0 ? 0.0 : size.height * 0.85 / top;
    final line = Path();
    for (final (i, v) in values.indexed) {
      final x = size.width * i / (values.length - 1);
      final y = size.height - v * scale;
      i == 0 ? line.moveTo(x, y) : line.lineTo(x, y);
    }
    final fill = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(fill, Paint()..color = C.primary.withValues(alpha: 0.12));
    canvas.drawPath(line, Paint()
      ..color = C.primary
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(_Line old) => old.values != values;
}
