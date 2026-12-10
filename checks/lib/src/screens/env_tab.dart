import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../env/cli_location.dart';
import '../env/env_file.dart';
import '../env/tool_finder.dart';
import '../fix/fix_recipe.dart';
import '../fix/fix_runner.dart';
import '../fix/running_fixes.dart';
import 'env_change_view.dart';
import 'env_file_panel.dart';
import 'fix_dialogs.dart';
import 'tool_suggest_panel.dart';
import '../port_owner/docker_holder.dart';
import '../port_owner/port_owner_lookup.dart';

/// 프로젝트 화면 환경 점검 탭(FR-06·07·16, 목업 v2 4번): 포트, 도구 버전, 마지막 성공 때와 달라진 것.
///
/// 도구 버전 표의 [설치하기]·[버전 바꾸기](#88, FR-07)는 [fixFor] 가 정한 대로 확인 창을 거쳐 실행하거나 안내 창을 띄운다. 포트 표는 보기만 한다(버튼 없음).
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
    this.toolFinder,
    this.onProblems,
    this.recorded = const Stream.empty(),
    this.fixRunner = runFixCommands,
    this.fixes,
    this.hasCli = _hasCli,
    this.fixOs,
    this.docker = _noDocker,
  });

  /// Docker 가 듣는 포트의 컨테이너를 알아낸다. 앱에서는 [dockerHolder] 를 넘긴다.
  final DockerHolderLookup docker;

  static bool _hasCli(String cli) => locateCliForPlatform(cli) != null;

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

  /// 프로젝트 파일에서 필요한 도구를 찾는다(#306). 없으면 제안 칸을 만들지 않는다(위젯 테스트는 실제 파일을 못 기다려서 앱이 넘긴다).
  final ToolFinder? toolFinder;

  /// 다시 점검할 때마다 문제 수를 알린다. 탭 배지가 처음 숫자에 멈춰 있지 않게.
  final void Function(EnvProblems problems)? onProblems;

  /// "마지막 성공 환경"을 새로 저장한 프로젝트 ID. 받으면 달라진 것을 다시 비교한다.
  final Stream<String> recorded;

  /// 도는 중인 [설치하기]·[버전 바꾸기].
  final RunningFixes? fixes;

  /// [설치하기]·[버전 바꾸기] 명령을 실행한다.
  final FixRunner fixRunner;

  /// 도구 관리자(brew·winget·nvm)가 있는지. 버튼을 누를 때 본다.
  final bool Function(String cli) hasCli;

  /// 명령표를 고를 OS. null 이면 이 컴퓨터.
  final FixOs? fixOs;

  @override
  State<EnvTab> createState() => _EnvTabState();
}

Future<DockerHolder?> _noDocker(int port) async => null;

/// 포트 한 줄: 포트, 그 포트를 쓰는 이 프로젝트 항목, 지금 쓰는 곳.
/// [holder] 는 밖의 Docker 가 쓸 때의 컨테이너 이름. [mine] 이면 이 항목의 compose 파일로 켜 둔 것이다(#265).
typedef _PortRow = ({int port, String service, bool compose, PortUsage? usage, ItemRef? owner, String? holder, bool mine});

class _EnvTabState extends State<EnvTab> {
  List<EnvCheckResult>? _tools;
  String? _toolsError;
  List<_PortRow> _ports = const [];
  List<EnvChange>? _changes;
  List<Requirement> _requires = const [];
  ProjectConfig? _config;
  String? _folder;
  List<EnvFileStatus> _envFiles = const [];
  /// 프로젝트 파일에서 찾았지만 아직 `requires` 에 없는 도구.
  List<FoundTool> _suggested = const [];
  var _diffOpen = false;
  var _diffError = false;
  String? _loadError;
  var _loading = true;
  /// 마지막으로 점검을 마친 시각(맨 위 안내 "· 14:32에 점검").
  DateTime? _checkedAt;
  /// [환경 다시 점검]을 눌러 점검하는 중(빨리 끝나도 잠깐은 보이게).
  var _rechecking = false;
  StreamSubscription<RunEvent>? _events;
  late final RunningFixes _fixes = widget.fixes ?? RunningFixes();
  /// 지난번 알림 때 돌던 도구. 여기서 빠지면 끝난 것이라 다시 점검한다.
  var _wasFixing = <String>{};
  var _refreshingPorts = false;
  /// 확인하는 중에 알림이 와서, 지금 확인이 끝나면 한 번 더 봐야 한다.
  var _portsStale = false;
  var _diffStale = false;
  StreamSubscription<String>? _recorded;
  /// Docker 를 확인하지 못해 자동으로 다시 확인하는 중(#273). [_loads] 는 늦게 온 옛 답을 버리려고 센다.
  static const _dockerRetryAfter = Duration(seconds: 5);
  static const _dockerRetryMax = 6;
  Timer? _dockerTimer;
  var _dockerRetrying = false;
  var _dockerChecking = false;
  /// 창으로 돌아오면 Docker 를 켜고 온 것일 수 있어 다시 확인한다.
  late final AppLifecycleListener _lifecycle;
  var _dockerRetries = 0;
  var _loads = 0;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _onResume);
    _wasFixing = {..._fixes.running.keys};
    _fixes.addListener(_onFixes);
    unawaited(_load());
    // 항목 상태가 바뀌면(앱을 켠 뒤 실행 기록을 되찾을 때, 다른 화면에서 시작·중지할 때) 포트 표만 다시 그린다.
    _events = widget.runner.events.listen((e) {
      if (e is ItemStateChanged) unawaited(_refreshPorts());
    });
    _recorded = widget.recorded.where((id) => id == widget.projectId).listen((_) => unawaited(_refreshDiff()));
  }

  @override
  void dispose() {
    _fixes.removeListener(_onFixes);
    unawaited(_events?.cancel());
    unawaited(_recorded?.cancel());
    _dockerTimer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  /// 포트 표만 다시 확인한다(도구 버전은 그대로). 전체 점검 중이거나 이미 확인 중이면 끝난 뒤 한 번 더 본다.
  /// 버리면 [전체 실행]처럼 알림이 몰릴 때 마지막 상태를 놓친다.
  Future<void> _refreshPorts() async {
    if (!mounted) return;
    if (_loading || _refreshingPorts) {
      _portsStale = true;
      return;
    }
    _refreshingPorts = true;
    try {
      do {
        _portsStale = false;
        final ports = await _portRows(widget.ports, widget.runtime, _config, _folder, widget.docker);
        if (!mounted) return;
        setState(() => _ports = ports);
        _reportProblems();
      } while (_portsStale && !_loading);
    } finally {
      _refreshingPorts = false;
    }
  }

  /// Docker 만 한 번 확인한다(켜고 왔을 수도, 끄고 왔을 수도 있다). 답이 없으면 자동 확인으로 이어진다.
  void _onResume() {
    if (_loading || _dockerRetrying || _dockerChecking) return;
    if (!(_tools?.any((t) => t.requirement is DockerRequirement) ?? false)) return;
    _dockerRetries = 0;
    unawaited(_checkDocker(auto: false));
  }

  void _scheduleDockerRetry() {
    _dockerRetrying = true;
    _dockerTimer = Timer(_dockerRetryAfter, () => unawaited(_checkDocker(auto: true)));
  }

  /// Docker 만 다시 확인한다. 자동 확인([auto])은 켜지는 도중에 '꺼짐'이 올 수 있어, 켜지거나 [_dockerRetryMax]번이 될 때까지 계속한다.
  Future<void> _checkDocker({required bool auto}) async {
    final load = _loads;
    final tools = _tools;
    if (tools == null) return;
    if (auto) _dockerRetries++;
    _dockerChecking = true;
    final docker = [for (final t in tools) if (t.requirement is DockerRequirement) t.requirement];
    List<EnvCheckResult> results;
    try {
      results = await widget.env.check(docker);
    } catch (_) {
      results = const [];
    }
    _dockerChecking = false;
    if (!mounted || load != _loads) return; // 그 사이 전체 점검이 다시 시작됐다
    final passed = results.isNotEmpty && results.every((r) => r.status == EnvStatus.passed);
    final wasPassed = _tools!.where((t) => t.requirement is DockerRequirement).every((t) => t.status == EnvStatus.passed);
    setState(() {
      if (results.length == docker.length) {
        var next = 0;
        _tools = [for (final t in _tools!) t.requirement is DockerRequirement ? results[next++] : t];
      }
      final again = auto ? _dockerRetries < _dockerRetryMax : results.any((r) => r.status == EnvStatus.checkFailed);
      if (!passed && again) {
        _scheduleDockerRetry();
      } else {
        _dockerRetrying = false;
      }
    });
    _reportProblems();
    // Docker 가 켜지거나 꺼지면 포트를 쓰는 컨테이너와 "달라진 것"도 달라질 수 있다.
    if (passed != wasPassed) {
      unawaited(_refreshPorts());
      unawaited(_refreshDiff());
    }
  }

  /// "달라진 것"만 다시 비교한다. 전체 점검 중이면 끝난 뒤에 한다.
  Future<void> _refreshDiff() async {
    if (!mounted) return;
    if (_loading) {
      _diffStale = true;
      return;
    }
    List<EnvChange>? changes;
    var failed = false;
    try {
      changes = await widget.diff?.sinceLastSuccess(widget.projectId);
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      if (changes?.isEmpty ?? true) _diffOpen = false; // 알림이 다시 생기면 접힌 채로
      _changes = changes;
      _diffError = failed;
    });
    _reportProblems();
  }

  /// 배지(envProblemCount)와 같은 기준: 맞지 않는 도구 + 다른 곳이 쓰는 포트 + 없는 .env + 달라진 것.
  void _reportProblems() => widget.onProblems?.call((
        setup: (_tools?.where((t) => t.status != EnvStatus.passed).length ?? 0) + _envFiles.where((f) => !f.exists).length,
        busy: _ports.where(_foreign).length,
        changes: _changes?.length ?? 0,
      ));

  /// 설치·바꾸기가 시작하거나 끝났다. 끝난 것이 있으면 새 버전을 읽는다.
  void _onFixes() {
    if (!mounted) return;
    final now = {..._fixes.running.keys};
    final done = _wasFixing.difference(now).isNotEmpty;
    _wasFixing = now;
    setState(() {});
    if (done) unawaited(_load());
  }

  Future<void> _load() async {
    if (!mounted) return; // 오래 걸리는 일을 기다린 사이에 화면이 닫혔을 수 있다(#258)
    _loads++;
    _dockerTimer?.cancel();
    _dockerRetrying = false;
    _dockerRetries = 0;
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
    _portsStale = false; // 지금부터 읽으니 앞서 온 알림은 반영된다
    final ports = await _portRows(widget.ports, widget.runtime, config, folder, widget.docker);
    final envFiles = await _envFileRows(widget.envFiles, folder, config);
    final found = await _findTools(folder, config);
    _diffStale = false;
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
      if (changes?.isEmpty ?? true) _diffOpen = false; // 알림이 다시 생기면 접힌 채로
      _changes = changes;
      _requires = config?.requires ?? const [];
      _config = config;
      _folder = folder;
      _envFiles = envFiles;
      _suggested = found;
      _diffError = diffError;
      _loadError = null;
      _loading = false;
      _checkedAt = DateTime.now();
      if (tools?.any((t) => t.requirement is DockerRequirement && t.status == EnvStatus.checkFailed) ?? false) _scheduleDockerRetry();
    });
    _reportProblems();
    if (_portsStale) unawaited(_refreshPorts());
    if (_diffStale) unawaited(_refreshDiff());
  }

  /// 프로젝트 파일에서 찾은 도구 중 아직 `requires` 에 없는 것. 설정이 없는 프로젝트는 넣을 곳이 없어 비운다.
  /// 찾지 못해도 점검은 그대로 한다.
  Future<List<FoundTool>> _findTools(String folder, ProjectConfig? config) async {
    final finder = widget.toolFinder;
    if (config == null || finder == null) return const [];
    try {
      final have = {for (final r in config.requires) requirementName(r)};
      return [for (final t in await finder.find(folder)) if (!have.contains(t.cli)) t];
    } catch (_) {
      return const [];
    }
  }

  /// [추가]: 고른 도구를 `requires` 끝에 넣고 다시 점검한다. 그 사이 다른 곳에서 들어간 도구는 건너뛴다.
  Future<void> _addTools(List<FoundTool> tools) async {
    try {
      final p = await widget.projects.getProject(widget.projectId);
      final c = p.config;
      if (c == null) return;
      final have = {for (final r in c.requires) requirementName(r)};
      final add = [for (final t in tools) if (!have.contains(t.cli)) t.requirement];
      if (add.isNotEmpty) await widget.projects.updateProject(p.copyWith(config: c.copyWith(requires: [...c.requires, ...add])));
      _say(add.isEmpty ? '이미 들어 있어요' : '${add.map(requirementName).join(', ')} 를 필요한 도구에 추가했어요');
    } catch (_) {
      _say('도구를 추가하지 못했어요');
    }
    await _load();
  }

  /// `requires` 가 비어 있을 때만 실행 항목에서 뽑아 popoling.yaml 에 채운다. 적어 둔 값은 건드리지 않는다.
  /// 채웠으면 그 개수, 아니면 0.
  Future<int> _fillRequires() async {
    try {
      final p = await widget.projects.getProject(widget.projectId);
      final c = p.config;
      if (c == null || c.requires.isNotEmpty) return 0;
      final found = requirementsFor(c.services);
      if (found.isEmpty) return 0;
      await widget.projects.updateProject(p.copyWith(config: c.copyWith(requires: found)));
      return found.length;
    } catch (_) {
      return 0; // 못 채워도 점검은 그대로 한다
    }
  }

  /// [환경 다시 점검]. 점검이 금방 끝나도 진행 중이었다는 걸 알 수 있게 잠깐은 "점검 중…"을 보여 주고, 끝나면 알린다.
  Future<void> _recheck() async {
    setState(() => _rechecking = true);
    final filled = await _fillRequires();
    await Future.wait([_load(), Future<void>.delayed(const Duration(milliseconds: 500))]);
    if (!mounted) return;
    setState(() => _rechecking = false);
    if (_loadError == null) {
      _say(filled > 0 ? '환경을 다시 점검했어요. 필요한 도구 $filled개를 popoling.yaml 의 requires 에 채웠어요' : '환경을 다시 점검했어요');
    }
  }

  /// 진행 중인 동작: 누를 수 없는 작은 버튼에 도는 동그라미와 "…하는 중" 글자(모양은 [Btn] small 과 같게).
  static Widget _doing(String label) => OutlinedButton(
        onPressed: null,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 32),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          side: const BorderSide(color: C.borderStrong),
          backgroundColor: C.surface,
          textStyle: const TextStyle(fontFamily: bodyFont, fontSize: 13, fontWeight: FontWeight.w500),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
          const RunnerLoader(size: 20),
          Text(label),
        ]),
      );

  void _say(String message) {
    if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (_loadError != null) return Text(_loadError!, style: TextStyle(fontSize: 14, color: C.bad.$2));
    if (_loading && _tools == null && _toolsError == null) return const Loading('환경 정보를 불러오는 중이에요…');
    final changes = _changes ?? const <EnvChange>[];
    final at = _checkedAt;
    final checking = _loading || _rechecking;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
      Row(spacing: 10, children: [
        Expanded(
          child: Text(
            [
              '도구와 포트를 확인하고, 마지막으로 성공한 실행과 비교했어요',
              if (at != null) '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}에 점검',
            ].join(' · '),
            style: const TextStyle(fontSize: 13, color: C.text2),
          ),
        ),
        Btn(checking ? '점검 중…' : '환경 다시 점검', small: true, onPressed: checking ? null : _recheck),
      ]),
      if (_diffError)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: _noticeBox,
          child: Text('마지막 성공 환경과 비교하지 못했어요', style: TextStyle(fontSize: 13, color: C.bad.$2)),
        ),
      if (changes.isNotEmpty) _diffNotice(changes),
      _portPanel(),
      _toolPanel(),
      if (_suggested.isNotEmpty) ToolSuggestPanel(found: _suggested, onAdd: _addTools),
      if (_envFiles.isNotEmpty && _folder != null) EnvFilePanel(folder: _folder!, files: _envFiles, ops: widget.envFiles, onChanged: _load),
    ]);
  }

  static final _noticeBox = BoxDecoration(color: C.surface, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(10));

  /// 마지막 성공 때와 달라진 것: 한 줄 알림. [자세히 확인하기]를 누르면 같은 상자 안에 상세 표를 펼친다.
  Widget _diffNotice(List<EnvChange> changes) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: _noticeBox,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
            child: Row(spacing: 10, children: [
              StatusChip('달라진 것 ${changes.length}', C.warn),
              Expanded(
                child: Text(
                  '마지막으로 성공했을 때와 환경이 달라졌어요 · ${changes.map((c) => changeShortLabel(c.name)).join(' · ')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              TextButton(
                onPressed: () => setState(() => _diffOpen = !_diffOpen),
                style: TextButton.styleFrom(foregroundColor: C.primary, minimumSize: const Size(0, 32)),
                child: Row(mainAxisSize: MainAxisSize.min, spacing: 2, children: [
                  Text(_diffOpen ? '접기' : '자세히 확인하기', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  Icon(_diffOpen ? Icons.expand_less : Icons.expand_more, size: 18),
                ]),
              ),
            ]),
          ),
          if (_diffOpen)
            DecoratedBox(
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.divider))),
              child: Padding(padding: const EdgeInsets.only(top: 1), child: EnvChangeTable(changes: changes, requires: _requires)),
            ),
        ]),
      );

  bool _foreign(_PortRow r) => _isForeign(r, widget.projectId);

  /// 표가 카드 양 끝까지 차게(목업 v2). 표가 아닌 안내 글은 [_note] 로 안쪽 여백을 준다.
  static const _tablePadding = EdgeInsets.only(top: 12);

  static Widget _note(String text, {Color? color}) =>
      Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: Text(text, style: TextStyle(fontSize: 14, color: color)));

  Widget _portPanel() {
    final busy = _ports.where(_foreign).length;
    final unknown = _ports.where((r) => r.usage == null).length;
    return Panel(
      title: '포트',
      subtitle: '시작하기 전에 비어 있는지 확인해요',
      padding: _tablePadding,
      titleAction: busy > 0
          ? StatusChip('사용 중 $busy', C.warn)
          : unknown > 0
              ? StatusChip('확인하지 못함 $unknown', C.idle)
              : const StatusChip('모두 비어 있어요', C.ok),
      child: _ports.isEmpty
          ? _note('확인할 포트가 없어요.')
          : SimpleTable(
              minWidth: 760,
              columns: const ['상태', '포트', '쓰는 항목', '지금 쓰는 곳'],
              rows: [
                for (final r in _ports)
                  [
                    _portChip(r),
                    Text('${r.port}', style: mono),
                    Text(r.service),
                    _whereCell(r),
                  ],
              ],
            ),
    );
  }

  /// 상태 칩. 마우스를 올리면 무슨 뜻인지 한 줄 설명(색만으로 구분하지 않게 글자도 함께).
  Widget _portChip(_PortRow r) {
    final (label, tone, why) = switch (r.usage) {
      PortInUse() when r.mine => ('정상', C.ok, '포폴링 밖에서 켜 둔 같은 Docker예요. 그대로 쓰고, 포폴링이 끄지 않아요.'),
      null => ('확인하지 못함', C.idle, '이 포트를 누가 쓰는지 확인하지 못했어요. [환경 다시 점검]을 눌러 보세요.'),
      PortInUse() when r.owner != null && r.owner!.projectId != widget.projectId =>
        ('사용 중', C.warn, '내 다른 프로젝트가 쓰고 있어요. 그 항목을 중지하면 ${r.service}을(를) 시작할 수 있어요.'),
      PortInUse() when r.owner == null =>
        ('사용 중', C.warn, (r.usage! as PortInUse).pid == null
            ? '포폴링이 띄우지 않은 프로그램이 쓰고 있고, 포폴링이 대신 끌 수 없어요. 그 프로그램(Docker라면 그 컨테이너)을 직접 끄거나 포트를 바꿔 주세요.'
            : '포폴링이 띄우지 않은 프로그램이 쓰고 있어요. 그 프로그램을 직접 끄거나 포트를 바꿔 주세요.'),
      _ => ('정상', C.ok, '이 포트를 쓸 수 있어요. 이 프로젝트 항목이 쓰고 있거나 비어 있어요.'),
    };
    return Tooltip(message: why, child: StatusChip(label, tone));
  }

  Widget _whereCell(_PortRow r) => switch (r.usage) {
        PortInUse() when r.owner != null && r.owner!.projectId != widget.projectId => Text.rich(TextSpan(children: [
            TextSpan(text: '${r.owner}', style: const TextStyle(fontWeight: FontWeight.w600)),
            const TextSpan(text: ' · 내 다른 프로젝트'),
          ])),
        PortFree() => const Text('비어 있음', style: TextStyle(color: C.muted)),
        null => const Text('확인하지 못했어요'),
        PortInUse() when r.owner != null => Text('이 프로젝트의 ${r.owner!.serviceId}'),
        final PortInUse u => Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
            for (final (name, kind) in _outsiders(r, u))
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name),
                if (kind != null) Text(kind, style: const TextStyle(fontSize: 12, color: C.muted)),
              ]),
          ]),
      };

  static bool _isUp(ItemState s) => const {
        ItemState.starting, ItemState.running, ItemState.ready, ItemState.stopping, ItemState.waiting, ItemState.readyTimeout,
      }.contains(s);

  /// 포폴링이 띄우지 않은 Docker 가 듣는 포트인가. Docker 항목이면 컨테이너 주인이 없을 때, 프로세스 항목은 꺼져 있을 때만
  /// (켜져 있으면 그 명령이 Docker 로 연 것일 수 있다).
  static bool isOutsideDocker({required PortUsage? usage, required ItemRef? owner, required bool compose, required bool mineUp}) =>
      usage is PortInUse && owner == null && isDockerProxy(usage.processName) && (compose || !mineUp);

  /// 포폴링이 띄우지 않은 쪽의 이름과 그 아래 작게 적을 종류.
  /// 이 줄의 항목이 켜져 있으면 내 것일 수도 있어 종류를 적지 않는다.
  List<(String, String?)> _outsiders(_PortRow r, PortInUse u) {
    final mineUp = _isUp(widget.runner.stateOf(ItemRef(projectId: widget.projectId, serviceId: r.service)));
    if (isOutsideDocker(usage: u, owner: r.owner, compose: r.compose, mineUp: mineUp)) {
      final names = u.processName!.split(listenerSeparator);
      // wslrelay 만 있으면 Docker 없이 WSL 안에서 켠 서버일 수 있다
      final wslOnly = names.where(isDockerProxy).every((n) => n.toLowerCase().startsWith('wslrelay'));
      return [
        wslOnly
            ? ('WSL', '포폴링 밖에서 켬')
            : ('Docker', ['Docker Desktop', ?r.holder, if (r.mine) '포폴링 밖에서 켜 둠', if (r.mine) '포폴링으로 켜려면 먼저 꺼 주세요'].join(' · ')),
        for (final n in names.where((n) => !isDockerProxy(n))) (n, 'PC 프로그램'),
      ];
    }
    final name = [u.processName ?? '알 수 없는 프로그램', if (u.pid != null) '(PID ${u.pid})'].join(' ');
    return [(name, mineUp || u.processName == null ? null : 'PC 프로그램')];
  }

  String? _toolMessage(EnvCheckResult t) => _dockerRetrying && t.requirement is DockerRequirement && t.status != EnvStatus.passed
      ? '켜지는 중일 수 있어요. 잠시 뒤 자동으로 다시 확인해요.'
      : t.message;

  Widget _toolPanel() {
    final tools = _tools;
    final bad = tools?.where((t) => t.status != EnvStatus.passed).length ?? 0;
    return Panel(
      title: '버전 확인',
      subtitle: '필요한 도구 버전과 이 컴퓨터에 설치된 버전을 비교해요',
      padding: _tablePadding,
      titleAction: tools == null
          ? null
          : bad > 0
              ? StatusChip('맞지 않음 $bad', C.bad)
              : StatusChip('${tools.length}개 모두 맞아요', C.ok),
      child: _toolsError != null
          ? _note(_toolsError!, color: C.bad.$2)
          : tools == null || tools.isEmpty
              ? _note('필요한 도구가 적혀 있지 않아요.')
              : SimpleTable(
                  minWidth: 760,
                  columns: const ['도구', '필요 버전', '이 컴퓨터', '결과', '설치 위치'],
                  rows: [
                    for (final t in tools)
                      [
                        Text(switch (t.requirement) { CliRequirement(:final cli) => cli, DockerRequirement() => 'Docker', SdkRequirement(:final kind) => _sdkLabel(kind) }, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(switch (t.requirement) {
                          CliRequirement(:final version) => version == null ? '설치돼 있으면 돼요' : versionLabel(version),
                          DockerRequirement() => '켜짐',
                          SdkRequirement() => '설치돼 있으면 돼요',
                        }),
                        Text(_found(t), style: mono),
                        Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                          _statusChip(t.status),
                          if (_toolMessage(t) case final message?) Text(message, style: const TextStyle(fontSize: 12, color: C.muted)),
                          ..._fixCell(t),
                        ]),
                        t.installPath == null
                            ? const Text('—', style: TextStyle(color: C.muted))
                            : Tooltip(
                                message: t.installPath!,
                                child: Text(t.installPath!, maxLines: 1, overflow: TextOverflow.ellipsis, style: mono.copyWith(fontSize: 12, color: C.muted)),
                              ),
                      ],
                  ],
                ),
    );
  }

  static String _toolName(EnvCheckResult t) => switch (t.requirement) { CliRequirement(:final cli) => cli, DockerRequirement() => 'docker', SdkRequirement(:final kind) => kind };

  static String _sdkLabel(String kind) => kind == SdkRequirement.xcode ? 'Xcode' : 'Android SDK';

  /// 결과 칸 아래 [설치하기]·[버전 바꾸기](#88). 표에 없는 도구는 직접 설치 안내 한 줄.
  List<Widget> _fixCell(EnvCheckResult t) {
    final tool = _toolName(t);
    final note = _fixNote(tool, t.status);
    final fixable = t.status == EnvStatus.notInstalled || t.status == EnvStatus.versionMismatch;
    final noteText = note == null ? null : Text(note, style: TextStyle(fontSize: 12, color: C.bad.$2));
    if (!fixable) return [?noteText];
    final known = fixFor(t, os: widget.fixOs ?? currentFixOs, has: (_) => true) != null;
    if (!known) {
      final guide = installGuideFor(tool);
      if (guide == null) return [const Text('직접 설치해 주세요', style: TextStyle(fontSize: 12, color: C.muted))];
      return [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Btn('설치 안내',
              icon: Icons.help_outline_rounded,
              small: true,
              onPressed: _loading
                  ? null
                  : () async {
                      if (await showFixGuide(context, guide) && mounted) await _recheck();
                    }),
        ),
      ];
    }
    final install = t.status == EnvStatus.notInstalled;
    return [
      ?noteText,
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: _fixes.running.containsKey(tool)
            ? _doing(_fixes.running[tool]!)
            : Btn(install ? '설치하기' : '버전 바꾸기',
                icon: install ? Icons.download_rounded : Icons.swap_horiz_rounded,
                small: true,
                onPressed: _loading || _fixes.running.isNotEmpty ? null : () => _fix(t)),
      ),
    ];
  }

  /// 마지막 설치·바꾸기가 실패했거나, 끝났는데 아직 못 찾을 때 그 줄에 보여 줄 말.
  String? _fixNote(String tool, EnvStatus status) {
    final done = _fixes.finished(tool);
    if (done == null || status == EnvStatus.passed) return null;
    final r = done.result;
    if (!r.ok) return '${commandLine(r.failed!)} 이(가) 실패했어요${r.output.isEmpty ? '.' : ': ${r.output}'}';
    // Windows 는 설치로 바뀐 PATH 가 이미 떠 있는 앱에는 적용되지 않는다.
    return done.install && status == EnvStatus.notInstalled ? '설치는 끝났어요. 포폴링을 다시 켜야 찾을 수 있어요.' : null;
  }

  /// 누른 순간 도구 관리자가 있는지 보고 실행할 일을 정한다. 실행은 확인 창에서 [설치하기]·[바꾸기]를 눌렀을 때만.
  Future<void> _fix(EnvCheckResult t) async {
    final plan = fixFor(t, os: widget.fixOs ?? currentFixOs, has: widget.hasCli);
    switch (plan) {
      case null:
        return;
      case GuideFix():
        if (await showFixGuide(context, plan) && mounted) await _recheck();
      case RunFix(:final tool, :final install):
        if (!await confirmFix(context, plan) || !mounted) return;
        // 알림 창구는 앱에 하나라서 미리 잡아 두면, 설치가 끝날 때 다른 화면에 있어도 알릴 수 있다.
        final messenger = ScaffoldMessenger.maybeOf(context);
        final r = await _fixes.run(tool, install: install, commands: plan.commands, runner: widget.fixRunner);
        if (messenger == null || !messenger.mounted) return;
        messenger.showSnackBar(SnackBar(
            content: Text(r.ok
                ? (install ? '$tool을(를) 설치했어요' : '$tool 버전을 바꿨어요')
                : '$tool ${install ? '설치' : '버전 바꾸기'}에 실패했어요. 환경 점검 탭에서 확인해 주세요')));
    }
  }

  /// '이 컴퓨터' 칸: 버전, Docker 는 켜짐·꺼짐을 붙인다(목업 v2 "27.1 · 켜짐").
  static String _found(EnvCheckResult t) {
    final v = t.foundVersion;
    if (t.requirement is! DockerRequirement) return v ?? '—';
    final power = switch (t.status) {
      EnvStatus.passed => '켜짐',
      EnvStatus.daemonNotRunning => '꺼짐',
      _ => null,
    };
    final text = [?v, ?power].join(' · ');
    return text.isEmpty ? '—' : text;
  }

  static StatusChip _statusChip(EnvStatus s) => switch (s) {
        EnvStatus.passed => const StatusChip('맞아요', C.ok),
        EnvStatus.notInstalled => const StatusChip('설치되지 않음', C.bad),
        EnvStatus.versionMismatch => const StatusChip('버전이 맞지 않아요', C.bad),
        EnvStatus.daemonNotRunning => const StatusChip('Docker가 꺼져 있어요', C.bad),
        EnvStatus.checkFailed => const StatusChip('확인하지 못함', C.idle),
      };

}

/// 이 프로젝트 프로세스·Docker 항목에 적은 포트를 하나씩 확인한다. 확인하지 못한 포트는 사용 정보 없이 둔다.
Future<List<_PortRow>> _portRows(
    PortProbe ports, RuntimeQuery runtime, ProjectConfig? config, String? folder, DockerHolderLookup docker) async {
  final rows = <_PortRow>[];
  for (final s in config?.services ?? const <ServiceConfig>[]) {
    final servicePorts = switch (s) { ProcessService(:final ports) || ComposeService(:final ports) => ports, _ => const <int>[] };
    for (final port in servicePorts) {
      PortUsage? usage;
      ItemRef? owner;
      try {
        usage = await ports.whoUses(port);
        if (usage case final PortInUse inUse) owner = await runtime.ownerOf(inUse);
      } catch (_) {
        // 확인하지 못하면 비어 있는 것으로 보이지 않게 usage 없이 둔다
      }
      DockerHolder? holder;
      if (usage case final PortInUse u when owner == null && isDockerProxy(u.processName)) {
        try {
          holder = await docker(port);
        } catch (_) {
          // 이름을 못 읽으면 지금처럼 "사용 중"
        }
      }
      rows.add((
        port: port,
        service: s.id,
        compose: s is ComposeService,
        usage: usage,
        owner: owner,
        holder: holder?.name,
        mine: s is ComposeService && holder != null && folder != null && _sameCompose(folder, s, holder),
      ));
    }
  }
  return rows;
}

bool _isForeign(_PortRow r, String projectId) => r.usage is PortInUse && r.owner?.projectId != projectId && !r.mine;

/// [holder] 가 [service] 의 compose 파일·서비스로 밖에서 켠 컨테이너인지(`compose/` 가 시작할 때 보는 것과 같은 기준).
bool _sameCompose(String folder, ComposeService service, DockerHolder holder) {
  if (holder.composeProject.startsWith('popoling-')) return false;
  if (service.services.isNotEmpty && !service.services.contains(holder.service)) return false;
  final file = Directory(folder).absolute.uri.resolve(service.file.replaceAll(r'\', '/')).toFilePath();
  return holder.composeFiles.any((f) {
    try {
      return FileSystemEntity.identicalSync(f, file);
    } on FileSystemException {
      return false;
    }
  });
}

/// 환경 점검 탭이 배지에 넘기는 문제 수. [setup] 은 맞지 않는 도구 + 없는 .env, [busy] 는 다른 곳이 쓰는 포트.
typedef EnvProblems = ({int setup, int busy, int changes});

/// 탭 배지: 맞지 않는 도구 + 다른 곳이 쓰는 포트 + 없는 .env + 달라진 것 수. 확인하지 못한 칸은 세지 않는다.
///
/// 환경 점검 탭을 열지 않아도 바뀌게 직접 듣는다. 항목 상태([events])가 바뀌면 포트만, 성공 환경이
/// 저장되면([recorded]) 달라진 것도 다시 센다. [updates] 는 탭이 방금 점검한 값이라 그대로 쓰고 다시 점검하지 않는다
/// (도구 점검은 한 번마다 명령을 여러 개 띄운다).
Stream<int> envProblemCount({
  required String projectId,
  required ProjectRepository projects,
  required EnvChecker env,
  required PortProbe ports,
  required RuntimeQuery runtime,
  EnvDiff? diff,
  EnvFileOps envFiles = const EnvFileOps(),
  Stream<EnvProblems> updates = const Stream.empty(),
  Stream<RunEvent> events = const Stream.empty(),
  Stream<String> recorded = const Stream.empty(),
  DockerHolderLookup docker = _noDocker,
}) {
  final subscriptions = <StreamSubscription<Object>>[];
  late final StreamController<int> out;
  var live = true;
  var counting = false;
  var again = false;
  var setupStale = true; // 도구·.env (사용자가 탭에서 고칠 때만 바뀐다)
  var diffStale = true;
  var setup = 0;
  var busy = 0;
  var changes = 0;
  var reports = 0; // 탭이 보낸 횟수. 세는 사이에 늘었으면 탭 값이 더 새것이다

  Future<void> count() async {
    if (counting) {
      again = true;
      return;
    }
    counting = true;
    try {
      do {
        again = false;
        final project = await projects.getProject(projectId);
        final config = project.config;
        if (setupStale) {
          setupStale = false;
          final seen = reports;
          var n = (await _envFileRows(envFiles, project.folderPath, config)).where((f) => !f.exists).length;
          try {
            n += (await env.check(config?.requires ?? const [])).where((t) => t.status != EnvStatus.passed).length;
          } catch (_) {}
          if (seen == reports) setup = n;
        }
        final seen = reports;
        final used = (await _portRows(ports, runtime, config, project.folderPath, docker)).where((r) => _isForeign(r, projectId)).length;
        if (seen == reports) busy = used;
        if (diffStale) {
          diffStale = false;
          final seen = reports;
          var n = 0;
          try {
            n = (await diff?.sinceLastSuccess(projectId))?.length ?? 0;
          } catch (_) {}
          if (seen == reports) changes = n;
        }
        if (live) out.add(setup + busy + changes);
      } while (again && live);
    } catch (e, s) {
      if (live) out.addError(e, s);
    } finally {
      counting = false;
    }
  }

  out = StreamController<int>(
    onListen: () {
      subscriptions.addAll([
        events.where((e) => e is ItemStateChanged).listen((_) => unawaited(count())),
        recorded.where((id) => id == projectId).listen((_) {
          diffStale = true;
          unawaited(count());
        }),
        updates.listen((p) {
          reports++;
          setupStale = diffStale = false;
          (setup: setup, busy: busy, changes: changes) = p;
          out.add(setup + busy + changes);
        }),
      ]);
      unawaited(count());
    },
    onCancel: () {
      live = false;
      for (final s in subscriptions) {
        unawaited(s.cancel());
      }
    },
  );
  return out.stream;
}

/// 항목들의 `envFile` 상태. 읽다가 문제가 생기면 칸을 비운다(다른 칸은 그대로).
Future<List<EnvFileStatus>> _envFileRows(EnvFileOps ops, String folder, ProjectConfig? config) async {
  try {
    return await ops.statuses(folder, config?.services ?? const []);
  } catch (_) {
    return const [];
  }
}
