import 'package:flutter/material.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../usage/usage_tracker.dart';

/// 프로젝트 화면 머리에서 여는 사용량 패널(FR-21, AT-34): 합계·최근 5분/30분 흐름·항목별 사용량(많이 쓰는 순).
class UsagePanel extends StatefulWidget {
  const UsagePanel({super.key, required this.projectId, required this.services, required this.usage});

  final String projectId;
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
          const label = TextStyle(fontSize: 13, color: C.text2);
          return Panel(
            key: const ValueKey('usage-panel'),
            title: '사용량',
            subtitle: '포폴링이 띄운 항목만 재요 · 2초마다 새로 읽어요',
            actions: [
              SegmentedButton<int>(
                segments: const [ButtonSegment(value: 5, label: Text('5분')), ButtonSegment(value: 30, label: Text('30분'))],
                selected: {_minutes},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => _minutes = s.first),
              ),
            ],
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [
              Row(spacing: 16, children: [
                Expanded(
                  child: _Trend(
                    title: 'CPU ${percent(cpu)}',
                    note: '컴퓨터 전체 중 이 프로젝트 몫',
                    values: [for (final p in points) p.cpu],
                  ),
                ),
                Expanded(
                  child: _Trend(
                    title: '메모리 ${bytes(memory)}',
                    note: total == null ? '항목 합계' : '컴퓨터 메모리 ${bytes(total)} 중 ${percent(memory / total)}',
                    values: [for (final p in points) p.memory.toDouble()],
                  ),
                ),
              ]),
              if (rows.isEmpty) const Text('켜져 있는 항목이 없어요. 지금 사용량은 0이에요.', style: label),
              for (final MapEntry(key: id, value: u) in rows)
                Row(children: [
                  Expanded(child: Text(id, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
                  SizedBox(width: 120, child: Text('CPU ${percent(u.cpu)}', style: label)),
                  SizedBox(width: 140, child: Text('메모리 ${bytes(u.memory)}', style: label)),
                ]),
              for (final id in remotes)
                Row(children: [
                  Expanded(child: Text(id, style: const TextStyle(fontSize: 14, color: C.text2))),
                  const Text('원격 · 재지 않아요', style: label),
                ]),
            ]),
          );
        },
      );
}

/// 0~1 비율을 `12.3%` 로.
String percent(double ratio) => '${(ratio * 100).toStringAsFixed(1)}%';

/// 바이트를 `512 MB`·`1.2 GB` 로.
String bytes(int n) {
  final mb = n / (1024 * 1024);
  return mb >= 1024 ? '${(mb / 1024).toStringAsFixed(1)} GB' : '${mb.round()} MB';
}

/// 제목·설명과 작은 꺾은선 하나.
class _Trend extends StatelessWidget {
  const _Trend({required this.title, required this.note, required this.values});

  final String title;
  final String note;
  final List<double> values;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: C.headBg, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(8)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          Text(note, style: const TextStyle(fontSize: 12.5, color: C.muted)),
          const SizedBox(height: 4),
          SizedBox(
            height: 48,
            width: double.infinity,
            child: values.length < 2
                ? const Align(alignment: Alignment.centerLeft, child: Text('흐름을 모으는 중이에요', style: TextStyle(fontSize: 12.5, color: C.muted)))
                : CustomPaint(painter: _Line(values)),
          ),
        ]),
      );
}

class _Line extends CustomPainter {
  _Line(this.values);

  final List<double> values;

  @override
  void paint(Canvas canvas, Size size) {
    final top = values.reduce((a, b) => a > b ? a : b);
    final scale = top <= 0 ? 0.0 : size.height / top;
    final path = Path();
    for (final (i, v) in values.indexed) {
      final x = size.width * i / (values.length - 1);
      final y = size.height - v * scale;
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(path, Paint()
      ..color = C.primary
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(_Line old) => old.values != values;
}
