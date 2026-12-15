import 'package:material_ui/material_ui.dart';

import '../contracts/check_suggester.dart';
import '../models/check_config.dart';
import '../models/check_suggestion.dart';
import '../models/probe.dart';
import '../models/project.dart';
import '../models/service_config.dart';
import 'add_check_dialog.dart';
import 'choice_row.dart';
import 'theme.dart';
import 'widgets.dart';

/// 헬스체크 [검사 추가] 창(#308). 실행 항목마다 감지한 검사를 목록으로 보여 주고, 고른 것을 돌려준다. 저장은 부르는 쪽이 한다.
///
/// 닫으면 null, [직접 입력]을 누르면 빈 목록이다(부르는 쪽이 입력 창을 연다).
///
/// [existing] 은 이미 있는 검사다. 같은 곳을 보는 줄은 '등록됨'으로 두고 고를 수 없고, 이름은 겹치지 않게 번호를 붙인다.
Future<List<CheckConfig>?> showDetectedChecksDialog(
  BuildContext context, {
  required Project project,
  required List<ServiceConfig> services,
  required List<CheckConfig> existing,
  required CheckSuggester suggester,
}) =>
    showDialog<List<CheckConfig>>(
      context: context,
      builder: (_) => Dialog(child: DetectedChecksForm(project: project, services: services, existing: existing, suggester: suggester)),
    );

/// 두 검사가 같은 곳을 보는가. 끝의 `/` 는 따지지 않는다.
bool sameCheckTarget(CheckConfig a, CheckConfig b) {
  String? trim(String? url) => url?.replaceFirst(RegExp(r'/$'), '');
  if (a.url != null || b.url != null) return trim(a.url) == trim(b.url);
  return a.port != null && a.port == b.port && a.host == b.host;
}

/// [name] 이 [taken] 에 있으면 번호를 붙인 이름.
String freeCheckName(String name, Set<String> taken) {
  var free = name;
  for (var n = 2; taken.contains(free); n++) {
    free = '$name $n';
  }
  return free;
}

class _Row {
  _Row(this.check, {required this.registered});

  final CheckConfig check;
  final bool registered;
  var selected = false;
  var probing = false;
  ProbeResult? probe;
}

class DetectedChecksForm extends StatefulWidget {
  const DetectedChecksForm({super.key, required this.project, required this.services, required this.existing, required this.suggester});

  final Project project;
  final List<ServiceConfig> services;
  final List<CheckConfig> existing;
  final CheckSuggester suggester;

  @override
  State<DetectedChecksForm> createState() => _DetectedChecksFormState();
}

class _DetectedChecksFormState extends State<DetectedChecksForm> {
  List<_Row>? _rows;

  /// 포트를 몰라 목록에서 뺀 실행 항목.
  final _left = <String>[];

  @override
  void initState() {
    super.initState();
    _find();
  }

  Future<void> _find() async {
    final found = await Future.wait([
      for (final s in widget.services)
        widget.suggester.suggest(widget.project, s).then<CheckSuggestion?>((v) => v, onError: (Object _) => null),
    ]);
    if (!mounted) return;
    final taken = {for (final c in widget.existing) c.name};
    final rows = <_Row>[];
    for (final (i, suggestion) in found.indexed) {
      if (suggestion == null || suggestion.options.isEmpty) {
        _left.add(widget.services[i].id);
        continue;
      }
      for (final option in suggestion.options) {
        final registered = widget.existing.any((c) => sameCheckTarget(c, option));
        final name = registered ? suggestion.name : freeCheckName(suggestion.name, taken);
        if (!registered) taken.add(name);
        rows.add(_Row(
          CheckConfig(name: name, url: option.url, port: option.port, host: option.host, expectStatus: option.expectStatus),
          registered: registered,
        ));
      }
    }
    setState(() => _rows = rows);
    for (final row in rows.where((r) => !r.registered)) {
      _try(row);
    }
  }

  Future<void> _try(_Row row) async {
    setState(() => row.probing = true);
    ProbeResult? result;
    try {
      result = await widget.suggester.tryOnce(row.check);
    } catch (_) {} // 확인을 못 해도 추가는 할 수 있다
    if (!mounted) return;
    setState(() {
      row.probing = false;
      row.probe = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final picked = [for (final r in rows ?? const <_Row>[]) if (r.selected) r.check];
    const muted = TextStyle(fontSize: 12, color: C.muted, height: 1.5);
    return DialogBody('검사 추가', maxWidth: checkDialogWidth, [
      if (rows == null)
        const Text('찾는 중…', style: muted)
      else if (rows.isEmpty)
        const Text('감지한 검사가 없어요', style: TextStyle(fontSize: 14, color: C.muted))
      else
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.55),
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(border: Border.all(color: C.border), borderRadius: BorderRadius.circular(10)),
            child: SingleChildScrollView(
              child: Column(children: [
                for (final (i, row) in rows.indexed) ...[
                  if (i > 0) const Divider(height: 1, color: C.divider),
                  _CheckRow(row, key: ValueKey('detected-${row.check.name}-$i'), onTap: row.registered ? null : () => setState(() => row.selected = !row.selected)),
                ],
              ]),
            ),
          ),
        ),
      if (_left.isNotEmpty) Text('포트를 몰라 뺀 항목: ${_left.join(', ')}', style: muted),
      Row(spacing: 8, children: [
        Btn('직접 입력', onPressed: () => closeDialog(context, <CheckConfig>[])),
        const Spacer(),
        Btn('취소', onPressed: () => closeDialog(context)),
        Btn('${picked.length}개 추가', primary: true, onPressed: picked.isEmpty ? null : () => closeDialog(context, picked)),
      ]),
    ]);
  }
}

/// 감지 목록 한 줄.
class _CheckRow extends StatelessWidget {
  const _CheckRow(this.row, {super.key, this.onTap});

  final _Row row;
  final VoidCallback? onTap;

  Widget? _status() {
    if (row.registered) return const Text('등록됨', style: TextStyle(fontSize: 12, color: C.muted));
    if (row.probing) return const Text('확인 중…', style: TextStyle(fontSize: 12, color: C.muted));
    final probe = row.probe;
    if (probe == null) return null;
    final color = probe.ok ? C.ok.$2 : C.warn.$2;
    return Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
      Icon(Icons.circle, size: 8, color: color),
      Text(probe.ok ? '응답함' : (probe.statusCode == null ? '응답 없음' : '${probe.statusCode} 응답'), style: TextStyle(fontSize: 12, color: color)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final check = row.check;
    return ChoiceRow(
      selected: row.selected,
      onTap: onTap,
      trailing: _status(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(check.name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        Text(check.url ?? '${check.host ?? 'localhost'}:${check.port}', style: mono.copyWith(fontSize: 12.5, color: C.text2)),
      ]),
    );
  }
}
