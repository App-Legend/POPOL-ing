import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';


/// 로그 탭 아래 헬스체크(FR-10, 목업 v2 3번). [QaRunner] 계약만으로 그린다.
///
/// 진짜 QaRunner 가 아직 없어 가짜면 "샘플" 라벨을 붙인다(가짜 결과가 진짜처럼 보이지 않게).
/// [projects] 가 있으면 [검사 추가]로 popoling.yaml 의 checks 에 저장하고(#95), 줄마다 [삭제]로 뺀다(#308).
/// 표에는 지금 설정에 있는 검사만 보인다(지난 검사 기록에 남은 지운 검사는 숨긴다).
class HealthSection extends StatefulWidget {
  const HealthSection({super.key, required this.projectId, required this.qa, this.projects, this.summary, this.recheck, this.suggester, this.changedAt});

  final String projectId;
  final QaRunner qa;

  /// 검사할 주소를 저장할 곳. 없으면 [검사 추가]를 숨긴다.
  final ProjectRepository? projects;

  /// 있으면 [검사 추가]가 감지 목록부터 열고, 입력 창에서도 실행 항목을 골라 자동으로 채운다(#308). 없으면 바로 입력 창이다.
  final CheckSuggester? suggester;

  /// 항목 상태가 마지막으로 바뀐 시각. 지금 결과가 이보다 오래됐으면 알아서 한 번 다시 검사한다.
  /// 단, 이 컴퓨터 밖으로 요청을 보내는 검사가 하나라도 있으면 알아서 하지 않는다(누르지 않았는데 `.env` 값이 밖으로 나갈 수 있다).
  final DateTime? changedAt;

  /// 결과 아래 [AI 요약] 자리. 없으면 숨긴다.
  final Widget Function(BuildContext context, QaRun run)? summary;

  /// 알릴 때마다 다시 검사한다(단축키 `F5`).
  final Listenable? recheck;

  @override
  State<HealthSection> createState() => _HealthSectionState();
}

class _HealthSectionState extends State<HealthSection> {
  /// 마지막 검사 결과 그대로.
  QaRun? _last;

  /// 화면에 보이는 결과([_last] 에서 설정에 없는 검사를 뺀 것). [AI 요약]이 같은 객체인지로 바뀜을 알아서 필요할 때만 새로 만든다.
  QaRun? _run;

  /// 지금 설정에 있는 검사 이름. 모르면(저장소 없음·설정을 못 읽음) null 이고 다 보인다.
  Set<String>? _names;
  StreamSubscription<List<Project>>? _watch;
  var _busy = false;
  var _deleting = false;
  String? _error;

  /// 지난 검사 기록을 읽었는가. 읽기 전에는 결과가 오래됐는지 모른다.
  var _loaded = false;

  /// 알아서 검사를 이미 해 본 [HealthSection.changedAt]. 검사가 실패해도 되풀이하지 않게.
  DateTime? _checkedFor;

  @override
  void initState() {
    super.initState();
    widget.recheck?.addListener(_onRecheck);
    _watch = widget.projects?.watchProjects().listen((all) {
      final project = all.where((p) => p.id == widget.projectId).firstOrNull;
      if (!mounted || project == null) return;
      final names = project.config == null && project.configIssues.isNotEmpty
          ? null
          : {for (final c in project.config?.checks ?? const <CheckConfig>[]) c.name};
      // 다른 프로젝트·설정이 바뀐 알림에는 결과를 새로 만들지 않는다. 새로 만들면 [AI 요약]이 처음으로 돌아간다.
      if (setEquals(names, _names)) return;
      setState(() {
        _names = names;
        _filter();
      });
    }, onError: (_) {});
    widget.qa.history(widget.projectId).then((h) {
      if (mounted && _last == null && h.isNotEmpty) _show(h.first);
    }, onError: (_) {}).whenComplete(() { // 이력을 못 읽으면 빈 상태로 둔다
      _loaded = true;
      _checkAfterRun();
    });
  }

  @override
  void didUpdateWidget(HealthSection old) {
    super.didUpdateWidget(old);
    if (widget.changedAt != old.changedAt) _checkAfterRun();
  }

  static bool _leavesThisComputer(CheckConfig check) {
    const local = {'localhost', '127.0.0.1', '::1', '0.0.0.0'};
    final url = check.url;
    if (url != null) return !local.contains(Uri.tryParse(url)?.host);
    return check.host != null && !local.contains(check.host);
  }

  /// 상태가 바뀌기 전의 결과를 남겨 두지 않는다. 검사 중이면 그 검사가 끝난 뒤 다시 본다.
  Future<void> _checkAfterRun() async {
    final changedAt = widget.changedAt;
    if (!mounted || !_loaded || _busy || _deleting || changedAt == null || changedAt == _checkedFor) return;
    final last = _last;
    if (last != null && !last.startedAt.isBefore(changedAt)) return;
    _checkedFor = changedAt;
    final projects = widget.projects;
    if (projects != null) {
      try {
        final checks = (await projects.getProject(widget.projectId)).config?.checks ?? const <CheckConfig>[];
        if (checks.isEmpty || checks.any(_leavesThisComputer)) return;
      } catch (_) {
        return;
      }
    }
    if (mounted && !_busy) await _check();
  }

  void _show(QaRun run) => setState(() {
        _last = run;
        _filter();
      });

  void _filter() {
    final last = _last;
    final names = _names;
    if (last == null || names == null) {
      _run = last;
      return;
    }
    final kept = [for (final r in last.results) if (names.contains(r.name)) r];
    _run = kept.length == last.results.length
        ? last
        : kept.isEmpty
            ? null
            : QaRun(projectId: last.projectId, startedAt: last.startedAt, trigger: last.trigger, results: kept);
  }

  void _onRecheck() {
    if (!_busy) _check();
  }

  @override
  void dispose() {
    widget.recheck?.removeListener(_onRecheck);
    _watch?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final run = await widget.qa.runChecks(widget.projectId);
      if (mounted) _show(run);
    } catch (_) {
      if (mounted) setState(() => _error = '헬스체크를 하지 못했어요');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        unawaited(_checkAfterRun());
      }
    }
  }

  /// 검사 하나를 popoling.yaml 의 checks 에서 뺀다(#308). 확인 창을 거친다.
  Future<void> _deleteCheck(String name) async {
    final projects = widget.projects!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => Dialog(
        child: DialogBody('$name 검사를 삭제할까요?', [
          const Text('popoling.yaml 의 checks 에서 이 검사만 빼요.', style: TextStyle(fontSize: 14, color: C.text2, height: 1.6)),
          Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
            OutlinedButton(autofocus: true, onPressed: () => closeDialog(c, false), child: const Text('취소')),
            FilledButton(onPressed: () => closeDialog(c, true), child: const Text('삭제')),
          ]),
        ]),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _deleting = true;
      _error = null;
    });
    String? error;
    try {
      // 확인 창이 떠 있는 사이 설정이 바뀌었을 수 있어 지금 것을 읽는다.
      final project = await projects.getProject(widget.projectId);
      final config = project.config;
      if (project.configIssues.isNotEmpty || config == null) {
        error = '설정 파일(popoling.yaml)에 고칠 곳이 있어 삭제할 수 없어요. 설정 탭에서 먼저 확인해 주세요.';
      } else {
        await projects.updateProject(project.copyWith(config: config.copyWith(checks: [for (final c in config.checks) if (c.name != name) c])));
      }
    } catch (_) {
      error = '검사를 삭제하지 못했어요';
    }
    if (mounted) {
      setState(() {
        _deleting = false;
        _error = error;
      });
      unawaited(_checkAfterRun()); // 삭제하는 동안 전체 실행이 끝났을 수 있다
    }
  }

  /// [검사 추가]의 감지 목록. 고른 것만 저장하고 바로 다시 검사한다. [직접 입력]이면 입력 창으로 넘긴다(#308).
  Future<void> _addDetected() async {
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
    final picked = await showDetectedChecksDialog(
      context,
      project: project,
      services: config.services,
      existing: config.checks,
      suggester: widget.suggester!,
    );
    if (picked == null || !mounted) return;
    if (picked.isEmpty) return _addCheck();
    // 창을 열어 둔 사이 설정 파일이 바뀌었을 수 있어 저장 직전에 다시 읽는다. 그 사이 생긴 것과 겹치면 빼거나 번호를 붙인다.
    final Project latest;
    try {
      latest = await projects.getProject(widget.projectId);
    } catch (_) {
      if (mounted) setState(() => _error = '프로젝트를 찾지 못했어요');
      return;
    }
    if (!mounted) return;
    if (latest.configIssues.isNotEmpty) {
      setState(() => _error = '설정 파일(popoling.yaml)에 고칠 곳이 있어 저장할 수 없어요. 설정 탭에서 먼저 확인해 주세요.');
      return;
    }
    final now = latest.config ?? const ProjectConfig();
    final checks = [...now.checks];
    for (final c in picked) {
      if (checks.any((e) => sameCheckTarget(e, c))) continue;
      final name = freeCheckName(c.name, {for (final e in checks) e.name});
      checks.add(CheckConfig(name: name, url: c.url, port: c.port, host: c.host, expectStatus: c.expectStatus));
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await projects.updateProject(latest.copyWith(config: now.copyWith(checks: checks)));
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

  /// 입력 창([직접 입력], 줄의 [검사할 주소 추가]). [fillName] 이면 그 '설정 필요' 검사에 주소를 채운다. 저장한 뒤 바로 다시 검사한다.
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
      project: project,
      services: config.services,
      suggester: widget.suggester,
    );
    if (check == null || !mounted) return;
    // 창을 열어 둔 사이 설정 파일이 바뀌었을 수 있어 저장 직전에 다시 읽는다.
    final Project latest;
    try {
      latest = await projects.getProject(widget.projectId);
    } catch (_) {
      if (mounted) setState(() => _error = '프로젝트를 찾지 못했어요');
      return;
    }
    if (!mounted) return;
    final now = latest.config ?? const ProjectConfig();
    final exists = now.checks.any((c) => c.name == check.name);
    if (latest.configIssues.isNotEmpty || (fillName == null && exists)) {
      setState(() => _error = latest.configIssues.isNotEmpty
          ? '설정 파일(popoling.yaml)에 고칠 곳이 있어 저장할 수 없어요. 설정 탭에서 먼저 확인해 주세요.'
          : '그 사이 같은 이름의 검사가 생겨서 저장하지 않았어요.');
      return;
    }
    final checks = exists ? [for (final c in now.checks) c.name == check.name ? check : c] : [...now.checks, check];
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await projects.updateProject(latest.copyWith(config: now.copyWith(checks: checks)));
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
    final locked = _busy || _deleting;
    final failed = run?.results.where((r) => r.status == QaStatus.failed).length ?? 0;
    return Panel(
      title: '헬스체크',
      // 검사는 하나씩 돌아 몇 초 걸릴 수 있다(Windows 는 닫힌 포트 하나에 2~3초). 지난 결과 칩 대신 도는 중임을 보인다.
      titleAction: _busy
          ? const StatusChip('검사 중…', C.warn, loading: true)
          : run == null ? null : (failed > 0 ? StatusChip('실패 $failed', C.bad) : const StatusChip('모두 통과', C.ok)),
      actions: [
        if (widget.qa is FakeQaRunner) const StatusChip('샘플 · 진짜 검사 기능이 아직 없어요', C.idle, dot: false),
        if (widget.projects != null)
          Btn('검사 추가', small: true, onPressed: locked ? null : (widget.suggester == null ? _addCheck : _addDetected)),
        Btn('다시 검사', small: true, onPressed: locked ? null : _check),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
        if (_error != null) Text(_error!, style: TextStyle(fontSize: 14, color: C.bad.$2)),
        if (run == null)
          const Text('아직 헬스체크 결과가 없어요.', style: TextStyle(fontSize: 14))
        else
          SimpleTable(
            minWidth: 560,
            columns: ['결과', '검사', '응답', '걸린 시간', '검사 시각', if (widget.projects != null) ''],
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
                            onPressed: locked ? null : () => _addCheck(fillName: r.name)),
                      ),
                  ]),
                  Text(r.statusCode?.toString() ?? (r.status == QaStatus.failed ? '응답 없음' : '—')),
                  Text(r.elapsed == null ? '—' : '${r.elapsed!.inMilliseconds}ms'),
                  Text(r.status == QaStatus.needsSetup ? '—' : _clock(r.checkedAt)),
                  if (widget.projects != null)
                    Btn('삭제', key: ValueKey('delete-${r.name}'), small: true, onPressed: locked ? null : () => _deleteCheck(r.name)),
                ],
            ],
          ),
        if (run != null && widget.summary != null) widget.summary!(context, run),
      ]),
    );
  }

  static String _clock(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

}
