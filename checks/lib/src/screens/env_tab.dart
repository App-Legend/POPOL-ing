import 'dart:async';

import 'package:flutter/material.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../env/env_file.dart';
import 'env_change_view.dart';
import 'env_file_panel.dart';
import 'port_actions.dart';

/// 프로젝트 화면 환경 점검 탭(FR-06·07·16, 목업 v2 4번): 포트, 도구 버전, 마지막 성공 때와 달라진 것.
///
/// 고치기 버튼(설치·버전 바꾸기)은 아직 없다(#88). 포트 표 버튼은 포폴링이 띄운 내 항목에만 있고([port_actions.dart]),
/// 외부 프로그램이 쓰는 포트는 이름·PID 경고만 한다.
class EnvTab extends StatefulWidget {
  const EnvTab({
    super.key,
    required this.projectId,
    required this.projects,
    required this.env,
    required this.ports,
    required this.runtime,
    required this.runner,
    this.diff,
    this.envFiles = const EnvFileOps(),
    this.onProblems,
  });

  final String projectId;
  final ProjectRepository projects;
  final EnvChecker env;
  final PortProbe ports;
  final RuntimeQuery runtime;
  final Orchestrator runner;

  /// 아직 앱에 없으면 null. 그때는 비교 칸에 기록이 없다고 보인다.
  final EnvDiff? diff;

  /// `.env` 파일 확인·복사.
  final EnvFileOps envFiles;

  /// 다시 점검할 때마다 문제 수를 알린다. 탭 배지가 처음 숫자에 멈춰 있지 않게.
  final void Function(int problems)? onProblems;

  @override
  State<EnvTab> createState() => _EnvTabState();
}

/// 포트 한 줄: 포트, 그 포트를 쓰는 이 프로젝트 항목, 지금 쓰는 곳.
typedef _PortRow = ({int port, String service, PortUsage? usage, ItemRef? owner});

class _EnvTabState extends State<EnvTab> {
  List<EnvCheckResult>? _tools;
  String? _toolsError;
  List<_PortRow> _ports = const [];
  List<EnvChange>? _changes;
  List<Requirement> _requires = const [];
  String? _folder;
  List<EnvFileStatus> _envFiles = const [];
  final _diffKey = GlobalKey();
  var _diffError = false;
  String? _loadError;
  var _loading = true;
  /// 버튼을 누른 뒤 끝날 때까지 다시 못 누르게.
  final _working = <ItemRef>{};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final ProjectConfig? config;
    final String folder;
    try {
      final project = await widget.projects.getProject(widget.projectId);
      config = project.config;
      folder = project.folderPath;
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = '프로젝트 설정을 읽지 못해 환경을 확인하지 못했어요';
        });
      }
      return;
    }
    List<EnvCheckResult>? tools;
    String? toolsError;
    try {
      tools = await widget.env.check(config?.requires ?? const []);
    } catch (_) {
      toolsError = '도구를 확인하지 못했어요';
    }
    final ports = await _portRows(widget.ports, widget.runtime, config);
    final envFiles = await _envFileRows(widget.envFiles, folder, config);
    List<EnvChange>? changes;
    var diffError = false;
    try {
      changes = await widget.diff?.sinceLastSuccess(widget.projectId);
    } catch (_) {
      diffError = true;
    }
    if (!mounted) return;
    setState(() {
      _tools = tools;
      _toolsError = toolsError;
      _ports = ports;
      _changes = changes;
      _requires = config?.requires ?? const [];
      _folder = folder;
      _envFiles = envFiles;
      _diffError = diffError;
      _loadError = null;
      _loading = false;
    });
    // 배지(envProblemCount)와 같은 기준: 맞지 않는 도구 + 다른 곳이 쓰는 포트 + 없는 .env + 달라진 것.
    widget.onProblems?.call((tools?.where((t) => t.status != EnvStatus.passed).length ?? 0) +
        ports.where(_foreign).length +
        envFiles.where((f) => !f.exists).length +
        (changes?.length ?? 0));
  }

  /// 항목 하나를 멈추거나 시작한다. 끝나면 다시 점검해 표를 새로 그린다.
  Future<void> _act(ItemRef busy, Future<ItemResult> Function() run, String failed) async {
    setState(() => _working.add(busy));
    try {
      final r = await run();
      if (r.outcome != ItemOutcome.ok) _say(r.reason ?? failed);
    } catch (e) {
      _say(e is PopolingException ? e.message : '$failed: $e');
    } finally {
      if (mounted) setState(() => _working.remove(busy));
    }
  }

  Future<void> _stopAndStart(ItemRef other, ItemRef mine) async {
    if (!await confirmStopAndStart(context, other: other, mine: mine)) return;
    if (!mounted) return;
    setState(() => _working.add(other));
    try {
      final stopped = await widget.runner.stop(other);
      if (stopped.outcome != ItemOutcome.ok) {
        _say(stopped.reason ?? '$other 항목을 멈추지 못했어요.');
        return;
      }
      final started = await widget.runner.start(mine);
      if (started.outcome != ItemOutcome.ok) _say(started.reason ?? '$mine 항목을 시작하지 못했어요.');
    } catch (e) {
      _say(e is PopolingException ? e.message : '항목을 바꾸지 못했어요: $e');
    } finally {
      if (mounted) setState(() => _working.remove(other));
    }
    await _load();
  }

  Widget _actionCell(_PortRow r) {
    final mine = ItemRef(projectId: widget.projectId, serviceId: r.service);
    final action = portActionFor(
      projectId: widget.projectId,
      service: r.service,
      usage: r.usage,
      owner: r.owner,
      mineUp: _isUp(widget.runner.stateOf(mine)),
    );
    bool busy(ItemRef i) => _working.contains(i) || _loading;
    return switch (action) {
      null => const SizedBox(),
      StopMine(:final item) => Btn('중지', small: true, onPressed: busy(item) ? null : () async {
          await _act(item, () => widget.runner.stop(item), '${item.serviceId} 항목을 멈추지 못했어요');
          await _load();
        }),
      StartMine(:final item) => Btn('시작', small: true, onPressed: busy(item) ? null : () async {
          await _act(item, () => widget.runner.start(item), '${item.serviceId} 항목을 시작하지 못했어요');
          await _load();
        }),
      OtherProject(:final owner, :final mine) => Wrap(spacing: 6, runSpacing: 6, children: [
          Btn('${owner.projectId}으로 이동',
              small: true, onPressed: () => Navigator.maybeOf(context)?.pushNamed('/dashboard', arguments: owner.projectId)),
          Btn('$owner 중지하고 ${mine.serviceId} 시작', small: true, onPressed: busy(owner) ? null : () => _stopAndStart(owner, mine)),
        ]),
    };
  }

  static bool _isUp(ItemState s) => const {
        ItemState.starting, ItemState.running, ItemState.ready, ItemState.stopping, ItemState.waiting, ItemState.readyTimeout,
      }.contains(s);

  void _say(String message) {
    if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (_loadError != null) return Text(_loadError!, style: TextStyle(fontSize: 14, color: C.bad.$2));
    if (_loading && _tools == null && _toolsError == null) return const LinearProgressIndicator();
    final changed = _changes?.length ?? 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
      Row(spacing: 10, children: [
        if (changed > 0) StatusChip('달라진 것 $changed', C.warn),
        Expanded(
          child: Text(
            changed > 0 ? '마지막으로 성공한 실행과 달라진 것이 있어요. 실행이 실패하면 여기부터 보세요.' : '도구와 포트를 확인하고, 마지막으로 성공한 실행과 비교했어요.',
            style: const TextStyle(fontSize: 13, color: C.muted),
          ),
        ),
        if (changed > 0) Btn('자세히 확인하기', small: true, onPressed: _showDiff),
        Btn('환경 다시 점검', small: true, onPressed: _loading ? null : _load),
      ]),
      _portPanel(),
      _toolPanel(),
      if (_envFiles.isNotEmpty && _folder != null) EnvFilePanel(folder: _folder!, files: _envFiles, ops: widget.envFiles, onChanged: _load),
      _diffPanel(),
    ]);
  }

  void _showDiff() {
    final target = _diffKey.currentContext;
    if (target != null) Scrollable.ensureVisible(target, duration: const Duration(milliseconds: 250));
  }

  bool _foreign(_PortRow r) => r.usage is PortInUse && r.owner?.projectId != widget.projectId;

  Widget _portPanel() {
    final busy = _ports.where(_foreign).length;
    final unknown = _ports.where((r) => r.usage == null).length;
    return Panel(
      title: '포트',
      subtitle: '시작하기 전에 비어 있는지 확인해요',
      titleAction: busy > 0
          ? StatusChip('사용 중 $busy', C.port)
          : unknown > 0
              ? StatusChip('확인하지 못함 $unknown', C.idle)
              : const StatusChip('모두 비어 있어요', C.ok),
      child: _ports.isEmpty
          ? const Text('확인할 포트가 없어요.', style: TextStyle(fontSize: 14))
          : SimpleTable(
              minWidth: 760,
              columns: const ['상태', '포트', '쓰는 항목', '지금 쓰는 곳', '동작'],
              rows: [
                for (final r in _ports)
                  [
                    r.usage == null
                        ? const StatusChip('확인하지 못함', C.idle)
                        : _foreign(r)
                            ? const StatusChip('사용 중', C.port)
                            : const StatusChip('정상', C.ok),
                    Text('${r.port}', style: mono),
                    Text(r.service),
                    Text(_whereText(r)),
                    _actionCell(r),
                  ],
              ],
            ),
    );
  }

  String _whereText(_PortRow r) => switch (r.usage) {
        null => '확인하지 못했어요',
        PortFree() => '비어 있음',
        PortInUse() when r.owner?.projectId == widget.projectId => '이 프로젝트의 ${r.owner!.serviceId}',
        PortInUse() when r.owner != null => '${r.owner} · 내 다른 프로젝트',
        PortInUse(:final processName, :final pid) => [processName ?? '알 수 없는 프로그램', if (pid != null) '(PID $pid)'].join(' '),
      };

  Widget _toolPanel() {
    final tools = _tools;
    final bad = tools?.where((t) => t.status != EnvStatus.passed).length ?? 0;
    return Panel(
      title: '버전 확인',
      subtitle: '필요한 도구 버전과 이 컴퓨터에 설치된 버전을 비교해요',
      titleAction: tools == null
          ? null
          : bad > 0
              ? StatusChip('맞지 않음 $bad', C.bad)
              : StatusChip('${tools.length}개 모두 맞아요', C.ok),
      child: _toolsError != null
          ? Text(_toolsError!, style: TextStyle(fontSize: 14, color: C.bad.$2))
          : tools == null || tools.isEmpty
              ? const Text('필요한 도구가 적혀 있지 않아요.', style: TextStyle(fontSize: 14))
              : SimpleTable(
                  minWidth: 760,
                  columns: const ['도구', '필요 버전', '이 컴퓨터', '설치 위치', '결과'],
                  rows: [
                    for (final t in tools)
                      [
                        Text(switch (t.requirement) { CliRequirement(:final cli) => cli, DockerRequirement() => 'Docker' }, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(switch (t.requirement) {
                          CliRequirement(:final version) => version ?? '설치돼 있으면 돼요',
                          DockerRequirement() => '켜져 있어야 해요',
                        }),
                        Text(t.foundVersion ?? '—', style: mono),
                        SelectableText(t.installPath ?? '—', style: mono.copyWith(fontSize: 12, color: C.muted)),
                        Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                          _statusChip(t.status),
                          if (t.message != null) Text(t.message!, style: const TextStyle(fontSize: 12, color: C.muted)),
                        ]),
                      ],
                  ],
                ),
    );
  }

  static StatusChip _statusChip(EnvStatus s) => switch (s) {
        EnvStatus.passed => const StatusChip('맞아요', C.ok),
        EnvStatus.notInstalled => const StatusChip('설치되지 않음', C.bad),
        EnvStatus.versionMismatch => const StatusChip('버전이 맞지 않아요', C.bad),
        EnvStatus.daemonNotRunning => const StatusChip('Docker가 꺼져 있어요', C.bad),
        EnvStatus.checkFailed => const StatusChip('확인하지 못함', C.idle),
      };

  Widget _diffPanel() {
    final changes = _changes;
    return Panel(
      key: _diffKey,
      title: '마지막 성공 때와 달라진 것',
      subtitle: changes == null || changes.isEmpty ? null : '실행이 실패하면 여기부터 보세요',
      titleAction: changes == null || changes.isEmpty ? null : StatusChip('${changes.length}가지', C.warn),
      child: _diffError
          ? Text('마지막 성공 환경과 비교하지 못했어요', style: TextStyle(fontSize: 14, color: C.bad.$2))
          : changes == null
          ? const Text('아직 성공한 실행 기록이 없어요.', style: TextStyle(fontSize: 14))
          : changes.isEmpty
              ? const Text('마지막으로 성공했을 때와 같아요.', style: TextStyle(fontSize: 14))
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
                  for (final c in changes) EnvChangeTile(key: ValueKey('change-${c.name}'), change: c, requires: _requires),
                ]),
    );
  }
}

/// 이 프로젝트 프로세스 항목의 포트를 하나씩 확인한다. 확인하지 못한 포트는 사용 정보 없이 둔다.
Future<List<_PortRow>> _portRows(PortProbe ports, RuntimeQuery runtime, ProjectConfig? config) async {
  final rows = <_PortRow>[];
  for (final s in config?.services.whereType<ProcessService>() ?? const <ProcessService>[]) {
    for (final port in s.ports) {
      PortUsage? usage;
      ItemRef? owner;
      try {
        usage = await ports.whoUses(port);
        if (usage case final PortInUse inUse) owner = await runtime.ownerOf(inUse);
      } catch (_) {
        // 확인하지 못하면 비어 있는 것으로 보이지 않게 usage 없이 둔다
      }
      rows.add((port: port, service: s.id, usage: usage, owner: owner));
    }
  }
  return rows;
}

/// 탭 배지: 맞지 않는 도구 + 다른 곳이 쓰는 포트 + 없는 .env + 달라진 것 수. 확인하지 못한 칸은 세지 않는다.
Stream<int> envProblemCount({
  required String projectId,
  required ProjectRepository projects,
  required EnvChecker env,
  required PortProbe ports,
  required RuntimeQuery runtime,
  EnvDiff? diff,
  EnvFileOps envFiles = const EnvFileOps(),
  Stream<int> updates = const Stream.empty(),
}) async* {
  final project = await projects.getProject(projectId);
  final config = project.config;
  var n = 0;
  n += (await _envFileRows(envFiles, project.folderPath, config)).where((f) => !f.exists).length;
  try {
    n += (await env.check(config?.requires ?? const [])).where((t) => t.status != EnvStatus.passed).length;
  } catch (_) {}
  n += (await _portRows(ports, runtime, config)).where((r) => r.usage is PortInUse && r.owner?.projectId != projectId).length;
  try {
    n += (await diff?.sinceLastSuccess(projectId))?.length ?? 0;
  } catch (_) {}
  yield n;
  yield* updates; // 환경 점검 탭이 다시 점검한 숫자
}

/// 항목들의 `envFile` 상태. 읽다가 문제가 생기면 칸을 비운다(다른 칸은 그대로).
Future<List<EnvFileStatus>> _envFileRows(EnvFileOps ops, String folder, ProjectConfig? config) async {
  try {
    return await ops.statuses(folder, config?.services ?? const []);
  } catch (_) {
    return const [];
  }
}
