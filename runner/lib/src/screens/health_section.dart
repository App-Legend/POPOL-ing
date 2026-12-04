import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';

import 'add_check_dialog.dart';

/// 로그 탭 아래 헬스체크(FR-10, 목업 v2 3번). [QaRunner] 계약만으로 그린다.
///
/// 진짜 QaRunner 가 아직 없어 가짜면 "샘플" 라벨을 붙인다(가짜 결과가 진짜처럼 보이지 않게).
/// [projects] 가 있으면 [검사할 주소 추가]로 popoling.yaml 의 checks 에 저장한다(#95).
class HealthSection extends StatefulWidget {
  const HealthSection({super.key, required this.projectId, required this.qa, this.projects, this.summary, this.recheck});

  final String projectId;
  final QaRunner qa;

  /// 검사할 주소를 저장할 곳. 없으면 [검사할 주소 추가]를 숨긴다.
  final ProjectRepository? projects;

  /// 결과 아래 [AI 요약] 자리. 없으면 숨긴다.
  final Widget Function(BuildContext context, QaRun run)? summary;

  /// 알릴 때마다 다시 검사한다(단축키 `F5`).
  final Listenable? recheck;

  @override
  State<HealthSection> createState() => _HealthSectionState();
}

class _HealthSectionState extends State<HealthSection> {
  QaRun? _run;
  var _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.recheck?.addListener(_onRecheck);
    widget.qa.history(widget.projectId).then((h) {
      if (mounted && _run == null && h.isNotEmpty) setState(() => _run = h.first);
    }, onError: (_) {}); // 이력을 못 읽으면 빈 상태로 둔다
  }

  void _onRecheck() {
    if (!_busy) _check();
  }

  @override
  void dispose() {
    widget.recheck?.removeListener(_onRecheck);
    super.dispose();
  }

  Future<void> _check() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final run = await widget.qa.runChecks(widget.projectId);
      if (mounted) setState(() => _run = run);
    } catch (_) {
      if (mounted) setState(() => _error = '헬스체크를 하지 못했어요');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// [검사할 주소 추가]. [fillName] 이면 그 '설정 필요' 검사에 주소를 채운다. 저장한 뒤 바로 다시 검사한다.
  Future<void> _addCheck({String? fillName}) async {
    final projects = widget.projects!;
    final Project project;
    try {
      project = await projects.getProject(widget.projectId);
    } catch (_) {
      if (mounted) setState(() => _error = '프로젝트를 찾지 못했어요');
      return;
    }
    if (!mounted) return;
    if (project.configIssues.isNotEmpty) {
      setState(() => _error = '설정 파일(popoling.yaml)에 고칠 곳이 있어 저장할 수 없어요. 설정 탭에서 먼저 확인해 주세요.');
      return;
    }
    final config = project.config ?? const ProjectConfig();
    final check = await showAddCheckDialog(
      context,
      fillName: fillName,
      takenNames: {for (final c in config.checks) c.name},
    );
    if (check == null || !mounted) return;
    final checks = fillName == null
        ? [...config.checks, check]
        : [for (final c in config.checks) c.name == fillName ? check : c];
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await projects.updateProject(project.copyWith(config: config.copyWith(checks: checks)));
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '검사할 주소를 저장하지 못했어요';
        });
      }
      return;
    }
    if (mounted) await _check();
  }

  @override
  Widget build(BuildContext context) {
    final run = _run;
    final failed = run?.results.where((r) => r.status == QaStatus.failed).length ?? 0;
    return Panel(
      title: '헬스체크',
      titleAction: run == null ? null : (failed > 0 ? StatusChip('실패 $failed', C.bad) : const StatusChip('모두 통과', C.ok)),
      subtitle: run == null ? '적어 둔 주소가 지금 응답하는지 확인해요' : '적어 둔 주소가 지금 응답하는지 확인해요 · ${_time(run.startedAt)}',
      actions: [
        if (widget.qa is FakeQaRunner) const StatusChip('샘플 · 진짜 검사 기능이 아직 없어요', C.idle, dot: false),
        if (widget.projects != null) Btn('검사할 주소 추가', small: true, onPressed: _busy ? null : _addCheck),
        Btn('다시 검사 · F5', small: true, onPressed: _busy ? null : _check),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
        if (_error != null) Text(_error!, style: TextStyle(fontSize: 14, color: C.bad.$2)),
        if (run == null)
          const Text('아직 헬스체크 결과가 없어요.', style: TextStyle(fontSize: 14))
        else
          SimpleTable(
            minWidth: 560,
            columns: const ['결과', '검사', '응답', '걸린 시간', '검사 시각'],
            rows: [
              for (final r in run.results)
                [
                  switch (r.status) {
                    QaStatus.passed => const StatusChip('통과', C.ok),
                    QaStatus.failed => const StatusChip('실패', C.bad),
                    QaStatus.needsSetup => const StatusChip('설정 필요', C.idle),
                  },
                  Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                    Text(r.name, style: const TextStyle(fontWeight: FontWeight.w500)),
                    if (r.target != null) Text(r.target!, style: mono.copyWith(fontSize: 12, color: C.muted)),
                    if (r.failureReason != null) Text(r.failureReason!, style: TextStyle(fontSize: 12, color: C.bad.$2)),
                    if (r.status == QaStatus.needsSetup && widget.projects != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Btn('검사할 주소 추가',
                            key: ValueKey('fill-${r.name}'),
                            small: true,
                            onPressed: _busy ? null : () => _addCheck(fillName: r.name)),
                      ),
                  ]),
                  Text(r.statusCode?.toString() ?? (r.status == QaStatus.failed ? '응답 없음' : '—')),
                  Text(r.elapsed == null ? '—' : '${r.elapsed!.inMilliseconds}ms'),
                  Text(r.status == QaStatus.needsSetup ? '—' : _clock(r.checkedAt)),
                ],
            ],
          ),
        if (run != null && widget.summary != null) widget.summary!(context, run),
      ]),
    );
  }

  static String _clock(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

  static String _time(DateTime t) => '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}
