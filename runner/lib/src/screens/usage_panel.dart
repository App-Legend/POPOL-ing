import 'package:flutter/material.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../usage/usage_tracker.dart';
import 'item_status.dart';

/// 제목 줄의 [사용량]에서 여는 떠 있는 카드(FR-21, AT-34, 목업 v2 `v2_03u`).
/// 포폴링이 띄운 항목 전체의 CPU·메모리 합계와 최근 5분/30분 흐름, 프로젝트별 묶음 안의 항목별 사용량(많이 쓰는 순).
/// 지금 보고 있는 프로젝트([current])는 맨 위에 둔다.
class UsagePanel extends StatefulWidget {
  const UsagePanel({super.key, required this.usage, required this.projects, this.current});

  final UsageTracker usage;

  /// 프로젝트 이름·실행 항목 종류를 읽는 곳.
  final ProjectRepository projects;
  final String? current;

  @override
  State<UsagePanel> createState() => _UsagePanelState();
}

class _UsagePanelState extends State<UsagePanel> {
  var _minutes = 5;
  late final Stream<List<Project>> _list = widget.projects.watchProjects();

  @override
  Widget build(BuildContext context) => StreamBuilder(
        stream: _list,
        builder: (context, snap) => ListenableBuilder(
          listenable: widget.usage,
          builder: (context, _) => _card(context, {for (final p in snap.data ?? const <Project>[]) p.id: p}),
        ),
      );

  Widget _card(BuildContext context, Map<String, Project> byId) {
    final usage = widget.usage;
    final all = {for (final id in usage.projectIds) id: usage.itemsOf(id)};
    final items = [for (final m in all.values) ...m.values];
    final cpu = items.fold(0.0, (sum, u) => sum + u.cpu);
    final memory = items.fold(0, (sum, u) => sum + u.memory);
    final total = usage.memoryTotal;
    final since = DateTime.now().subtract(Duration(minutes: _minutes));
    final points = [for (final p in usage.totalHistory) if (p.at.isAfter(since)) p];
    double cpuOf(String id) => all[id]!.values.fold(0.0, (sum, u) => sum + u.cpu);
    final others = [for (final id in all.keys) if (id != widget.current) id]..sort((a, b) => cpuOf(b).compareTo(cpuOf(a)));
    final current = widget.current;
    final order = [if (current != null && (byId.containsKey(current) || all.containsKey(current))) current, ...others];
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
              const Expanded(child: Text('포폴링 사용량', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700))),
              _Range(minutes: _minutes, onChanged: (m) => setState(() => _minutes = m)),
            ]),
          ),
          _Row(
            icon: Icons.memory,
            children: [
              _Value('CPU', percent(cpu)),
              const Text('컴퓨터 전체 CPU 중 포폴링이 띄운 항목이 쓰는 몫', style: _note),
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
          // 프로젝트가 많으면 이 칸만 스크롤한다
          Flexible(
            child: SingleChildScrollView(
              child: _Row(
                icon: Icons.dns_outlined,
                children: [
                  const Text('프로젝트별', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const Padding(
                    padding: EdgeInsets.only(top: 4, bottom: 2),
                    child: Row(spacing: 10, children: [
                      Expanded(child: Text('많이 쓰는 순', style: _note)),
                      SizedBox(width: 48, child: Text('CPU', textAlign: TextAlign.right, style: _note)),
                      SizedBox(width: 64, child: Text('메모리', textAlign: TextAlign.right, style: _note)),
                    ]),
                  ),
                  if (order.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('켜져 있는 항목이 없어요. 지금 사용량은 0이에요.', style: _note)),
                  for (final id in order) _group(id, all[id] ?? const {}, byId[id], current: id == current),
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
            decoration: const BoxDecoration(color: C.headBg, border: Border(top: BorderSide(color: C.divider))),
            child: const Text('포폴링이 띄운 항목만 보여요 · 2초마다 새로 읽어요', style: _note),
          ),
        ]),
      ),
    );
  }

  /// 프로젝트 한 줄(합계)과 그 아래 항목들.
  Widget _group(String id, Map<String, ItemUsage> items, Project? project, {required bool current}) {
    final services = project?.config?.services ?? const <ServiceConfig>[];
    final byId = {for (final s in services) s.id: s};
    final rows = items.entries.toList()
      ..sort((a, b) {
        final byCpu = b.value.cpu.compareTo(a.value.cpu);
        return byCpu != 0 ? byCpu : b.value.memory.compareTo(a.value.memory);
      });
    final remotes = [for (final s in services) if (s is RemoteService) s.id];
    final cpu = items.values.fold(0.0, (sum, u) => sum + u.cpu);
    final memory = items.values.fold(0, (sum, u) => sum + u.memory);
    final numbers = mono.copyWith(fontSize: 13);
    return Padding(
      key: ValueKey('usage-project-$id'),
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(spacing: 10, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 1, children: [
              Text(project?.name ?? id, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              // 이름이 길어도 잘리지 않게 아랫줄에
              if (current) const Text('지금 보는 프로젝트', style: _note),
            ]),
          ),
          SizedBox(width: 48, child: Text(percent(cpu), textAlign: TextAlign.right, style: numbers.copyWith(fontWeight: FontWeight.w700))),
          SizedBox(width: 64, child: Text(bytes(memory), textAlign: TextAlign.right, style: numbers.copyWith(fontWeight: FontWeight.w700))),
        ]),
        if (rows.isEmpty) const Padding(padding: EdgeInsets.only(left: 12, top: 4), child: Text('켜져 있는 항목이 없어요.', style: _note)),
        for (final (i, MapEntry(key: item, value: u)) in rows.indexed)
          Padding(
            padding: const EdgeInsets.only(left: 12, top: 6),
            child: Row(spacing: 10, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 1, children: [
                  Text(item, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                  Text.rich(
                    TextSpan(children: [
                      TextSpan(text: _kind(byId[item])),
                      if (i == 0 && rows.length > 1) const TextSpan(text: ' · 가장 많이 써요', style: TextStyle(fontWeight: FontWeight.w700, color: C.text2)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _note,
                  ),
                ]),
              ),
              SizedBox(width: 48, child: Text(percent(u.cpu), textAlign: TextAlign.right, style: numbers)),
              SizedBox(width: 64, child: Text(bytes(u.memory), textAlign: TextAlign.right, style: numbers)),
            ]),
          ),
        if (remotes.isNotEmpty) Padding(padding: const EdgeInsets.only(left: 12, top: 4), child: Text('${remotes.join(', ')}는 원격이라 사용량을 재지 않아요.', style: _note)),
      ]),
    );
  }

  static String _kind(ServiceConfig? s) => switch (s) {
        ProcessService(:final ports) || ComposeService(:final ports) when ports.isNotEmpty => '${kindOf(s!)} · ${ports.join(', ')}',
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
