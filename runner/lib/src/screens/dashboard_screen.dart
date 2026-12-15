import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../process/flutter_devices.dart';
import 'device_menu.dart';
import '../git/git_adapter.dart';
import '../log/log_store.dart';
import '../log/runner_log_excerpt.dart';
import '../orchestrator/compose_rebuild.dart';
import '../orchestrator/runner_orchestrator.dart';
import '../usage/usage_tracker.dart';
import 'file_tree_panel.dart';
import 'health_section.dart';
import 'item_log_view.dart';
import '../github/open_url.dart';
import 'html_page.dart';
import 'item_status.dart';
import 'run_flow.dart';

/// 3. 프로젝트 화면(목업 v2): 머리·알림 줄·실행 흐름·탭. 카탈로그의 [열기]가 `arguments` 로 프로젝트 ID 를 넘긴다.
///
/// 전체 실행·종료(FR-04·05), 항목 시작·중지(FR-03), 포트 주인이 내 다른 항목이면 [그 항목 중지](AT-17),
/// 외부 프로그램이면 확인 창을 거쳐 [그 프로그램 종료하고 시작](FR-06, AT-03).
/// 로그 탭은 내장이고, 다른 탭은 기능들이 [ProjectTab] 으로 등록한 것을 이어 붙인다.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.projectId,
    required this.projects,
    required this.runner,
    required this.ports,
    required this.runtime,
    this.git,
    this.logs,
    this.launcher,
    this.tabs = const [],
    this.panels = const ProjectPanels(),
    this.setupPanels = const ProjectSetupPanels(),
    this.qa,
    this.suggester,
    this.fileHistory,
    this.runFlow,
    this.rail,
    this.usage,
    this.forget,
    this.unknownPid,
    this.externalPid,
    this.outsideCompose,
    this.checkExternal,
    this.hasMobile,
    this.deviceList,
    this.selectDevice,
    this.endOutside,
    this.containsSelf,
    this.dockerDown,
    this.dockerOff,
    this.webPage,
    this.openUrl = openInBrowser,
    this.openFile = openFileWithDefaultApp,
  });

  final String projectId;
  final ProjectRepository projects;
  final Orchestrator runner;
  final PortProbe ports;
  final RuntimeQuery runtime;
  final GitAdapter? git;

  /// 로그를 읽는 곳. 없으면 로그를 숨긴다.
  final LogStore? logs;

  /// Compose 로그를 읽는 곳.
  final ItemLauncher? launcher;

  /// 로그 탭 뒤에 붙일 탭(order 순).
  final List<ProjectTab> tabs;

  /// 실패 안내 자리 등 다른 기능이 채우는 자리.
  final ProjectPanels panels;

  /// 등록 분석(FR-23): 실행 항목이 없을 때의 상태 위젯과 머리 구조 요약.
  final ProjectSetupPanels setupPanels;

  /// 로그 탭 아래 헬스체크. 없으면 숨긴다.
  final QaRunner? qa;
  final CheckSuggester? suggester;

  /// pull 뒤 바뀐 명령 확인 창에 popoling.yaml 을 바꾼 커밋을 보여 준다(#103). 없으면 커밋 없이 묻는다.
  final FileHistory? fileHistory;

  /// 홈 카드와 같이 쓰는 [전체 실행] 앞단. 없으면 이 화면이 따로 만든다(테스트).
  final RunnerRunFlow? runFlow;

  /// 프로젝트 폴더를 파일 탐색기로 연다(머리·오른쪽 띠의 폴더 아이콘).
  /// 오른쪽 띠의 운동장(catalog 가 채운다). 없으면 폴더 아이콘만 있는 좁은 띠.
  final ProjectRail? rail;

  /// 머리의 사용량 패널(FR-21). 없으면 [사용량] 버튼을 숨긴다.
  final UsageTracker? usage;

  /// `확인 불가` 항목의 실행 기록만 지운다(프로세스는 건드리지 않는다). 없으면 [기록 지우고 다시 시작]을 숨긴다.
  final Future<void> Function(ItemRef item)? forget;

  /// `확인 불가` 항목의 기록에 남은 PID. 사용자가 직접 찾아보게 알려 준다.
  final int? Function(ItemRef item)? unknownPid;

  /// 터미널 등 포폴링 밖에서 이미 켜 둔 항목의 PID. 아니면 null.
  final int? Function(ItemRef item)? externalPid;

  /// 터미널 등에서 켜 둔 Docker 항목인지(#265). 켜고 끄는 버튼을 두지 않는다.
  final bool Function(ItemRef item)? outsideCompose;

  /// 포트 없는 항목이 포폴링 밖에서 켜져 있는지 다시 본다. 화면을 열 때와 새로고침(F5)·창 복귀 때 부른다.
  final Future<void> Function(String projectId)? checkExternal;

  /// 모바일 앱의 기기 목록과 선택. 없으면 드롭다운을 두지 않는다.
  final Future<bool> Function(String projectId)? hasMobile;
  final Future<DeviceList?> Function(String projectId)? deviceList;
  final void Function(String projectId, MobileTarget target)? selectDevice;

  /// 터미널 등에서 켠 항목을 끈다. 확인 창에서 동의한 뒤에만 부른다. 없으면 [끄기] 버튼을 두지 않는다.
  final Future<OutsideEnd> Function(ItemRef item, {bool force})? endOutside;

  /// 터미널에서 켠 항목이 이 포폴링 자신을 켠 프로세스인지. 맞으면 끄기 확인 창에 "포폴링도 같이 꺼져요"를 적는다. 없으면 안내하지 않는다.
  final Future<bool> Function(ItemRef item)? containsSelf;

  /// 마지막 전체 실행이 Docker 가 꺼져 있어 아무것도 띄우지 않았는지(AT-08). 없으면 늘 false.
  final bool Function(String projectId)? dockerDown;

  /// Docker 가 지금 꺼져 있는지(AT-08). 꺼져 있으면 Docker 항목의 시작 스위치를 막는다. 없으면 막지 않는다.
  final Future<bool> Function()? dockerOff;

  /// 그 포트에 웹 화면이 있는지(`servesWebPage`). 없으면 카드에 [열기]를 두지 않는다.
  final Future<bool?> Function(int port)? webPage;
  final Future<void> Function(Uri url) openUrl;

  /// HTML 만 있는 프로젝트의 [브라우저로 열기]. 기본 프로그램(대개 브라우저)으로 연다.
  final Future<void> Function(String path) openFile;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  Project? _project;
  String? _loadError;
  RunSummary? _summary;

  /// 화면을 켜 둔 동안 항목 상태가 마지막으로 정해진 시각. 이보다 오래된 헬스체크 결과는 다시 검사한다.
  /// 처음엔 null: 화면을 연 시각으로 두면 아무것도 실행하지 않아도 열 때마다 검사가 돌아 실패 기록이 쌓인다.
  DateTime? _changedAt;
  GitStatus? _git;

  /// Git 저장소가 아니라고 확인됐다. 그때만 Git 탭을 숨긴다(읽는 동안 탭이 보였다 사라지며 깜빡이지 않게).
  var _notGit = false;
  final _reasons = <ItemRef, String?>{};

  late final RunnerRunFlow _runFlow = widget.runFlow ??
      RunnerRunFlow(runner: () => widget.runner, projects: () => widget.projects, fileHistory: () => widget.fileHistory);

  /// 실패한 항목 → 로그 파일 위치.
  final _logFiles = <ItemRef, String>{};

  /// 포트 사용 중인 항목 → 그 포트를 쓰는 내 다른 항목.
  final _owners = <ItemRef, (int, ItemRef)>{};

  /// 포트 사용 중인 항목 → 그 포트를 쓰는 외부 프로그램(PID 를 알 때만).
  final _outsiders = <ItemRef, PortInUse>{};

  /// 처리 중인 버튼('all' 또는 항목 ID). 두 번 누르지 않게 막는다.
  final _busy = <String>{};
  late final StreamSubscription<List<Project>> _projectSub;
  late final StreamSubscription<RunEvent> _eventSub;

  var _gitLoaded = false;

  /// 사용자가 고른 실행 흐름 카드(로그 탭에 보일 항목). 새로 실패한 항목이 생기면 그것으로 바뀐다.
  String? _picked;

  /// 0 은 로그 탭, 그 뒤는 [DashboardScreen.tabs] 순서.
  var _tab = 0;

  /// 머리 접기: 접으면 이름·요약 상태·버튼만.
  var _folded = false;

  static const _foldTime = Duration(milliseconds: 220);

  /// `F5` 를 누를 때마다 알린다. 헬스체크가 듣고 다시 검사한다.
  final _recheck = ValueNotifier(0);

  /// 모바일 앱의 기기 드롭다운. 화면을 열 때 한 번 읽는다.
  late final DeviceMenuModel? _devices = widget.deviceList == null
      ? null
      : (DeviceMenuModel(
          applies: () async => await widget.hasMobile?.call(_id) ?? false,
          fetch: () => widget.deviceList!(_id),
          onSelect: (t) => widget.selectDevice?.call(_id, t),
        )..load());

  /// 이 화면이 맨 앞이면 이 프로젝트. 위에 다른 화면이 떠 있으면 null.
  String? _viewing() => mounted && (ModalRoute.of(context)?.isCurrent ?? true) ? _id : null;

  var _dockerIsOff = false;

  var _dockerCheckNo = 0;

  /// Docker 항목이 없는 프로젝트는 확인하지 않는다. 늦게 끝난 옛 확인이 새 결과를 덮지 않게 번호를 붙인다.
  Future<void> _checkDocker() async {
    if (widget.dockerOff == null || !_services.any((s) => s is ComposeService)) return;
    final no = ++_dockerCheckNo;
    final off = await widget.dockerOff!();
    if (mounted && no == _dockerCheckNo && off != _dockerIsOff) setState(() => _dockerIsOff = off);
  }

  /// 꺼진 동안만 몇 초마다 다시 본다. Docker 를 켜면 창을 안 떠나도 스위치가 풀린다.
  late final Timer _dockerTimer = Timer.periodic(const Duration(seconds: 3), (_) {
    if (_dockerIsOff) unawaited(_checkDocker());
  });

  bool get _dockerDown => widget.dockerDown?.call(_id) ?? false;

  /// 탭 배지. 그릴 때마다 다시 점검하지 않게 한 번만 만든다.
  late final Map<String, Stream<int>> _badges = {
    for (final t in widget.tabs)
      if (t.badge case final badge?) t.id: badge(_id),
  };

  String get _id => widget.projectId;

  var _gitRead = 0;

  /// 지금 아는 상태를 먼저 보여 주고, [fetch] 면 원격을 확인한 뒤 다시 보여 준다.
  Future<void> _loadGit(String projectFolder, {bool fetch = false}) async {
    final folder = GitAdapter.repositoryFolder(projectFolder); // 프로젝트 폴더 바로 아래 저장소일 수 있다
    Future<void> show() async {
      final read = ++_gitRead;
      final status = await widget.git?.status(folder);
      if (mounted && read == _gitRead) {
        setState(() {
          _git = status; // 늦게 끝난 옛 확인이 새 결과를 덮지 않게
          // 시간 초과·git 오류도 null 이라, .git 이 정말 없을 때만 숨긴다
          _notGit = widget.git != null && status == null && !hasGitDir(folder);
        });
      }
    }

    await show();
    if (fetch && _git != null && await widget.git!.fetch(folder)) await show();
  }

  /// 다른 창(터미널·Docker Desktop·편집기)에 다녀오면 다시 본다(#268).
  late final AppLifecycleListener _lifecycle;

  /// 다시 확인할 때 이미 본 실행 결과. 그 결과의 `건너뜀`은 카드에 덮지 않는다.
  RunSummary? _skipSeen;

  /// 밖에서 켜고 끈 항목과 Git 상태(원격 접속 없이)를 다시 읽는다. 창 복귀와 새로고침(F5) 때.
  void _refresh() {
    _htmlFolder = null; // HTML 만 있는 프로젝트인지 다시 본다
    setState(() => _skipSeen = _summary);
    unawaited(widget.checkExternal?.call(_id));
    unawaited(_checkDocker());
    if (_project case final p?) unawaited(_loadGit(p.folderPath));
  }

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    _dockerTimer; // 만들어서 시작한다
    widget.usage?.viewing = _viewing; // 제목 줄 사용량 카드가 이 프로젝트를 맨 위에 둔다
    _projectSub = widget.projects.watchProjects().listen((all) {
      final p = all.where((p) => p.id == _id).firstOrNull;
      if (p != null) _runFlow.remember(p);
      setState(() {
        _project = p;
        _loadError = p == null ? '목록에 없는 프로젝트예요: $_id' : null;
      });
      unawaited(_checkDocker());
      // 등록 직후엔 설정이 늦게 생겨 처음엔 모바일 앱이 없다고 읽힐 수 있다. 프로젝트가 바뀔 때 다시 확인한다.
      if (widget.deviceList != null && _devices?.mobile == false) unawaited(_devices!.load());
      if (p != null && !_gitLoaded) {
        _gitLoaded = true;
        unawaited(_loadGit(p.folderPath, fetch: true));
      }
    }, onError: (Object e) => setState(() => _loadError = errorText(e)));
    _eventSub = widget.runner.events.listen((e) {
      if (e case ItemStateChanged(:final item, :final state, :final reason, :final cause) when item.projectId == _id) {
        setState(() {
          // 켜지는 중·꺼지는 중처럼 지나가는 상태에는 검사하지 않는다
          if (!const {ItemState.starting, ItemState.running, ItemState.stopping, ItemState.waiting}.contains(state)) _changedAt = DateTime.now();
          _reasons[item] = reason;
          // 시작 단계에서 실패한 항목은 볼 로그가 없어, 로그 칸을 그 항목으로 바꾸면 보던 로그가 빈 화면으로 바뀐다. 실패 안내 카드는 따로 따라간다([_failedService]).
          final service = _services.where((s) => s.id == item.serviceId).firstOrNull;
          if (state.isFailure && (service == null || !_neverStarted(service, cause))) _picked = item.serviceId;
        });
        if (state == ItemState.portBusy) unawaited(_findOwner(item));
        if (state.isFailure) unawaited(_findLogFile(item));
        if (state != ItemState.portBusy) {
          _owners.remove(item);
          _outsiders.remove(item);
        }
      } else if (e case RunSucceeded(:final summary) when summary.projectId == _id) {
        setState(() => _summary = summary);
      }
    });
    unawaited(widget.checkExternal?.call(_id));
    widget.runner.lastRun(_id).then((s) {
      if (mounted && _summary == null) setState(() => _summary = s);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _projectSub.cancel();
    _eventSub.cancel();
    _usagePanel?.removeListener(_onUsagePanel);
    _recheck.dispose();
    _lifecycle.dispose();
    _dockerTimer.cancel();
    if (widget.deviceList != null) _devices?.dispose();
    // 다른 프로젝트 화면이 그새 자기를 넣었으면 건드리지 않는다
    if (widget.usage case final usage? when usage.viewing == _viewing) usage.viewing = null;
    super.dispose();
  }

  /// 터미널 등 포폴링 밖에서 이미 켜져 있는 항목.
  bool _external(ServiceConfig s) => widget.externalPid?.call(_ref(s)) != null || _outsideDocker(s);

  bool _outsideDocker(ServiceConfig s) => widget.outsideCompose?.call(_ref(s)) ?? false;

  List<ServiceConfig> get _services => _project?.config?.services ?? const [];

  /// 실행 항목 없이 HTML 만 있는 프로젝트면 열 HTML 경로([htmlPageOf]). 이런 프로젝트는 실행 상태·로그 없이 [브라우저로 열기]만 둔다.
  /// 폴더를 매번 읽지 않게 기억하고, 새로고침 때 다시 본다.
  String? get _htmlPage {
    final p = _project;
    if (p == null || _services.isNotEmpty || _configBroken) return null; // 깨진 파일은 실행 항목을 못 읽은 것이지 없는 게 아니다
    _readFolderKind(p.folderPath);
    return _htmlCache;
  }

  /// 실행 항목이 없고 포폴링이 아직 실행하지 못하는 종류(게임 엔진·아두이노·C++ 등, [isComingSoonProject])면 true.
  /// 실행 상태·로그 없이 "업데이트 예정" 안내만 둔다. 설정 탭에서 명령을 적으면 실행 항목이 생겨 사라진다.
  bool get _comingSoon {
    final p = _project;
    if (p == null || _services.isNotEmpty || _configBroken) return false;
    _readFolderKind(p.folderPath);
    return _htmlCache == null && _soonCache;
  }

  void _readFolderKind(String folder) {
    if (_htmlFolder == folder) return;
    _htmlFolder = folder;
    _htmlCache = htmlPageOf(folder);
    _soonCache = isComingSoonProject(folder);
  }

  String? _htmlFolder;
  String? _htmlCache;
  var _soonCache = false;

  /// 실행하지 않는 프로젝트(HTML 만 있음·아직 실행 못 하는 종류)는 실행 상태·실행 버튼·로그 탭을 두지 않는다.
  bool get _noRun => _htmlPage != null || _comingSoon;

  /// 숨긴 탭: 실행하지 않는 프로젝트의 로그 탭(0), Git 저장소가 아닌 프로젝트의 Git 탭.
  bool _tabHidden(int i) => i == 0 ? _noRun && widget.tabs.isNotEmpty : _notGit && widget.tabs[i - 1].id == 'git';

  /// 보이는 탭. 고른 탭이 숨겨졌으면 보이는 첫 탭을 보인다.
  int get _shownTab {
    if (_tab > widget.tabs.length || !_tabHidden(_tab)) return _tab;
    for (var i = 0; i <= widget.tabs.length; i++) {
      if (!_tabHidden(i)) return i;
    }
    return _tab;
  }

  Future<void> _openHtml(String path) async {
    try {
      await widget.openFile(path);
    } on Object {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('브라우저로 열지 못했어요. 이 파일을 직접 열어 주세요: $path')));
    }
  }

  /// 지금 실패했거나, 마지막 전체 실행에서 실패했고 아직 안 뜬 항목.
  bool _isFailing(ServiceConfig s) {
    final item = _ref(s);
    if (widget.runner.stateOf(item).isFailure) return true;
    final failedLast = _summary?.items.any((r) => r.outcome == ItemOutcome.failed && r.item == item) ?? false;
    return failedLast && !isUp(widget.runner.stateOf(item));
  }

  /// 먼저 볼 실패한 항목. 지금 실패한 항목이 없으면 마지막 전체 실행에서 실패했고 아직 안 뜬 항목.
  String? _failedOf(List<ServiceConfig> services) {
    bool failed(ServiceConfig s) => widget.runner.stateOf(_ref(s)).isFailure;
    return (services.where(failed).firstOrNull ?? services.where(_isFailing).firstOrNull)?.id;
  }

  ItemRef _ref(ServiceConfig s) => ItemRef(projectId: _id, serviceId: s.id);

  static DateTime? _later(DateTime? a, DateTime? b) => a == null ? b : (b != null && b.isAfter(a) ? b : a);

  /// [key] 버튼을 막아 두고 [action] 을 한다. 예외는 화면 아래에 알린다.
  Future<void> _run(String key, Future<void> Function() action) async {
    setState(() => _busy.add(key));
    try {
      await action();
    } catch (e) {
      if (mounted) toast(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  /// 이번 전체 실행 중에 사용자가 멈췄다.
  var _stoppedByUser = false;

  Future<void> _runAll() => _run('all', () async {
        _stoppedByUser = false;
        final s = await _runFlow.runAll(context, _id, onStart: () {
          if (mounted) setState(() => _tab = 0); // 어느 탭에서 눌러도 실행 로그가 보이게
        });
        if (s == null || !mounted) return; // [취소]면 아무것도 띄우지 않았다
        // 직접 멈춘 것은 `건너뜀`·실패로 보이지 않게 이번 결과를 화면에 남기지 않는다
        if (_stoppedByUser && !s.items.any((r) => r.outcome == ItemOutcome.failed)) return;
        setState(() => _summary = s);
        if (_project case final p?) unawaited(_loadGit(p.folderPath));
      });

  /// 전체 실행이 최신 코드를 기다리는 중에도 누를 수 있게 따로 막는다.
  Future<void> _stopAll() => _run('stopAll', () async {
        _stoppedByUser = true;
        final outside = [for (final s in _services) if (_outside(s) case final pid?) (s, pid)];
        if (outside.isNotEmpty && !await _endOutside(outside)) return; // [취소]면 아무것도 끄지 않는다
        if (!mounted) return;
        final s = await widget.runner.stopAll(_id);
        final failed = s.items.where((r) => r.outcome == ItemOutcome.failed).toList();
        if (mounted && failed.isNotEmpty) toast(context, '${failed.first.item.serviceId}: ${failed.first.reason}');
      });

  /// [더 기다리기]를 할 수 있는 실행기. 없으면 버튼을 숨긴다.
  RunControl? get _control => switch (widget.runner) {
        final RunControl c => c,
        _ => null,
      };

  /// 준비 시간을 넘긴 항목을 켜 둔 채 한 번 더 기다린다(AT-05).
  Future<void> _waitLonger(RunControl control, ServiceConfig s) => _run(s.id, () async {
        final r = await control.waitLonger(_ref(s));
        setState(() => _reasons[r.item] = r.reason);
      });

  Future<void> _start(ServiceConfig s) => _run(s.id, () async {
        final r = await widget.runner.start(_ref(s));
        setState(() => _reasons[r.item] = r.reason);
        if (r.outcome == ItemOutcome.skipped) unawaited(_checkDocker());
        if (widget.runner.stateOf(r.item) == ItemState.portBusy) await _findOwner(r.item);
      });

  Future<void> _stop(ServiceConfig s) => _run(s.id, () async {
        _stoppedByUser = true;
        if (_outside(s) case final pid?) {
          await _endOutside([(s, pid)]);
          return;
        }
        final r = await widget.runner.stop(_ref(s));
        setState(() => _reasons[r.item] = r.reason);
      });

  /// 터미널 등에서 켠 항목이면 그 PID. 끌 수 없는 실행기(데모 등)면 null 이라 일반 항목처럼 다루지 않는다.
  int? _outside(ServiceConfig s) => widget.endOutside == null ? null : widget.externalPid?.call(_ref(s));

  /// 터미널 등에서 켠 [items] 를 확인 창 한 번을 거쳐 끈다. 정상 종료로 안 꺼진 것은 강제로 끌지 한 번 더 묻는다. [취소]면 false.
  Future<bool> _endOutside(List<(ServiceConfig, int)> items) async {
    final end = widget.endOutside!;
    String names(Iterable<(ServiceConfig, int)> xs) => [for (final (s, pid) in xs) '${s.id} (PID $pid)'].join(', ');
    // 이 포폴링을 켠 `flutter run` 이면 끄는 순간 포폴링도 꺼진다. 먼저 알려 준다.
    final self = [for (final x in items) if (await widget.containsSelf?.call(_ref(x.$1)) ?? false) x];
    if (!mounted) return false;
    if (!await _confirmEnd('터미널에서 켠 ${names(items)}을 끌까요?',
        [
          if (self.isNotEmpty) '${names(self)}은 지금 보고 있는 포폴링을 켠 프로그램이에요. 끄면 포폴링도 같이 꺼져요.',
          '저장하지 않은 내용은 사라질 수 있어요.',
        ].join('\n'),
        '끄기')) {
      return false;
    }
    final results = [for (final (s, _) in items) await end(_ref(s))];
    final stuck = [for (var i = 0; i < items.length; i++) if (results[i] == OutsideEnd.stillRunning) i];
    if (stuck.isNotEmpty &&
        mounted &&
        await _confirmEnd('${names([for (final i in stuck) items[i]])}이 꺼지지 않았어요',
            '강제로 끌까요? 정리할 틈 없이 바로 꺼져서 저장하지 않은 내용은 사라질 수 있어요.', '강제 종료')) {
      for (final i in stuck) {
        results[i] = await end(_ref(items[i].$1), force: true);
      }
    }
    if (!mounted) return true;
    setState(() {
      for (var i = 0; i < items.length; i++) {
        final (s, pid) = items[i];
        _reasons[_ref(s)] = switch (results[i]) {
          OutsideEnd.ended => '터미널에서 켠 ${s.id}을 껐어요.',
          OutsideEnd.stillRunning => '${s.id} (PID $pid)을 끄지 못했어요. 그 창에서 직접 꺼 주세요.',
          OutsideEnd.changed => '그사이 다른 프로그램이 되었거나 이미 꺼져서 끄지 않았어요.',
        };
      }
    });
    return true;
  }

  Future<bool> _confirmEnd(String title, String body, String ok) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => Dialog(
          child: DialogBody(title, [
            Text(body, style: const TextStyle(fontSize: 14, color: C.text2, height: 1.6)),
            Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
              // 기본(Enter) 포커스는 [취소]. 실수로 끄지 않게 한다.
              OutlinedButton(autofocus: true, onPressed: () => closeDialog(c, false), child: const Text('취소')),
              FilledButton(onPressed: () => closeDialog(c, true), child: Text(ok)),
            ]),
          ]),
        ),
      ) ??
      false;

  /// `확인 불가` 기록을 지우고 다시 켠다. 예전 프로그램이 아직 포트를 쓰면 포트 충돌 안내로 이어진다.
  Future<void> _forgetAndStart(Future<void> Function(ItemRef) forget, ServiceConfig s) => _run(s.id, () async {
        await forget(_ref(s));
        final r = await widget.runner.start(_ref(s));
        setState(() => _reasons[r.item] = r.reason);
        if (widget.runner.stateOf(r.item) == ItemState.portBusy) await _findOwner(r.item);
      });

  /// 코드를 고친 Docker 항목의 이미지를 다시 만들고 켠다(#178).
  Future<void> _rebuild(ComposeRebuild control, ServiceConfig s) => _run(s.id, () async {
        final r = await control.rebuildAndStart(_ref(s));
        setState(() => _reasons[r.item] = r.reason);
        if (r.outcome == ItemOutcome.skipped) unawaited(_checkDocker());
      });

  /// 준비 시간을 넘겨 켜져 있는 항목을 끄고 다시 켠다.
  Future<void> _restart(ServiceConfig s) => _run(s.id, () async {
        await _checkDocker();
        if (_dockerIsOff && s is ComposeService) return; // 끈 뒤 못 켜면 서비스만 꺼진다
        final stopped = await widget.runner.stop(_ref(s));
        if (stopped.outcome != ItemOutcome.ok) throw StateError(stopped.reason ?? '끄지 못했어요.');
        final r = await widget.runner.start(_ref(s));
        setState(() => _reasons[r.item] = r.reason);
      });

  /// 실패한 프로세스 항목의 로그 파일 위치를 알림에 보여 주려고 찾아 둔다.
  Future<void> _findLogFile(ItemRef item) async {
    if (_services.where((s) => s.id == item.serviceId).firstOrNull is! ProcessService) return; // Compose 로그는 파일이 아니다
    final file = await widget.logs?.fileOf(item);
    if (file != null && mounted) setState(() => _logFiles[item] = file.path);
  }

  /// 포트를 쓰는 내 다른 항목을 멈춘다(AT-17). 멈추면 바로 이 항목을 시작할 수 있다.
  Future<void> _stopOwner(ItemRef item, ItemRef owner) async {
    if (owner.projectId != _id && !await confirmStopOther(context, project: owner.projectId, service: owner.serviceId)) return;
    return _stopOwnerConfirmed(item, owner);
  }

  Future<void> _stopOwnerConfirmed(ItemRef item, ItemRef owner) => _run(item.serviceId, () async {
        final r = await widget.runner.stop(owner);
        if (r.outcome != ItemOutcome.ok) throw StateError(r.reason ?? '멈추지 못했어요.');
        setState(() {
          _owners.remove(item);
          _reasons.remove(item); // 주인을 멈췄으니 '쓰고 있어요' 문장은 더 맞지 않다
        });
        // 멈춘 뒤 바로 시작한다. 시작이 또 포트 때문에 막히면 안내가 다시 뜬다.
        final started = await widget.runner.start(item);
        setState(() => _reasons[started.item] = started.reason);
        if (widget.runner.stateOf(started.item) == ItemState.portBusy) await _findOwner(started.item);
      });

  /// 포트를 쓰는 외부 프로그램을 확인 창을 거쳐 끄고, 포트가 비면 이 항목을 시작한다(FR-06).
  Future<void> _endOutsider(ServiceConfig s, PortInUse usage) => _run(s.id, () async {
        if (!await endPortOwner(context, widget.ports, usage)) return;
        final item = _ref(s);
        setState(() {
          _outsiders.remove(item);
          _reasons.remove(item);
        });
        final r = await widget.runner.start(item);
        setState(() => _reasons[r.item] = r.reason);
        if (widget.runner.stateOf(r.item) == ItemState.portBusy) await _findOwner(r.item);
      });

  /// [item] 의 포트를 쓰는 게 포폴링이 띄운 내 항목인지 외부 프로그램인지 찾는다. 누군지 모르면 이유 문장만 보여 준다.
  Future<void> _findOwner(ItemRef item) async {
    final s = _services.where((s) => s.id == item.serviceId).firstOrNull;
    final ports = switch (s) {
      ProcessService(:final ports) || ComposeService(:final ports) => ports,
      _ => null,
    };
    if (ports == null) return;
    for (final port in ports) {
      try {
        if (await widget.ports.whoUses(port) case final PortInUse usage) {
          if (await widget.runtime.ownerOf(usage) case final owner?) {
            // 찾는 사이 다시 시작했으면 옛 알림을 남기지 않는다
            if (mounted && widget.runner.stateOf(item) == ItemState.portBusy) setState(() => _owners[item] = (port, owner));
            return;
          }
          if (usage.pid != null) {
            if (mounted && widget.runner.stateOf(item) == ItemState.portBusy) setState(() => _outsiders[item] = usage);
            return;
          }
        }
      } catch (_) {} // 포트를 쓰는 프로그램을 알 수 없으면 버튼 없이 이유만 보여 준다
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _project;
    if (p == null) {
      return AppPage(crumbs: [('내 프로젝트', '/home'), (_id, null)], children: [
        if (_loadError != null) Text(_loadError!, style: const TextStyle(color: C.muted)) else const Loading('프로젝트를 불러오는 중이에요…'),
      ]);
    }
    final allBusy = _busy.contains('all') || _busy.contains('stopAll');
    final waitingPull = _busy.contains('all') &&
        _git != null &&
        (p.config?.git.pullBeforeRun ?? false) &&
        !_services.any((s) => isUp(widget.runner.stateOf(_ref(s))));
    final raw = [for (final s in _services) widget.runner.stateOf(_ref(s))];
    // 터미널에서 켠 항목은 끌 수 있는 실행기일 때만 [전체 종료] 대상이라 그때만 anyUp 에 센다.
    final anyUp = [for (final s in _services) if (!_external(s) || _outside(s) != null) widget.runner.stateOf(_ref(s))].any(isUp);
    // [전체 종료]는 원격 항목을 멈추지 않아 연결됨으로 남는다. 띄운 항목이 없으면 연결됨은 실행 중으로 세지 않는다(catalog 와 같은 기준).
    final states = anyUp ? raw : [for (final s in raw) s == ItemState.connected ? ItemState.stopped : s];
    final alerts = _alerts(p, waitingPull);
    // 탭 안에 끼운 다른 기능의 위젯(예: 실패 안내 카드)이 탭 id 로 다른 탭을 열 수 있게 한다.
    final page = ProjectTabOpener(
      open: (id) {
        final i = widget.tabs.indexWhere((t) => t.id == id);
        if (i >= 0) setState(() => _tab = i + 1);
      },
      child: AppPage(
      crumbs: const [],
      header: _head(p, states, anyUp, allBusy),
      side: MediaQuery.sizeOf(context).width < _railBelow ? null : _rail(p),
      children: [
        if (alerts.isNotEmpty) Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: alerts),
        if (_shownTab == 0) ...[
          if (_services.isNotEmpty) _flow(),
          _logTab(),
        ] else
          widget.tabs[_shownTab - 1].build(context, _id),
      ],
      ),
    );
    return _shortcuts(page);
  }

  /// 단축키(§9 공통 틀, AT-36): 전체 종료·새로고침. macOS 는 Cmd, Windows 는 Ctrl.
  /// 전체 실행은 단축키를 두지 않는다. `Cmd R` 을 새로고침으로 알고 눌렀다가 항목이 다 켜지면 안 된다.
  /// 확인 창이 뜨면 포커스가 창으로 넘어가 여기까지 오지 않는다.
  Widget _shortcuts(Widget child) {
    void stop() {
      if (!_busy.contains('stopAll') && _services.isNotEmpty) _stopAll();
    }

    void recheck() {
      _refresh();
      if (widget.qa == null) return;
      if (_tab == 0) {
        _recheck.value++;
        return;
      }
      // 헬스체크는 로그 탭에 있다. 탭을 바꾼 뒤 헬스체크가 그려져야 알림을 듣는다
      setState(() => _tab = 0);
      WidgetsBinding.instance.addPostFrameCallback((_) => _recheck.value++);
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyR, meta: true): recheck,
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): recheck,
        const SingleActivator(LogicalKeyboardKey.period, meta: true): stop,
        const SingleActivator(LogicalKeyboardKey.period, control: true): stop,
        const SingleActivator(LogicalKeyboardKey.f5): recheck,
      },
      child: Focus(autofocus: true, child: child),
    );
  }

  /// 머리 캐릭터: 프로젝트 요약 상태에 맞춘다(그림만으로 구분하지 않게 옆에 상태 글자가 있다).
  MascotPose _pose(List<ItemState> states) {
    if (states.isEmpty) return MascotPose.empty;
    if (states.any((s) => s.isFailure || s == ItemState.portBusy || s == ItemState.disconnected)) return MascotPose.fallen;
    if (states.any(isStarting)) return MascotPose.warmup;
    final k = states.where((s) => s == ItemState.ready || s == ItemState.connected).length;
    if (k == states.length) return MascotPose.running;
    return k > 0 ? MascotPose.running2 : MascotPose.resting;
  }

  /// 이 폭보다 좁으면 캐릭터를 숨기고 이름 글자를 줄인다. 제목 줄·왼쪽 메뉴(224)를 뺀 본문 폭이 기준이다.
  static const _narrowBelow = 640.0;

  /// 이 폭보다 좁으면 오른쪽 띠(운동장·폴더)를 두지 않는다.
  static const _railBelow = 960.0;

  Widget _head(Project p, List<ItemState> states, bool anyUp, bool allBusy) {
    final summary = projectSummary(states, dockerDown: _dockerDown, configBroken: _configBroken);
    final about = p.config?.about;
    return LayoutBuilder(builder: (context, box) {
        final narrow = box.maxWidth < _narrowBelow;
        Widget title({required bool compact}) => Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: narrow ? box.maxWidth * 0.6 : 520),
                child: Text(p.name, overflow: TextOverflow.ellipsis, maxLines: 1, style: TextStyle(fontSize: compact || narrow ? 20 : 24, fontWeight: FontWeight.w700)),
              ),
              if (!_noRun) StatusChip(summary.label, summary.tone, loading: states.any(isStarting)),
            ]);
        // 좁으면 버튼이 다음 줄로 넘어간다
        Widget actions({required bool compact}) => Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: _runButtons(summary, anyUp, allBusy, compact: compact, narrow: narrow));
        // 여백·높이·투명도를 값 하나(1 펼침 → 0 접힘)로 함께 움직인다. 따로 바꾸면 중간에 툭툭 튄다.
        return TweenAnimationBuilder<double>(
          tween: Tween(end: _folded ? 0 : 1),
          duration: _foldTime,
          curve: Curves.easeInOutCubic,
          builder: (context, t, _) => Padding(
            padding: EdgeInsets.fromLTRB(32, lerpDouble(8, 16, t)!, 32, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: lerpDouble(2, 10, t)!, children: [
              // 접으면 이름·상태가 [< 내 프로젝트] 줄로 올라오고, 실행·정지 아이콘 버튼은 같은 줄 오른쪽 끝에 둔다.
              Row(crossAxisAlignment: CrossAxisAlignment.center, spacing: 16, children: [
                InkWell(
                  onTap: () => go(context, '/home'),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.chevron_left, size: 16, color: C.text2, semanticLabel: '내 프로젝트'),
                    // 좁은 접은 머리는 이 줄에 실행 버튼까지 들어가 글자를 뺀다
                    if (!(narrow && t < 1)) const Text('내 프로젝트', style: TextStyle(fontSize: 13, color: C.text2)),
                  ]),
                ),
                if (t < 1) Expanded(child: _reveal(1 - t, title(compact: true))) else const Spacer(),
                if (t < 1) _reveal(1 - t, actions(compact: true)),
              ]),
              if (t > 0)
                _reveal(
                  t,
                  Builder(builder: (context) {
                    final intro = Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
                      Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                        title(compact: false),
                        for (final tag in about?.stack ?? const <String>[]) Tag(tag),
                      ]),
                      ..._headDetails(p, states, summary.tone),
                    ]);
                    final run = Column(crossAxisAlignment: narrow ? CrossAxisAlignment.start : CrossAxisAlignment.end, spacing: 8, children: [
                      actions(compact: false),
                      if (!_noRun) Text('마지막 실행 : ${_summary == null ? '없음' : _time(_summary!.startedAt)}', style: const TextStyle(fontSize: 12.5, color: C.text2)),
                    ]);
                    // 좁으면 옆에 둘 자리가 없어 소개 아래에 버튼을 둔다
                    return narrow
                        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [intro, run])
                        : Row(crossAxisAlignment: CrossAxisAlignment.center, spacing: 18, children: [Mascot(_pose(states), size: 72), Expanded(child: intro), run]);
                  }),
                )
              else
                const SizedBox(),
              // 탭 메뉴와 프로젝트 소개 사이, 가운데
              Center(
                child: IconButton(
                  key: const ValueKey('fold-head'),
                  tooltip: _folded ? '머리 펼치기' : '머리 접기',
                  padding: EdgeInsets.zero,
                  constraints: BoxConstraints.tightFor(width: 32, height: lerpDouble(20, 32, t)),
                  icon: Icon(_folded ? Icons.expand_more : Icons.expand_less, color: C.text2),
                  onPressed: () => setState(() => _folded = !_folded),
                ),
              ),
              // 탭이 많아 좁아지면 옆으로 민다
              SingleChildScrollView(scrollDirection: Axis.horizontal, child: _tabBar()),
            ]),
          ),
        );
      });
  }

  /// [child] 를 [f](0~1)만큼만 위에서부터 보인다. 높이와 투명도가 같이 변한다.
  static Widget _reveal(double f, Widget child) => ClipRect(clipBehavior: f < 1 ? Clip.hardEdge : Clip.none, child: Align(alignment: Alignment.topLeft, heightFactor: f, child: Opacity(opacity: f, child: child)));

  /// 실행 전에는 재생 아이콘, 실행 중에는 정지(사각형) 아이콘. 글자는 툴팁·스크린 리더용 이름으로 둔다.
  /// 전체 실행을 기다리는 중에도 정지가 보여, 받는 중·켜는 중 어느 때든 [전체 종료]로 멈춘다.
  List<Widget> _runButtons(({String label, (Color, Color) tone}) summary, bool anyUp, bool allBusy, {required bool compact, required bool narrow}) {
    if (_htmlPage case final page?) return [_iconAction(compact, '브라우저로 열기', Icons.open_in_browser, () => _openHtml(page))];
    if (_comingSoon) return const [];
    return [
      if (_devices case final model?) DeviceMenu(model: model, compact: compact, iconOnly: narrow),
      if (anyUp || allBusy)
        // 실패가 있으면 알림 줄의 조치 버튼이 먼저 보이게 정지는 테두리형으로(목업 v2 3b).
        _iconAction(compact, '전체 종료', Icons.stop, _busy.contains('stopAll') || _services.isEmpty ? null : _stopAll, quiet: summary.tone == C.bad)
      else
        // 모두 터미널에서 켜져 있으면 띄울 게 없다
        _iconAction(compact, '전체 실행', Icons.play_arrow, _services.isEmpty || _services.every(_external) ? null : _runAll),
    ];
  }

  /// 폴더를 눌러 연 파일 트리가 띠 자리에 펼쳐져 있는지.
  var _treeOpen = false;

  /// 같은 자리를 쓰는 사용량 패널. 열리면 파일 트리를 닫는다.
  ValueNotifier<Widget?>? _usagePanel;

  void _onUsagePanel() {
    if (!mounted || _usagePanel?.value == null) return;
    setState(() {
      _treeOpen = false;
      _fieldOpen = false;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final panel = TitleBarScope.of(context)?.panel;
    if (panel == _usagePanel) return;
    _usagePanel?.removeListener(_onUsagePanel);
    _usagePanel = panel?..addListener(_onUsagePanel);
  }

  /// 파일 트리에서 운동장으로 바꿀 때 운동장을 펼친 채 보이게 한다.
  var _fieldOpen = false;

  /// 폴더 아이콘: 눌러 이 프로젝트 폴더의 파일 트리를 앱 안에서 본다(운동장이 접혔을 때는 그 아이콘 아래에 놓인다).
  Widget get _folderButton => IconButton(
        key: const ValueKey('open-folder'),
        tooltip: '프로젝트 파일 보기',
        isSelected: _treeOpen,
        icon: Icon(Icons.folder_outlined, size: 20, color: _treeOpen ? Colors.white : C.navMuted),
        onPressed: () {
          _usagePanel?.value = null;
          setState(() {
            _treeOpen = !_treeOpen;
            _fieldOpen = false;
          });
        },
      );

  /// 오른쪽 띠(넓은 창): 운동장, 폴더 아이콘을 누르면 파일 트리로 바뀐다.
  Widget _rail(Project p) {
    if (_treeOpen) {
      return Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ValueListenableBuilder(
          valueListenable: sidePanelWidth,
          builder: (_, width, _) => FileTreePanel(root: p.folderPath, width: width, onCollapse: () => setState(() => _treeOpen = false)), // 운동장도 접힌 띠로 돌아간다
        ),
        SideStrip(children: [
          IconButton(
            key: const ValueKey('show-field'),
            tooltip: '운동장 보기',
            icon: const Icon(Icons.stadium_outlined, size: 20, color: C.navMuted),
            onPressed: () {
              _usagePanel?.value = null;
              setState(() {
                _treeOpen = false;
                _fieldOpen = true;
              });
            },
          ),
          _folderButton,
        ]),
      ]);
    }
    final rail = widget.rail;
    if (rail != null) return rail.field(context, [_folderButton], open: _fieldOpen);
    return SideStrip(key: const ValueKey('folder-rail'), children: [_folderButton]);
  }

  /// 머리를 펼쳤을 때만 보이는 줄들: 최신 코드 알림·상태 문장·요약·저장소·메모.
  List<Widget> _headDetails(Project p, List<ItemState> states, (Color, Color) tone) {
    final about = p.config?.about;
    final repo = about?.links['repo'];
    final sentence = _sentence(states);
    final sentenceColor = switch (tone) {
      final t when t == C.ok => C.ok.$2,
      final t when t == C.bad => C.bad.$2,
      final t when t == C.warn => C.primary,
      _ => C.text,
    };
    const muted = TextStyle(fontSize: 13, color: C.text2);
    return [
              if ((_git?.behind ?? 0) > 0)
                Container(
                  height: 26,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECF1FF),
                    border: Border.all(color: const Color(0xFFD9E2FF)),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                    const Icon(Icons.call_split, size: 14, color: Color(0xFF1F44C4)),
                    // 머리가 좁으면 넘치지 않게 줄인다
                    Flexible(
                      child: Text('최신 코드가 있어요 · ${_git!.behind}커밋',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF1F44C4))),
                    ),
                  ]),
                ),
              if (sentence != null) Text(sentence, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: sentenceColor)),
              ?widget.setupPanels.headline?.call(context, p),
              if (_comingSoon) const ComingSoonNotice(),
              if (_services.isEmpty && !_configBroken && !_noRun) ?widget.setupPanels.setup?.call(context, p), // 깨진 파일은 실행 방법이 없는 게 아니다
              // 창이 넓어도 한 줄이 끝없이 길어지지 않게 폭을 제한하고, 세 줄을 넘으면 줄인다(전체는 마우스를 올리면 보인다)
              if (about?.summary case final summary? when summary.trim().isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Tooltip(message: summary, child: Text(summary, maxLines: 3, overflow: TextOverflow.ellipsis, style: muted)),
                ),
              Wrap(spacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (repo != null) _repoLink(repo, muted),
              ]),
            ];
  }

  /// 실행·정지·취소 버튼. 머리를 펼쳤을 때는 글자가 있는 버튼, 접었을 때만 작은 아이콘 버튼이다.
  /// [label] 은 툴팁과 스크린 리더 이름이기도 하다(색·그림만으로 구분하지 않는다).
  Widget _iconAction(bool compact, String label, IconData icon, VoidCallback? onPressed, {bool quiet = false}) {
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
    final Widget button;
    if (compact) {
      const size = Size(36, 36);
      button = quiet
          ? IconButton.outlined(
              onPressed: onPressed,
              icon: Icon(icon, size: 20),
              style: IconButton.styleFrom(minimumSize: size, shape: shape, foregroundColor: C.text, side: const BorderSide(color: C.borderStrong)),
            )
          // 배경 없이 파란 아이콘만(접힌 머리를 가볍게)
          : IconButton(onPressed: onPressed, icon: Icon(icon, size: 22, color: onPressed == null ? null : C.primary), style: IconButton.styleFrom(minimumSize: size, shape: shape));
    } else {
      final style = ButtonStyle(shape: WidgetStatePropertyAll(shape), minimumSize: const WidgetStatePropertyAll(Size(0, 40)));
      final text = Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600));
      button = quiet
          ? OutlinedButton.icon(
              onPressed: onPressed,
              icon: Icon(icon, size: 20),
              label: text,
              style: style.merge(OutlinedButton.styleFrom(foregroundColor: C.text, side: const BorderSide(color: C.borderStrong))),
            )
          : FilledButton.icon(onPressed: onPressed, icon: Icon(icon, size: 20), label: text, style: style);
    }
    return Semantics(label: label, button: true, excludeSemantics: true, child: Tooltip(message: label, child: button));
  }

  /// 저장소 주소는 글자로 늘어놓지 않고 `GitHub` 링크로 보인다(누르면 브라우저). 주소는 마우스를 올리면 보인다.
  /// http(s) 가 아닌 값은 열지 않고 그대로 글자로 둔다(남이 만든 popoling.yaml 일 수 있다).
  Widget _repoLink(String repo, TextStyle muted) {
    final uri = Uri.tryParse(repo);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) return Text('저장소: $repo', style: muted);
    final label = uri.host == 'github.com' || uri.host == 'www.github.com' ? 'GitHub' : '저장소';
    return Tooltip(
      message: repo,
      child: InkWell(
        onTap: () => widget.openUrl(uri),
        child: Text(label, style: muted.copyWith(color: C.primary, decoration: TextDecoration.underline, decorationColor: C.primary)),
      ),
    );
  }

  /// 머리 안내 문장: 설정 오류·실행 항목 없음·Docker 꺼짐일 때만. 실행 상태는 상태 칩과 카드가 보여 줘 null.
  String? _sentence(List<ItemState> states) {
    if (_configBroken && projectSummary(states, configBroken: true).label == '설정 오류') {
      return '설정 파일에 고칠 곳이 있어요. 아래 안내를 보고 설정 탭에서 고쳐 주세요.';
    }
    if (_noRun) return null; // [브라우저로 열기] 버튼이나 업데이트 예정 안내로 충분하다
    if (_services.isEmpty) {
      return widget.setupPanels.setup != null ? '실행 방법을 아직 못 찾았어요.' : '실행 항목이 아직 없어요. popoling.yaml 에 실행 방법을 적어 주세요.';
    }
    // 실행 진행 문장은 두지 않는다. 상태 칩·카드·알림 줄이 같은 것을 알려 준다.
    if (_dockerDown) return '확인 필요 · Docker 가 꺼져 있어 아무 항목도 시작하지 않았어요';
    return null; // 마지막 실행 시각은 오른쪽 버튼 아래에 있다
  }

  /// popoling.yaml 에 고칠 곳이 있다(명령 확인 필요는 고칠 곳이 아니라 뺀다). 실행기는 이 프로젝트를 실행하지 않는다.
  bool get _configBroken => _project?.configIssues.any((i) => !i.isUnconfirmedCommands) ?? false;

  /// 고칠 곳 중 첫째를 줄 번호와 함께, 나머지는 개수만(#120). 모두 보기는 설정 탭.
  static String _issueLine(List<ConfigIssue> issues) {
    final real = [for (final i in issues) if (!i.isUnconfirmedCommands) i];
    final first = real.firstOrNull ?? issues.first;
    final where = first.line == null ? '' : '${first.line}번째 줄: ';
    return '$where${first.message}${real.length > 1 ? ' 외 ${real.length - 1}개' : ''}';
  }

  List<Widget> _alerts(Project p, bool waitingPull) => [
        // 설정 탭은 고칠 곳을 모두 보여 주므로 여기서는 숨긴다. 같은 오류가 두 번 보이지 않게(#120).
        if (p.configIssues.isNotEmpty && (_tab == 0 || widget.tabs[_tab - 1].id != 'settings'))
          Notice(
            bg: C.bad.$1,
            border: C.bad.$1,
            icon: Icons.error_outline,
            iconColor: C.bad.$2,
            child: Text('설정 파일에 문제가 있어 실행할 수 없어요: ${_issueLine(p.configIssues)}', style: TextStyle(fontSize: 14, color: C.bad.$2)),
          ),
        if (_dockerDown)
          _notice(C.warn, 'Docker 가 꺼져 있어 아무 항목도 시작하지 않았어요. Docker Desktop 을 켠 뒤 [전체 실행]을 다시 눌러 주세요.', const []),
        if (waitingPull) const Text('전체 실행을 준비하고 있어요. 최신 코드를 확인하느라 1분쯤 걸릴 수 있어요.', style: TextStyle(fontSize: 13, color: C.text2)),
        for (final s in _services) ?_itemNotice(s),
      ];

  /// 화면을 나갔다 들어오면 이벤트로 받은 이유([_reasons])는 사라진다. 그때는 마지막 전체 실행 기록에 남은 실패 이유를 쓴다.
  String? _lastRunReason(ItemRef item) => _summary?.items.where((r) => r.item == item && r.outcome == ItemOutcome.failed).firstOrNull?.reason;

  /// 항목 하나의 알림: 포트 주인이 내 다른 항목이면 [그 항목 중지], 외부 프로그램이면 [종료하고 시작], 아니면 실패 이유.
  Widget? _itemNotice(ServiceConfig s) {
    final item = _ref(s);
    final state = widget.runner.stateOf(item);
    final busy = _busy.contains(s.id) || _busy.contains('all') || _busy.contains('stopAll');
    final reason = _reasons[item] ?? (state.isFailure ? _lastRunReason(item) : null);
    if (_owners[item] case final owner?) {
      return _notice(C.port, '${s.id} · 포트 ${owner.$1} · ${owner.$2.projectId} 프로젝트에서 사용 중', [
        if (owner.$2.projectId != _id)
          Btn('그 프로젝트로 이동', small: true, onPressed: () => Navigator.pushNamed(context, '/dashboard', arguments: owner.$2.projectId)),
        Btn('중지하고 ${s.id} 시작', small: true, onPressed: busy ? null : () => _stopOwner(item, owner.$2)),
      ]);
    }
    if (_outsiders[item] case final usage?) {
      return _notice(C.port, '포트 ${usage.port} 를 다른 프로그램 ${portOwnerName(usage)}이 쓰고 있어요.', [
        Btn('${portOwnerName(usage)} 종료하고 ${s.id} 시작', small: true, onPressed: busy ? null : () => _endOutsider(s, usage)),
      ]);
    }
    if (_outsideDocker(s)) {
      return _notice(C.ok, '${s.id} · 터미널 등에서 켜 둔 Docker를 그대로 쓰고 있어요. 포폴링이 끄지 않아요. 터미널에서 끈 뒤 새로고침하면 포폴링에서 켤 수 있어요.', const []);
    }
    if (widget.externalPid?.call(item) case final pid?) {
      // 카드에 `이미 켜져 있음 · 터미널` 이 있고 끌 때 확인 창이 따로 뜨니, 끌 수 있으면 안내를 더하지 않는다
      if (widget.endOutside != null) return null;
      return _notice(C.ok, '${s.id} · 터미널 등에서 이미 켜져 있어요 (PID $pid). 포폴링이 띄운 게 아니라서 여기서 끄지 않아요. 그 창에서 끈 뒤 새로고침하면 다시 켤 수 있어요.', const []);
    }
    if (state == ItemState.unknown) {
      // 남의 프로세스일 수 있으니 끄는 버튼은 주지 않는다(AT-07). 화면에 OS 분기를 두지 않으려고 두 도구 이름을 함께 쓴다.
      final pid = widget.unknownPid?.call(item);
      final where = pid == null ? '활동 모니터나 작업 관리자에서' : '활동 모니터나 작업 관리자에서 PID $pid 를 찾아';
      return _notice(C.idle, [
        '${s.id} · 확인 불가 · 앱을 다시 켜기 전에 띄운 프로그램이 포폴링이 띄운 것인지 확인할 수 없어요.',
        '다른 프로그램일 수도 있어서 끄지 않았어요.',
        '$where 직접 확인해 주세요. 내 프로젝트가 맞으면 거기서 끈 뒤 [기록 지우고 다시 시작]을 눌러 주세요.',
      ].join('\n'), [
        if (widget.forget case final forget?) Btn('기록 지우고 다시 시작', small: true, onPressed: busy ? null : () => _forgetAndStart(forget, s)),
      ]);
    }
    if (state == ItemState.readyTimeout) {
      // 전체 실행에서 넘긴 것도 보이게 마지막 요약의 이유를 쓴다
      final why = reason ?? _summary?.items.where((r) => r.item == item).firstOrNull?.reason ?? '준비 시간을 넘겼어요.';
      final settings = widget.tabs.indexWhere((t) => t.id == 'settings');
      return _notice(C.bad, '${s.id} · $why', [
        if (_control case final control?) Btn('더 기다리기', small: true, onPressed: busy ? null : () => _waitLonger(control, s)),
        if (settings >= 0) Btn('준비 조건 바꾸기', small: true, onPressed: () => setState(() => _tab = settings + 1)),
        Btn('다시 시작', small: true, onPressed: busy ? null : () => _restart(s)),
        Btn('끄기', small: true, onPressed: busy ? null : () => _stop(s)),
      ]);
    }
    if (state == ItemState.crashed || state == ItemState.startFailed) {
      final cause = widget.runner.causeOf(item);
      final code = switch (cause) {
        Crashed(:final exitCode) || CommandFailed(:final exitCode) => exitCode,
        _ => null,
      };
      final lines = [
        '${s.id} · ${stateChip(state).label} · ${code != null ? '종료 코드 $code' : reason ?? '이유를 알 수 없어요.'}',
        // 근거는 실행기가 비밀값을 가린 줄이다. 오류 줄이 있으면 근거 끝이 로그 마지막 줄이 아니라서 오류 줄을 보여 준다.
        if (cause?.evidence.where(errorLine.hasMatch).firstOrNull case final error?)
          '오류 로그: $error'
        else if (cause?.evidence.lastOrNull case final last?)
          '마지막 로그: $last',
        if (_logFiles[item] case final path?) '로그 파일: $path',
      ];
      return _notice(C.bad, lines.join('\n'), [
        Btn('다시 켜기', small: true, onPressed: busy ? null : () => _start(s)),
      ]);
    }
    if (state == ItemState.waiting) return null; // 카드에 `대기 중`이 있어 안내를 더하지 않는다
    if (state == ItemState.skipped) return null; // 카드에 `건너뜀`이 있고, 이유는 위쪽 실패 알림이 이미 말한다
    if (reason != null && !isUp(state)) return _notice(state == ItemState.portBusy ? C.port : C.bad, reason, const []);
    return null;
  }

  /// 실행 흐름: 의존 순서대로 카드를 잇는다. 좁으면 줄을 바꾼다.
  Widget _flow() => Column(key: const ValueKey('flow'), crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
        const Text('실행 흐름', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        LayoutBuilder(builder: (context, box) {
          const gap = 18.0;
          final n = _services.length;
          final wide = (box.maxWidth - gap * (n - 1)) / n >= 190;
          final runs = _runs();
          if (!wide) {
            Widget cards(List<ServiceConfig> r) =>
                Wrap(spacing: 12, runSpacing: 12, children: [for (final s in r) SizedBox(width: 220, child: _flowCard(s))]);
            return Wrap(spacing: 12, runSpacing: 12, children: [for (final r in runs) r.length > 1 ? _dockerGroup(r, cards(r)) : cards(r)]);
          }
          const link = SizedBox(width: gap, child: Center(child: Divider(color: C.borderStrong, thickness: 1.5)));
          Widget cards(List<ServiceConfig> r) => Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (i, s) in r.indexed) ...[if (i > 0) link, Expanded(child: _flowCard(s))],
              ]);
          // 묶음 머리글만큼 밖의 카드를 내려 카드 줄을 맞춘다
          final pad = EdgeInsets.only(top: runs.any((r) => r.length > 1) ? _groupHead + 12 : 0, bottom: runs.any((r) => r.length > 1) ? 8 : 0);
          return IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (i, r) in runs.indexed) ...[
                if (i > 0) link,
                Expanded(flex: r.length, child: r.length > 1 ? _dockerGroup(r, Expanded(child: cards(r))) : Padding(padding: pad, child: _flowCard(r.single))),
              ],
            ]),
          );
        }),
      ]);

  static const _groupHead = 18.0;

  /// 같은 Compose 파일에서 나온 Docker 항목이 이어지면 한 묶음으로 본다. 하나를 켜면 Docker 가 먼저 켤 항목도 같이 켠다.
  List<List<ServiceConfig>> _runs() {
    final runs = <List<ServiceConfig>>[];
    for (final s in _services) {
      final first = runs.lastOrNull?.first;
      if (s is ComposeService && first is ComposeService && first.file == s.file) {
        runs.last.add(s);
      } else {
        runs.add([s]);
      }
    }
    return runs;
  }

  /// Docker 묶음: 옅은 파란 테두리 + `Docker Compose · 파일` 머리글.
  Widget _dockerGroup(List<ServiceConfig> r, Widget cards) {
    final file = (r.first as ComposeService).file.replaceFirst(RegExp(r'^\./'), '');
    return Container(
      key: ValueKey('docker-group-${r.first.id}'),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      decoration: BoxDecoration(color: const Color(0xFFF3F8FE), border: Border.all(color: const Color(0xFFCFE2F8)), borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, spacing: 6, children: [
        SizedBox(
          height: _groupHead,
          child: Row(spacing: 6, children: [
            const Whale(),
            Flexible(
              child: Text('Docker Compose · $file',
                  overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Whale.ink)),
            ),
          ]),
        ),
        cards,
      ]),
    );
  }

  /// 켜진 항목 → 웹 화면이 있는 포트. 값이 null 이면 확인 중이거나 화면이 없다.
  final _pages = <String, int?>{};

  /// [s] 의 웹 화면 포트. 켜진 뒤 처음 볼 때 확인을 시작하고, 꺼지면 잊는다.
  int? _webPort(ServiceConfig s, bool up) {
    final probe = widget.webPage;
    if (!up || probe == null) {
      _pages.remove(s.id);
      return null;
    }
    final ports = switch (s) {
      ProcessService(:final ports) || ComposeService(:final ports) => ports,
      _ => const <int>[],
    };
    if (!_pages.containsKey(s.id) && ports.isNotEmpty) {
      _pages[s.id] = null;
      unawaited(_findPage(s.id, ports, probe));
    }
    return _pages[s.id];
  }

  Future<void> _findPage(String id, List<int> ports, Future<bool?> Function(int) probe) async {
    // 준비 조건이 없는 항목은 서버가 듣기 전에 `준비 완료`가 될 수 있어 몇 번 더 본다
    for (var i = 0; i < 15 && mounted && _pages.containsKey(id); i++) {
      var waiting = false;
      for (final port in ports) {
        final page = await probe(port);
        if (!mounted || !_pages.containsKey(id)) return;
        if (page == true) {
          setState(() => _pages[id] = port);
          return;
        }
        waiting = waiting || page == null;
      }
      if (!waiting) return;
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  Widget _flowCard(ServiceConfig s) {
    final item = _ref(s);
    final state = widget.runner.stateOf(item);
    final busy = _busy.contains(s.id) || _busy.contains('all') || _busy.contains('stopAll');
    final selected = s.id == _selectedService?.id;
    // Docker 꺼짐은 아무것도 시작하지 않았으니 `중지` 그대로 두고, 왜 못 켰는지만 카드 아래 덧붙인다(AT-08)
    final dockerOff = _dockerIsOff && s is ComposeService && state == ItemState.stopped;
    final blocked = dockerOff
        ? dockerBlockedNotes([s])[s.id]
        : _dockerDown && !isUp(state)
            ? _summary?.items.where((r) => r.item == item).firstOrNull?.reason
            : null;
    // 지난 결과의 `건너뜀`은 `중지`에만 덮는다. 다시 실행하는 동안의 `대기 중`을 가리면 안 된다
    // 다시 확인한 뒤에는 지난 `건너뜀`을 `중지`로 보인다. 실행 중에 새로 건너뛴 것은 그대로 둔다
    final seen = _skipSeen != null && identical(_summary, _skipSeen) && !_busy.contains('all');
    final skipped = blocked == null &&
        state == ItemState.stopped &&
        !seen &&
        (_summary?.items.any((r) => r.item == item && r.outcome == ItemOutcome.skipped && !r.stoppedByUser) ?? false);
    final external = _external(s);
    final Widget action = switch (s) {
      _ when external && _outside(s) == null => const SizedBox.shrink(), // 끌 수 없는 실행기면 켜고 끄지 않는다
      RemoteService() => Btn('다시 확인', small: true, onPressed: busy ? null : () => _start(s)),
      _ => _Toggle(
          on: isUp(state) || state == ItemState.stopping,
          onChanged: busy || dockerOff || state == ItemState.stopping ? null : (on) => on ? _start(s) : _stop(s),
        ),
    };
    final failed = state.isFailure || state == ItemState.portBusy || state == ItemState.disconnected;
    return Material(
      color: failed ? const Color(0xFFFEF6F5) : C.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: failed ? const Color(0xFFF2B8B5) : (selected ? C.primary : C.border),
          width: selected || failed ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        key: ValueKey('flow-${s.id}'),
        borderRadius: BorderRadius.circular(12),
        onTap: s is RemoteService ? null : () => setState(() => _picked = s.id),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
                  Text(s.id, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  Row(spacing: 5, children: [
                    if (s is ComposeService) const Whale(),
                    Flexible(child: Text(kindLine(s), overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: C.muted))),
                  ]),
                ]),
              ),
              action,
            ]),
            const SizedBox(height: 2),
            // 상태 글자는 왼쪽, [열기]는 같은 줄 오른쪽 끝
            Row(spacing: 8, children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: external
                      ? _dotLabel(StatusChip(_outsideDocker(s) ? '밖에서 켜짐' : '이미 켜져 있음 · 터미널', C.ok))
                      : state == ItemState.unknown
                          ? Tooltip(message: '포폴링이 띄운 프로그램인지 확인할 수 없어 끄지 않았어요. 위 안내를 봐 주세요.', child: _dotLabel(stateChip(state)))
                          : _dotLabel(skipped ? const StatusChip('건너뜀', C.idle) : stateChip(seen && state == ItemState.skipped ? ItemState.stopped : state)),
                ),
              ),
              if (_webPort(s, state == ItemState.ready || external) case final port?)
                Tooltip(message: 'localhost:$port', child: Btn('열기', small: true, onPressed: () => widget.openUrl(Uri.parse('http://localhost:$port')))),
            ]),
            if (blocked != null) Text(blocked, style: TextStyle(fontSize: 12.5, color: C.warn.$2)),
            // "이미지 만드는 중"·"api 와 함께 켜졌어요"(#178)
            if (s is! RemoteService && !external && isUp(state) && _reasons[item] != null)
              Text(_reasons[item]!, style: const TextStyle(fontSize: 12.5, color: C.muted)),
          ]),
        ),
      ),
    );
  }

  /// 목업 v2 카드 아래 상태: 배경 없이 점 + 굵은 글자.
  static Widget _dotLabel(StatusChip chip) => Row(mainAxisSize: MainAxisSize.min, spacing: 7, children: [
        if (chip.loading) const RunnerLoader(size: 20) else Container(width: 8, height: 8, decoration: BoxDecoration(color: chip.tone.$2, shape: BoxShape.circle)),
        Flexible(child: Text(chip.label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: chip.tone.$2))),
      ]);

  Widget _tabBar() {
    final labels = ['로그', for (final t in widget.tabs) t.label];
    Widget badge(int i) {
      final stream = i == 0 ? null : _badges[widget.tabs[i - 1].id];
      if (stream == null) return const SizedBox.shrink();
      return StreamBuilder<int>(
        stream: stream,
        builder: (_, snap) => (snap.data ?? 0) > 0
            ? Container(
                margin: const EdgeInsets.only(left: 6),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: C.warn.$1, borderRadius: BorderRadius.circular(9)),
                child: Text('${snap.data}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: C.warn.$2)),
              )
            : const SizedBox.shrink(),
      );
    }

    return Row(key: const ValueKey('project-tabs'), children: [
      for (final (i, label) in labels.indexed)
        if (!_tabHidden(i))
        InkWell(
          onTap: () => setState(() => _tab = i),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: _shownTab == i ? C.primary : Colors.transparent, width: 2))),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(label, key: const ValueKey('tab-label'), style: TextStyle(fontSize: 14, fontWeight: _shownTab == i ? FontWeight.w600 : FontWeight.w400, color: _shownTab == i ? C.text : C.text2)),
              badge(i),
            ]),
          ),
        ),
    ]);
  }

  List<ServiceConfig> get _logged => [for (final s in _services) if (s is! RemoteService) s];

  /// 실패 안내 카드를 보일 항목: 고른 카드 → 실패한 항목.
  /// 고른 카드가 그 자체로 실패 중이면 그 카드, 아니면 실패한 항목. 로그 칸이 다른 항목에 머물러도 실패 안내 카드는 실패를 따라간다.
  ServiceConfig? get _failedService {
    final logged = _logged;
    final picked = logged.where((s) => s.id == _picked).firstOrNull;
    if (picked != null && _isFailing(picked)) return picked;
    return logged.where((s) => s.id == _failedOf(logged)).firstOrNull ?? picked;
  }

  /// 시작 단계에서 실패해 볼 만한 로그가 없는 항목. 자동으로 이 항목 로그로 바꾸면 보던 로그가 갑자기 빈 화면으로 바뀐다.
  /// 프로세스는 포트 사용 중·도구 없음·.env 없음일 때. Docker 는 컨테이너가 새로 만들어지거나 못 만들어져 로그가 없으니,
  /// 떠 있다가 멈췄거나([Crashed]) 준비 시간이 지난([ReadyTimeout]) 것만 빼고 모두. 원인을 모르는 옛 기록도 시작 실패로 본다.
  /// [cause] 는 방금 온 실패 이벤트의 원인. 없으면 실행기가 아는 원인과 마지막 실행 기록에서 찾는다.
  bool _neverStarted(ServiceConfig s, [FailureCause? cause]) {
    final item = _ref(s);
    cause ??= widget.runner.causeOf(item) ?? _summary?.items.where((r) => r.item == item).firstOrNull?.cause;
    return switch (s) {
      ComposeService() => cause is! Crashed && cause is! ReadyTimeout,
      _ => cause is PortBusy || cause is ToolMissing || cause is EnvFileMissing,
    };
  }

  /// 로그 탭에 보일 항목: 고른 카드 → 실패한 항목 → 첫 프로세스.
  /// 시작도 못 한 실패 항목은 로그가 없어, 자동으로 바꾸면 보던 로그가 갑자기 비어 보인다. 그 실패는 안내 카드([_failedService])로 보인다.
  ServiceConfig? get _selectedService {
    final logged = _logged;
    if (logged.isEmpty) return null;
    ServiceConfig? byId(String? id) => logged.where((s) => s.id == id).firstOrNull;
    final failed = byId(_failedOf(logged));
    return byId(_picked) ?? (failed != null && !_neverStarted(failed) ? failed : null) ?? logged.whereType<ProcessService>().firstOrNull ?? logged.first;
  }

  Widget _logTab() {
    final s = _selectedService;
    final logs = widget.logs;
    final qa = widget.qa;
    final health = qa == null ? null : HealthSection(projectId: _id, qa: qa, projects: widget.projects, summary: widget.panels.qaSummary, recheck: _recheck, suggester: widget.suggester, changedAt: _later(_summary?.finishedAt, _changedAt));
    if (s == null || logs == null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
        const Text('로그가 있는 실행 항목이 없어요.', style: TextStyle(color: C.muted)),
        ?health,
      ]);
    }
    final item = _ref(s);
    final failedItem = _ref(_failedService ?? s);
    // 잘 뜬 뒤 멈춘 항목은 전체 실행 결과에 실패로 남지 않아 지금 원인으로 만든다. 지난 실패보다 지금 멈춤이 먼저다.
    final result = switch (widget.runner.causeOf(failedItem)) {
      final Crashed c => ItemResult(item: failedItem, outcome: ItemOutcome.failed, reason: _reasons[failedItem], exitCode: c.exitCode, cause: c),
      _ => _summary?.items.where((r) => r.item == failedItem && r.outcome == ItemOutcome.failed).firstOrNull,
    };
    final failure = widget.panels.failure;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
      // shortcut: 전체 실행 기록이 없으면 카드도 없다(AI 분석이 기록을 함께 보낸다). 계약에서 run 이 선택이 되면 풀기.
      // 포트 충돌은 위 알림에 [이동]·[중지하고 시작] 버튼이 있어 안내 카드를 또 보이지 않는다.
      if (failure != null && result != null && result.cause is! PortBusy && _summary != null && !isUp(widget.runner.stateOf(failedItem))) failure(context, result, _summary!),
      // 빌드 실패면 실패 안내 카드(위)에 같은 [다시 빌드하고 시작]이 있다(#180).
      if ((s, widget.runner) case (ComposeService(), final ComposeRebuild control) when !(failure != null && result?.cause is ImageBuildFailed))
        _notice(C.idle, '${s.id} 코드를 고쳤으면 이미지를 다시 만들어야 새 코드가 돌아요.', [
          Btn('다시 빌드하고 시작', small: true, onPressed: _busy.contains(s.id) || _dockerIsOff || widget.runner.stateOf(item) == ItemState.stopping ? null : () => _rebuild(control, s)),
        ]),
      ItemLogView(key: ValueKey(item), item: item, service: s, runner: widget.runner, logs: logs, launcher: widget.launcher, failure: _reasons[item] ?? _lastRunReason(item)),
      ?health,
    ]);
  }

  /// 예: `12월 1일 17:56`, 올해가 아니면 `25년 12월 1일 17:56`
  static String _time(DateTime t) =>
      '${t.year == DateTime.now().year ? '' : '${t.year % 100}년 '}${t.month}월 ${t.day}일 ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static Widget _notice((Color, Color) tone, String text, List<Widget> actions) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: tone.$1, borderRadius: BorderRadius.circular(8)),
        child: Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Text(text, style: TextStyle(fontSize: 13, color: tone.$2)),
          ),
          ...actions,
        ]),
      );
}

/// 목업 v2 실행 흐름 카드의 켜기·끄기 스위치. 도움말(시작·중지)로 무엇을 하는지 알린다.
class _Toggle extends StatelessWidget {
  const _Toggle({required this.on, required this.onChanged});

  final bool on;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: on ? '중지' : '시작',
        child: Semantics(
          toggled: on,
          button: true,
          child: GestureDetector(
            onTap: onChanged == null ? null : () => onChanged!(!on),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 40,
              height: 24,
              padding: const EdgeInsets.all(3),
              alignment: on ? Alignment.centerRight : Alignment.centerLeft,
              decoration: BoxDecoration(
                color: onChanged == null ? C.divider : (on ? C.primary : C.borderStrong),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Container(
                width: 18,
                height: 18,
                decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle, boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 2, offset: Offset(0, 1))]),
              ),
            ),
          ),
        ),
      );
}

/// 포폴링이 아직 실행하지 못하는 종류의 프로젝트 안내. 마스코트(실행 방법 없음 자세)와 함께 보인다.
class ComingSoonNotice extends StatelessWidget {
  const ComingSoonNotice({super.key});

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('coming-soon'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: C.warn.$1, borderRadius: BorderRadius.circular(10)),
        child: Row(mainAxisSize: MainAxisSize.min, spacing: 14, children: [
          const Mascot(MascotPose.empty, size: 56),
          Flexible(child: Text('해당 프로젝트 실행은 업데이트 예정입니다.', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: C.warn.$2))),
        ]),
      );
}
