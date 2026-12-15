import 'dart:async';
import 'dart:io';
import 'dart:math' show max, min;

import 'package:popoling_core/contracts.dart';
import 'package:popoling_runner_relay/log_file.dart';

import '../git/git_adapter.dart';
import '../log/log_store.dart';
import '../log/runner_log_excerpt.dart';
import '../process/flutter_devices.dart';
import '../process/process_launcher.dart';
import '../ready/readiness.dart';
import '../runtime/runtime_store.dart';
import 'compose_rebuild.dart';
import 'env_file.dart';
import 'start_order.dart';

/// 떠 있는 프로세스 항목 하나.
typedef LiveProcess = ({ItemRef item, ProcessService service, RunningProcess process});

/// [RunnerOrchestrator.endOutside] 의 결과. 꺼졌다 / 아직 켜져 있다(강제로 끌지 묻는다) / 그사이 다른 프로그램이 됐거나 이미 꺼져 끄지 않았다.
enum OutsideEnd { ended, stillRunning, changed }

/// [Orchestrator] 의 진짜 구현. 정책은 기획서 §6.
///
/// - 프로세스 항목은 [processes] 로 직접 띄우고, Compose·원격 항목은 C 의 [ItemLauncher] 에 맡긴다.
/// - 멈추는 건 이 객체가 띄운 프로세스와 `popoling-<프로젝트ID>` Compose 항목뿐이다. 포트·PID 만으로 멈추지 않는다.
/// - 다른 기능의 구현은 함수로 받아 처음 쓸 때 꺼낸다(`AppRegistry` 약속: 등록이 다 끝난 뒤 꺼낸다).
/// - 항목마다 시작은 한 번에 하나만 돈다. 시작하는 중에 멈추면 그 시작은 상태를 바꾸지 않고 끝난다.
/// - 마지막 전체 실행 결과와 띄운 프로세스는 [store] 에 남긴다. 앱을 다시 켰을 때 되살리는 건 복구(FR-11)가 한다.
class RunnerOrchestrator implements Orchestrator, RunControl, OutsideRunCheck, ComposeRebuild {
  RunnerOrchestrator({
    required this.projects,
    required this.launcher,
    required this.ports,
    required this.http,
    required this.runtime,
    required this.processes,
    required this.logs,
    required this.store,
    this.git,
    this.env,
    this.mobile,
    this.outsideEndWait = const Duration(seconds: 5),
    this.composeCheckInterval = const Duration(seconds: 5),
  });

  /// 켜 둔 Docker 항목이 살아 있는지 다시 보는 간격.
  final Duration composeCheckInterval;

  /// 터미널에서 켠 항목에 종료 신호를 보낸 뒤 꺼지기를 기다리는 시간.
  final Duration outsideEndWait;

  /// 전체 실행 전에 Docker 가 켜져 있는지 본다(AT-08). 없으면 보지 않는다.
  final EnvChecker Function()? env;

  /// 모바일 `flutter run` 이 띄울 기기를 찾는다. 없으면 명령을 그대로 띄운다.
  final FlutterDevices? mobile;

  /// 설정과 다르게 쓴 준비 조건. [더 기다리기]가 같은 조건으로 기다려야 앱이 뜨기 전에 `준비 완료`가 되지 않는다.
  final _conditions = <ItemRef, ReadyCondition>{};

  /// 프로젝트마다 고른(또는 지난번에 쓴) 기기. 앱을 켜 둔 동안만 기억한다.
  final _selected = <String, MobileTarget>{};

  /// 기기를 골라야 하는 모바일 앱의 작업 폴더들. 폴더만 보고 바로 답한다.
  Future<List<String>> _mobileFolders(String projectId) async {
    if (mobile == null) return const [];
    final project = await _project(projectId, checkConfig: false);
    return [
      for (final s in _services(project).whereType<ProcessService>())
        if (_inside(project.folderPath, s.cwd) case final cwd? when FlutterDevices.applies(s.command, cwd)) cwd,
    ];
  }

  /// 기기를 골라야 하는 모바일 앱이 있는 프로젝트인가.
  Future<bool> hasMobile(String projectId) async => (await _mobileFolders(projectId)).isNotEmpty;

  /// 실행 버튼 옆 드롭다운에 보일 기기 목록. `flutter devices` 를 불러 몇 초 걸린다. 모바일 앱이 없으면 null.
  Future<({List<MobileTarget> targets, MobileTarget? selected})?> deviceList(String projectId) async {
    final devices = mobile;
    final folders = await _mobileFolders(projectId);
    if (devices == null || folders.isEmpty) return null;
    final targets = await devices.targets(desktop: folders.any(FlutterDevices.hasDesktop), web: folders.any(FlutterDevices.hasWeb));
    return (targets: targets, selected: FlutterDevices.again(_selected[projectId], targets) ?? targets.firstOrNull);
  }

  void selectDevice(String projectId, MobileTarget target) => _selected[projectId] = target;

  final ProjectRepository Function() projects;
  final ItemLauncher Function() launcher;
  final PortProbe Function() ports;
  final HttpProbe Function() http;
  final RuntimeQuery Function() runtime;
  final ProcessLauncher processes;
  final LogStore logs;
  final RuntimeStore store;

  /// 전체 실행 전에 최신 코드를 받는다. 없으면 받지 않는다.
  final GitAdapter? git;

  final _events = StreamController<RunEvent>.broadcast();
  final _states = <ItemRef, ItemState>{};
  final _running = <ItemRef, RunningProcess>{};
  final _exitCodes = <ItemRef, int>{};
  final _causes = <ItemRef, FailureCause>{};

  /// 진행 중인 시작. 멈추면 완료해서 그 시작을 끊는다.
  final _starting = <ItemRef, Completer<void>>{};

  /// 진행 중인 시작의 결과. 같은 항목을 또 시작하면(전체 실행과 단일 시작이 겹칠 때 등) 이걸 같이 기다린다.
  final _ups = <ItemRef, Future<ItemResult>>{};
  final _stopping = <ItemRef>{};

  /// 앱을 다시 켠 뒤 되살린 항목. 준비 완료가 아니어도 끝나면 상태를 바꾼다.
  final _recovered = <ItemRef>{};

  /// 띄울 때 쓴 설정. 설정 파일이 깨지거나 항목이 빠져도 띄운 것은 멈출 수 있어야 한다.
  final _launched = <ItemRef, ServiceConfig>{};
  final _runAlls = <String, Future<RunSummary>>{};

  /// 진행 중인 전체 실행의 [시작 취소]. 누르면 완료한다.
  final _cancelRuns = <String, Completer<void>>{};

  /// 진행 중인 전체 실행이 새로 시작한 항목. [시작 취소]는 이 항목만 멈춘다(실행 전에 이미 떠 있던 항목은 그대로 둔다).
  final _runStarted = <String, List<ServiceConfig>>{};

  /// 프로젝트마다 Git 탭에서 받고 있는 최신 코드. 전체 실행은 이게 끝난 뒤 띄운다.
  final _pullNows = <String, Future<PullResult?>>{};

  /// 프로세스 항목의 출력과 끝남. [더 기다리기]가 준비 확인을 다시 걸 때 쓴다.
  final _lines = <ItemRef, Stream<String>>{};
  final _exits = <ItemRef, Future<int>>{};

  /// 준비 시간을 넘긴 뒤에 준비 로그가 나왔다. [더 기다리기]를 누르면 바로 준비 완료다.
  final _lateReady = <ItemRef>{};

  Future<void>? _recovery;

  /// `확인 불가` 항목 → 기록의 PID.
  final _unknownPids = <ItemRef, int>{};

  /// 터미널 등 포폴링 밖에서 이미 켜 둔 포트 없는 항목 → 그 PID. 상태는 `준비 완료`로 알리고(홈 카드가 실행 중으로 센다), 끄지 않는다.
  final _externalPids = <ItemRef, int>{};

  /// 터미널 등 포폴링 밖에서 켜 둔 Docker 항목(#265). `준비 완료`로 알리고 끄지 않는다.
  final _outsideCompose = <ItemRef>{};

  /// [item] 이 포폴링 밖에서 켜 둔 Docker 항목인지.
  bool outsideCompose(ItemRef item) => stateOf(item) == ItemState.ready && _outsideCompose.contains(item);

  /// 아직 정리가 끝나지 않은 시작. 멈춰서 [_ups] 에서 빠진 것도 들어 있다.
  final _inFlight = <Future<void>>{};

  /// 프로젝트별 전체 종료 횟수. 전체 실행은 시작 때 값과 달라지면 남은 항목을 띄우지 않는다.
  final _stopAlls = <String, int>{};

  /// 항목을 마지막으로 멈춘 버튼 이름. 켜는 중에 멈춘 이유 문장에 쓴다(#274).
  final _stoppedBy = <ItemRef, String>{};

  Readiness get _readiness => Readiness(ports: ports(), http: http());

  @override
  Stream<RunEvent> get events => _events.stream;

  @override
  ItemState stateOf(ItemRef item) => _states[item] ?? ItemState.stopped;

  @override
  FailureCause? causeOf(ItemRef item) => _causes[item];

  /// 지금 떠 있는, 이 객체가 띄운 프로세스 항목. `RuntimeQuery` 가 포트 주인을 판단할 때 쓴다.
  Iterable<LiveProcess> get liveProcesses => [
        for (final MapEntry(key: item, value: process) in _running.entries)
          if (_launched[item] case final ProcessService service) (item: item, service: service, process: process),
      ];

  /// 포폴링 밖(터미널 등)에서 켜 둔 항목과 그 PID. 사용량 패널이 함께 잰다.
  Iterable<({ItemRef item, int pid})> get outsideProcesses => [
        for (final MapEntry(key: item, value: pid) in _externalPids.entries) (item: item, pid: pid),
      ];

  /// `확인 불가` 항목의 기록에 남은 PID. 사용자가 활동 모니터·작업 관리자에서 직접 찾아보게 알려 준다(#102).
  int? unknownPid(ItemRef item) => stateOf(item) == ItemState.unknown ? _unknownPids[item] : null;

  /// 터미널 등에서 켠 [item] 이 이 포폴링 자신을 켠 프로세스인가. 끄면 포폴링도 같이 꺼진다. 아니거나 알 수 없으면 false.
  Future<bool> containsSelf(ItemRef item) async {
    final pid = externalPid(item);
    return pid != null && await processes.containsSelf(pid);
  }

  /// 포폴링 밖(터미널 등)에서 이미 켜져 있는 항목의 PID. 아니면 null.
  int? externalPid(ItemRef item) => stateOf(item) == ItemState.ready ? _externalPids[item] : null;

  @override
  Future<void> recheckOutside() async {
    final List<Project> all;
    try {
      all = await projects().listProjects();
    } on Object {
      return;
    }
    for (final p in all) {
      await checkExternal(p.id);
    }
  }

  /// 포트 없는 프로세스 항목 중 꺼져 있는 것이 포폴링 밖에서 켜져 있는지 다시 본다. 프로젝트 화면을 열 때·새로고침 때 부른다.
  /// 켜져 있으면 `준비 완료`(이미 켜져 있음)로, 그사이 꺼졌으면 `중지`로 돌린다. 예외를 던지지 않는다.
  Future<void> checkExternal(String projectId) {
    // 창을 오가거나 F5 를 연달아 눌러도 겹쳐 돌지 않는다. 확인 중에 온 요청은 끝난 뒤 한 번 더 본다
    if (_checking[projectId] case final running?) {
      _checkAgain.add(projectId);
      return running;
    }
    return _checking[projectId] = () async {
      try {
        do {
          await _checkExternalOnce(projectId);
        } while (_checkAgain.remove(projectId));
      } finally {
        _checking.remove(projectId);
      }
    }();
  }

  /// 안 켜져 있는 상태. 앞 항목 때문에 건너뛴 것도 밖에서 켰을 수 있다.
  static bool _isOff(ItemState s) => s == ItemState.stopped || s == ItemState.skipped;

  final _checking = <String, Future<void>>{};
  final _checkAgain = <String>{};

  Future<void> _checkExternalOnce(String projectId) async {
    try {
      final project = await _project(projectId, checkConfig: false);
      final composes = <Future<void>>[]; // Docker 확인은 느려서 한꺼번에 한다
      for (final s in project.config?.services ?? const <ServiceConfig>[]) {
        if (s is ComposeService) {
          composes.add(_checkOutsideCompose(project, s));
          continue;
        }
        if (s is! ProcessService || s.ports.isNotEmpty) continue;
        final item = _ref(project, s);
        bool idle() => externalPid(item) != null || (_isOff(stateOf(item)) && !_running.containsKey(item) && !_starting.containsKey(item));
        if (!idle()) continue;
        final pid = await _findOutside(project, s);
        if (!idle()) continue; // 확인하는 사이 시작했으면 건드리지 않는다(창으로 돌아오며 바로 [시작]을 누른 경우)
        final external = externalPid(item) != null;
        if (pid != null) {
          if (_externalPids[item] != pid || !external) _markExternal(item, pid);
        } else if (external) {
          _set(item, ItemState.stopped);
        }
      }
      await Future.wait(composes);
    } on Object {
      return;
    }
  }

  /// 꺼져 있거나 밖에서 켠 것으로 알던 Docker 항목을 다시 본다. 확인하지 못해도 다른 항목은 계속 본다.
  Future<void> _checkOutsideCompose(Project project, ComposeService s) async {
    final item = _ref(project, s);
    bool idle() => outsideCompose(item) || (_isOff(stateOf(item)) && !_starting.containsKey(item));
    if (!idle()) return;
    var found = const <ContainerStatus>[];
    try {
      if (await launcher().status(project.id, s) case ComposeStatus(:final outside)) found = outside;
    } on Exception {
      // Docker 가 꺼졌으면 밖에서 켠 것도 없다
    }
    if (!idle()) return; // 확인하는 사이 시작했으면 건드리지 않는다
    if (found.isNotEmpty) {
      if (!outsideCompose(item)) _markOutsideCompose(item, found);
    } else if (outsideCompose(item)) {
      _set(item, ItemState.stopped);
    }
  }

  void _markOutsideCompose(ItemRef item, List<ContainerStatus> containers) {
    _outsideCompose.add(item);
    _launched.remove(item); // 포폴링이 띄운 게 아니니 멈출 목록에 넣지 않는다
    _dockerDown.remove(item.projectId);
    _set(item, ItemState.ready, reason: '터미널 등에서 이미 켜져 있어요 (${containers.map((c) => c.name).join(', ')}).');
  }

  /// 포폴링이 띄운 것은 밖에서 켠 것이 아니다. 명령·폴더가 같은 항목이 여럿이면 서로를 찾는다(#280).
  Future<int?> _findOutside(Project project, ProcessService s) async {
    final cwd = _inside(project.folderPath, s.cwd);
    if (cwd == null) return null;
    final pid = await processes.findRunning(s.command, workingDirectory: cwd);
    if (pid == null) return null;
    for (final mine in [..._running.values]) {
      if (await mine.contains(pid)) return null;
    }
    return pid;
  }

  /// 터미널 등에서 켠 항목([externalPid])을 끈다. 사용자가 확인 창에서 동의한 뒤에만 부른다. 예외를 던지지 않는다.
  ///
  /// 끄기 직전에 같은 명령·작업 폴더로 다시 찾아 PID 가 그대로일 때만 신호를 보낸다(PID 는 재사용된다).
  /// [force] 가 false 면 정상 종료. [outsideEndWait] 안에 안 꺼지면 [OutsideEnd.stillRunning] 이니 강제로 끌지 다시 묻는다.
  Future<OutsideEnd> endOutside(ItemRef item, {bool force = false}) async {
    final pid = externalPid(item);
    if (pid == null) return OutsideEnd.changed;
    try {
      final project = await _project(item.projectId, checkConfig: false);
      final s = project.config?.services.where((s) => s.id == item.serviceId).firstOrNull;
      if (s is! ProcessService || await _findOutside(project, s) != pid) {
        await checkExternal(item.projectId); // 바뀐 상태를 화면에 알린다
        return OutsideEnd.changed;
      }
      await processes.endOutside(pid, force: force);
      final watch = Stopwatch()..start();
      do {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (await _findOutside(project, s) != pid) {
          _set(item, ItemState.stopped);
          return OutsideEnd.ended;
        }
      } while (watch.elapsed < outsideEndWait);
      return OutsideEnd.stillRunning;
    } on Object {
      return OutsideEnd.stillRunning;
    }
  }

  void _markExternal(ItemRef item, int pid) {
    _externalPids[item] = pid;
    _launched.remove(item); // 포폴링이 띄운 게 아니니 앱을 닫을 때 끌 목록에 넣지 않는다
    _set(item, ItemState.ready, reason: '터미널 등에서 이미 켜져 있어요 (PID $pid).');
  }

  /// 마지막 [전체 실행]이 Docker 가 꺼져 있어 아무것도 띄우지 않았는지. Docker 항목이 뜨면 풀린다.
  bool dockerDown(String projectId) => _dockerDown.contains(projectId);
  final _dockerDown = <String>{};

  /// 이번에 앱을 켠 뒤 [전체 실행]이 Docker 를 본 프로젝트. 복구가 늦게 끝나도 새 결과를 덮지 않게.
  final _dockerChecked = <String>{};

  /// 확인할 수 없으면 꺼졌다고 보지 않는다(항목별 시작이 원인을 알려 준다).
  Future<bool> _dockerOff() async {
    if (env == null) return false;
    try {
      return (await env!().check(const [DockerRequirement()])).single.status == EnvStatus.daemonNotRunning;
    } catch (_) {
      return false;
    }
  }

  /// 화면이 Docker 항목의 시작 스위치를 막으려고 묻는다(AT-08). 확인할 수 없으면 false.
  Future<bool> dockerOff() => _dockerOff();

  /// Docker 가 꺼져 있으면 Compose 항목은 시작하지 않는다. `시작 실패`가 아니라 `중지` 그대로 두고 이유만 돌려준다(AT-08).
  Future<ItemResult?> _blockedByDocker(ItemRef item, ServiceConfig service) async {
    if (service is! ComposeService) return null;
    // 이미 켜졌거나 시작 중이면 막지 않는다. 켜진 항목은 `_up` 이 그대로 성공으로 돌려주고, 시작 중이면 같은 시작에 합쳐진다
    if (_ups.containsKey(item) || const {ItemState.ready, ItemState.running, ItemState.connected}.contains(stateOf(item))) return null;
    if (!await _dockerOff()) return null;
    return ItemResult(item: item, outcome: ItemOutcome.skipped, reason: dockerBlockedNotes([service])[service.id]);
  }

  StreamSubscription<List<Project>>? _listSub;
  var _known = <String>{};

  /// 목록에서 빠진 프로젝트의 상태·기록을 비운다. 앱 시작 때 한 번 부른다.
  /// 같은 폴더를 다시 등록하면 같은 ID 가 만들어져서, 비우지 않으면 지난 실패가 새 등록에 붙는다.
  void watchRemovedProjects() {
    _listSub ??= projects().watchProjects().listen((all) {
      final now = {for (final p in all) p.id};
      final removed = _known.difference(now);
      _known = now;
      for (final id in removed) {
        unawaited(forgetProject(id));
      }
    }, onError: (Object _) {}); // 목록을 못 읽으면 비우지 않는다. 앱 시작 때 뒤에서 도니 예외로 앱을 멈추면 안 된다
  }

  /// 목록에서 뺀 프로젝트의 상태·실행 기록·로그를 비운다. 폴더와 `popoling.yaml` 은 건드리지 않는다.
  /// 떠 있거나 시작·종료 중이거나 `확인 불가`인 항목이 있으면 아무것도 지우지 않는다(전체 종료가 멈출 수 있어야 한다).
  Future<void> forgetProject(String projectId) async {
    bool mine(ItemRef i) => i.projectId == projectId;
    if (_runAlls.containsKey(projectId) || _busy(projectId) || _states.entries.any((e) => mine(e.key) && e.value == ItemState.unknown)) return;
    for (final item in [..._states.keys.where(mine)]) {
      if (stateOf(item) != ItemState.stopped) _set(item, ItemState.stopped); // 열려 있는 화면의 카드도 `중지`로
    }
    _states.removeWhere((i, _) => mine(i));
    _causes.removeWhere((i, _) => mine(i));
    _launched.removeWhere((i, _) => mine(i));
    _externalPids.removeWhere((i, _) => mine(i));
    _unknownPids.removeWhere((i, _) => mine(i));
    _lateReady.removeWhere(mine);
    _selected.remove(projectId);
    _recovered.removeWhere(mine);
    _dockerDown.remove(projectId);
    _dockerChecked.remove(projectId);
    _stopAlls.remove(projectId);
    await store.removeProject(projectId);
    await store.flush();
    try {
      await logs.deleteProject(projectId);
    } on FileSystemException {
      // 로그를 못 지워도 상태는 이미 비웠다
    }
  }

  /// `확인 불가` 항목의 실행 기록만 지우고 `중지`로 둔다. 프로세스는 건드리지 않는다(남의 것일 수 있다).
  Future<void> forget(ItemRef item) async {
    if (stateOf(item) != ItemState.unknown) return;
    _unknownPids.remove(item);
    await store.removeProcess(item);
    await store.flush();
    _set(item, ItemState.stopped);
  }

  /// 지금 켜져 있는, 이 객체가 띄운 Compose 항목. 사용량 패널(FR-21)이 잰다.
  Iterable<({ItemRef item, ComposeService service})> get liveCompose => [
        for (final MapEntry(key: item, value: service) in _launched.entries)
          if (service is ComposeService &&
              const {ItemState.starting, ItemState.running, ItemState.ready, ItemState.readyTimeout}.contains(stateOf(item)))
            (item: item, service: service),
      ];

  Timer? _composeTimer;
  bool _checkingCompose = false;

  /// 켜 둔 Docker 항목의 컨테이너가 죽었는지 본다. 프로세스와 달리 종료를 알려 주는 곳이 없어 직접 묻는다.
  /// 시작하는 중인 항목이 있는 프로젝트는 건너뛴다(`up` 이 컨테이너를 다시 만드는 사이를 죽음으로 보지 않게).
  Future<void> _checkCompose() async {
    if (_checkingCompose) return;
    _checkingCompose = true;
    try {
      final live = liveCompose.toList();
      if (live.isEmpty) {
        _composeTimer?.cancel();
        _composeTimer = null;
        return;
      }
      for (final (:item, :service) in live) {
        final state = stateOf(item);
        bool unchanged() =>
            stateOf(item) == state &&
            identical(_launched[item], service) &&
            !_stopping.contains(item) &&
            !_starting.keys.any((i) => i.projectId == item.projectId);
        if (!unchanged()) continue;
        String reason;
        try {
          final status = await launcher().status(item.projectId, service);
          if (status is! ComposeStatus) continue;
          final alive = {for (final c in status.containers) c.service};
          if (alive.isNotEmpty && service.services.every(alive.contains)) continue;
          reason = '실행 중 컨테이너 종료';
        } on DockerNotRunningException {
          reason = 'Docker 꺼짐';
        } on Exception {
          continue; // 잠깐 확인하지 못한 것은 죽음이 아니다
        }
        if (unchanged()) _fail(item, reason, cause: const Crashed());
      }
    } finally {
      _checkingCompose = false;
    }
  }

  /// 앱을 다시 켜기 전에 띄운 프로세스·Compose 항목의 상태를 되살린다(FR-11). 앱 시작 때 한 번 부른다.
  ///
  /// 내가 띄운 중계라고 증명된 프로세스만 되살린다. 살아 있지만 증명할 수 없으면 확인 불가로 두고 멈추지 않는다.
  /// 예외를 던지지 않는다.
  Future<void> recover() => _recovery ??= _recover();

  Future<void> _recover() async {
    for (final r in await store.processes()) {
      if (r.appRunId == store.appRunId) continue;
      switch (await processes.attach(pid: r.pid, startedAt: r.startedAt, jobName: r.jobName)) {
        case Gone():
          unawaited(store.removeProcess(r.item));
        case Unverified():
          _unknownPids[r.item] = r.pid;
          _set(r.item, ItemState.unknown, reason: '앱을 다시 켜기 전에 띄운 프로세스인지 확인할 수 없어요.');
        case Attached(:final process):
          await _adopt(r, process);
      }
    }
    await _recoverCompose();
    await _recoverDockerDown();
    await recheckOutside();
  }

  /// 앱을 다시 켜도 마지막 [전체 실행]이 Docker 꺼짐으로 막혔으면 그대로 알린다(AT-08). 못 읽으면 알리지 않는다.
  Future<void> _recoverDockerDown() async {
    // shortcut: 실행 기록의 문구로 알아본다. C 의 dockerBlockedNotes 문구에 항목 이름이 들어가게 되면 기록에 따로 표시를 남긴다.
    final note = dockerBlockedNotes(const [ComposeService(id: 'x', file: '')])['x'];
    final List<Project> all;
    try {
      all = await projects().listProjects();
    } on Object {
      return;
    }
    for (final p in all) {
      try {
        final last = await store.lastRun(p.id);
        if (last == null || last.items.isEmpty || _dockerChecked.contains(p.id)) continue;
        if (!last.items.every((r) => r.outcome == ItemOutcome.skipped) || !last.items.any((r) => r.reason == note)) continue;
        _dockerDown.add(p.id);
        // 이미 열린 프로젝트 화면이 다시 그려 안내를 띄우게 알린다(상태는 그대로)
        final item = last.items.first.item;
        _events.add(ItemStateChanged(item, stateOf(item)));
      } on Object {
        continue; // 한 프로젝트를 못 읽어도 나머지는 본다
      }
    }
  }

  Future<void> _adopt(ProcessRecord r, RunningProcess process) async {
    final item = r.item;
    final ProcessService service;
    try {
      service = _service(await _project(item.projectId, checkConfig: false), item.serviceId) as ProcessService;
    } on Object {
      // 설정 없이 멈추는 길은 만들지 않는다. 기록은 남겨 두고 확인 불가로만 알린다.
      _unknownPids[item] = r.pid;
      _set(item, ItemState.unknown, reason: '설정에서 이 항목을 찾을 수 없어 확인할 수 없어요.');
      return;
    }
    _running[item] = process;
    _launched[item] = service;
    _recovered.add(item);
    unawaited(store.putProcess(ProcessRecord(
        item: item,
        pid: r.pid,
        pgid: r.pgid,
        command: r.command,
        startedAt: r.startedAt,
        appRunId: store.appRunId,
        jobName: r.jobName)));
    // 내 자식이 아니라 종료 코드를 받을 수 없으니, 중계가 로그 끝에 남긴 코드를 읽는다.
    unawaited(_allExited(process).then((code) async => _onExit(item, process, code < 0 ? await logs.lastExitCode(item) ?? -1 : code)));
    _set(item, ItemState.running);
    try {
      final ready = switch (service.ready) {
        LogReady() || NoneReady() => const ReadyResult.ready(), // 지난 출력은 다시 볼 수 없다. 떠 있으면 준비됐다고 본다
        final condition => await _readiness.wait(condition, exited: process.exitCode),
      };
      if (ready.ok && identical(_running[item], process) && stateOf(item) == ItemState.running) _set(item, ItemState.ready);
    } on Object {
      // 준비 확인 부품이 아직 없으면 실행 중으로 둔다
    }
  }

  /// `popoling-<프로젝트ID>` 컨테이너가 떠 있는 Compose 항목을 실행 중으로 둔다. Docker 가 꺼져 있으면 건너뛴다.
  Future<void> _recoverCompose() async {
    try {
      for (final project in await projects().listProjects()) {
        for (final s in _services(project).whereType<ComposeService>()) {
          final item = _ref(project, s);
          if (stateOf(item) == ItemState.stopped && await _composeLeftUp(project.id, s)) {
            _launched[item] = s;
            _set(item, ItemState.running);
            // 프로세스 항목(_adopt)처럼 준비까지 확인한다. 지난 출력은 다시 볼 수 없으니 로그·없음 조건은 떠 있으면 준비로 본다
            if (s.ready is LogReady || s.ready is NoneReady) {
              _set(item, ItemState.ready);
            } else {
              unawaited(_waitTracked(item, s));
            }
          }
        }
      }
    } on Object {
      // 앱 시작 때 뒤에서 도니 어떤 이유로든 앱을 멈추면 안 된다. 목록을 못 읽으면 되살리지 않는다
    }
  }

  /// 같은 프로젝트를 실행하는 중에 또 누르면 진행 중인 실행의 결과를 같이 기다린다.
  @override
  Future<RunSummary> runAll(String projectId) {
    if (_runAlls[projectId] case final running?) return running;
    late final Future<RunSummary> run;
    final cancel = _cancelRuns[projectId] = Completer<void>();
    final started = _runStarted[projectId] = [];
    run = _runAll(projectId, cancel, started).whenComplete(() {
      if (identical(_runStarted[projectId], started)) _runStarted.remove(projectId);
      // 전체 종료 뒤 새로 누른 실행이 자리를 차지했으면 그건 지우지 않는다
      if (identical(_runAlls[projectId], run)) _runAlls.remove(projectId);
      if (identical(_cancelRuns[projectId], cancel)) _cancelRuns.remove(projectId);
    });
    return _runAlls[projectId] = run;
  }

  Future<RunSummary> _runAll(String projectId, Completer<void> cancel, List<ServiceConfig> started) async {
    final stopAlls = _stopAlls[projectId] ?? 0; // 첫 await 전에 읽어야 그 사이 누른 전체 종료를 놓치지 않는다
    await _pullNows[projectId]?.then((_) {}, onError: (_) {}); // 받는 도중에 띄우면 반쯤 바뀐 코드로 실행된다. 실패는 Git 탭이 보여 준다
    var project = await _project(projectId);
    final startedAt = DateTime.now();
    // 기다림을 끊은 것이 [전체 종료]인지 [시작 취소]인지에 따라 안내 글의 버튼 이름이 다르다
    String by() => (_stopAlls[projectId] ?? 0) != stopAlls ? '전체 종료' : '시작 취소';
    PullResult cancelled() => PullResult(outcome: ItemOutcome.skipped, message: '${by()}를 눌러서 최신 코드를 받지 않았어요.');
    final pulling = project.config?.git.pullBeforeRun ?? false
        ? git?.pull(GitAdapter.repositoryFolder(project.folderPath), veto: () => cancel.isCompleted ? cancelled().message : _noPull(projectId, stopAlls))
        : null;
    // 받기가 느려도 시작 취소하면 바로 끝낸다. 뒤에서 마저 도는 받기는 veto 가 반영을 막는다.
    final pull = pulling == null ? null : await Future.any<PullResult?>([pulling, cancel.future.then((_) => cancelled())]);
    // 받은 코드의 popoling.yaml 로 띄운다. 받기 전에 읽은 설정으로 띄우면 새 코드를 예전 명령으로 실행한다(#103).
    if (pull?.outcome == ItemOutcome.ok && !cancel.isCompleted) {
      final fresh = await _reload(projectId) ?? project;
      if (fresh.configIssues.isNotEmpty) {
        final why = fresh.configIssues.any((i) => i.isUnconfirmedCommands)
            ? '최신 코드에서 실행 명령이 바뀌어 확인이 필요해요. 확인하기 전에는 아무것도 띄우지 않았어요.'
            : '최신 코드의 popoling.yaml 에 문제가 있어 아무것도 띄우지 않았어요: ${fresh.configIssues.first.message}';
        final summary = RunSummary(projectId: projectId, startedAt: startedAt, finishedAt: DateTime.now(), pull: pull, items: [
          for (final s in inStartOrder(_services(project))) ItemResult(item: _ref(project, s), outcome: ItemOutcome.skipped, reason: why),
        ]);
        await store.saveRun(summary);
        return summary;
      }
      project = fresh;
    }
    final results = <String, ItemResult>{};
    final order = inStartOrder(_services(project));
    // Docker 가 꺼져 있으면 하나도 띄우지 않는다. 일부만 뜨면 Docker 를 켠 뒤 다시 실행할 때 헷갈린다(§6, AT-08)
    final usesDocker = order.any((s) => s is ComposeService);
    if (usesDocker) _dockerChecked.add(projectId);
    if (usesDocker && await _dockerOff()) {
      _dockerDown.add(projectId);
      final notes = dockerBlockedNotes(order);
      final summary = RunSummary(projectId: projectId, startedAt: startedAt, finishedAt: DateTime.now(), pull: pull, items: [
        for (final s in order)
          ItemResult(item: _ref(project, s), outcome: ItemOutcome.skipped, reason: notes[s.id] ?? 'Docker 가 꺼져 있어 시작하지 않았어요.'),
      ]);
      await store.saveRun(summary);
      return summary;
    }
    _dockerDown.remove(projectId);
    for (final s in order) {
      final item = _ref(project, s);
      if (_waits(stateOf(item))) {
        _set(item, ItemState.waiting, reason: s.dependsOn.isEmpty ? '차례를 기다리는 중' : '${s.dependsOn.first} 준비를 기다리는 중');
      }
    }
    // shortcut: 의존이 없는 항목도 차례로 띄운다(§6: MVP 는 순차 허용). 느리면 병렬로 바꾼다.
    for (final s in order) {
      final item = _ref(project, s);
      final failedDep = s.dependsOn.where((d) => results[d] != null && results[d]!.outcome != ItemOutcome.ok);
      if ((_stopAlls[projectId] ?? 0) != stopAlls || cancel.isCompleted) {
        if (stateOf(item) == ItemState.waiting) _set(item, ItemState.stopped);
        results[s.id] = ItemResult(item: item, outcome: ItemOutcome.skipped, reason: '${by()}를 눌러서 시작하지 않았어요.', stoppedByUser: true);
      } else if (failedDep.isNotEmpty) {
        final dep = results[failedDep.first]!;
        final what = dep.stoppedByUser
            ? '항목을 중지해서'
            : dep.outcome == ItemOutcome.failed
                ? '항목이 실패해서'
                : '항목을 건너뛰어서';
        final reason = '${failedDep.first} $what 시작하지 않았어요.';
        if (stateOf(item) == ItemState.waiting) _set(item, ItemState.skipped, reason: reason);
        results[s.id] = ItemResult(item: item, outcome: ItemOutcome.skipped, reason: reason);
      } else {
        // 시작 취소는 기다림을 끊고, 이번 실행이 새로 시작한 항목도 멈춘다(cancelRun).
        if (s is! RemoteService && !_isUp(stateOf(item))) started.add(s);
        results[s.id] = await Future.any<ItemResult?>([_up(project, s), cancel.future.then((_) => null)]) ??
            ItemResult(item: item, outcome: ItemOutcome.skipped, reason: '켜는 중에 ${by()}를 눌러서 멈췄어요.', stoppedByUser: true);
      }
    }
    final summary = RunSummary(
        projectId: projectId, startedAt: startedAt, finishedAt: DateTime.now(), items: [...results.values], pull: pull);
    // 사용자가 [시작 취소]·중지해서 끝난 실행은 실패가 아니다. 남기면 홈 카드가 `실패`, 항목이 `건너뜀`으로 보인다
    final stopped = cancel.isCompleted || (_stopAlls[projectId] ?? 0) != stopAlls || results.values.any((r) => r.stoppedByUser);
    if (!stopped || results.values.any((r) => r.outcome == ItemOutcome.failed)) await store.saveRun(summary);
    if (summary.succeeded) _events.add(RunSucceeded(summary));
    return summary;
  }

  /// 전체 실행에서 `대기 중`으로 바꿀 상태. 떠 있거나(준비 시간 초과 포함) 멈추는 중이거나 확인 불가인 항목은 그대로 둔다.
  static bool _waits(ItemState s) => switch (s) {
        ItemState.starting ||
        ItemState.running ||
        ItemState.ready ||
        ItemState.connected ||
        ItemState.stopping ||
        ItemState.readyTimeout ||
        ItemState.unknown =>
          false,
        _ => true,
      };

  /// 지금 코드를 바꾸면 안 되는 이유. [stopAlls] 는 전체 실행을 시작할 때의 전체 종료 횟수.
  String? _noPull(String projectId, int stopAlls) {
    if ((_stopAlls[projectId] ?? 0) != stopAlls) return '전체 종료를 눌러서 최신 코드를 받지 않았어요.';
    return _busy(projectId) ? '실행 중인 항목이 있어 최신 코드를 받지 않았어요. 전체 종료 뒤 다시 실행하면 받아요.' : null;
  }

  bool _busy(String projectId) {
    const up = {ItemState.starting, ItemState.running, ItemState.ready, ItemState.stopping};
    return _running.keys.any((i) => i.projectId == projectId) ||
        _starting.keys.any((i) => i.projectId == projectId) ||
        _launched.keys.any((i) => i.projectId == projectId && up.contains(stateOf(i)));
  }

  /// Git 탭 [최신 코드 받기](#84). 받는 방식·안전장치는 전체 실행 전 받기와 같고, 실행 중이면 코드를 바꾸지 않는다.
  /// 저장소가 아니면 null. 이미 받는 중이면 그 결과를 함께 쓴다.
  Future<PullResult?> pullNow(String projectId) {
    if (_pullNows[projectId] case final running?) return running;
    late final Future<PullResult?> pulling;
    pulling = _pullNow(projectId).whenComplete(() {
      if (identical(_pullNows[projectId], pulling)) _pullNows.remove(projectId);
    });
    return _pullNows[projectId] = pulling;
  }

  Future<PullResult?> _pullNow(String projectId) async {
    const busy = '실행 중인 항목이 있어요. 전체 종료한 뒤 다시 눌러 주세요.';
    // 받기 시작 뒤 누른 전체 실행은 이 받기를 기다리니, 전체 실행 중인지는 처음에만 본다
    String? veto() => _busy(projectId) ? busy : null;
    final git = this.git;
    if (git == null) return null;
    if (_runAlls.containsKey(projectId) || _busy(projectId)) return const PullResult(outcome: ItemOutcome.skipped, message: busy);
    final project = await _project(projectId, checkConfig: false);
    final pull = await git.pull(GitAdapter.repositoryFolder(project.folderPath), veto: veto, beforeRun: false);
    // 받은 popoling.yaml 을 목록에 반영한다. 실행 명령이 바뀌었으면 `명령 확인 필요` 가 붙어 다음 실행 전에 묻는다(#103).
    if (pull?.outcome == ItemOutcome.ok) await _reload(projectId);
    return pull;
  }

  @override
  Future<RunSummary> stopAll(String projectId) async {
    _stopAlls.update(projectId, (n) => n + 1, ifAbsent: () => 1);
    _runAlls.remove(projectId); // 진행 중인 실행은 남은 항목을 건너뛰고 끝난다. 다음 [전체 실행]은 새로 시작한다
    // 최신 코드를 받거나 준비를 기다리는 중이어도 실행이 바로 끝나게 기다림을 끊는다
    if (_cancelRuns[projectId] case final cancel? when !cancel.isCompleted) cancel.complete();
    final startedAt = DateTime.now();
    List<ServiceConfig> current;
    try {
      final project = await _project(projectId, checkConfig: false);
      current = inStartOrder(_services(project)).reversed.where((s) => s is! RemoteService).toList();
    } on ProjectNotFoundException {
      // 실행 중에 목록에서 뺐어도 띄운 것은 멈춰야 고아 프로세스가 남지 않는다
      if (!_launched.keys.any((k) => k.projectId == projectId)) rethrow;
      current = const [];
    }
    final ids = {for (final s in current) s.id};
    // 설정에서 빠졌지만 띄워 둔 항목을 먼저 멈춘다
    final removed = [
      for (final MapEntry(:key, :value) in _launched.entries)
        if (key.projectId == projectId && !ids.contains(key.serviceId)) value,
    ];
    final items = [for (final s in [...removed.reversed, ...current]) await _down(projectId, s, by: '전체 종료')];
    return RunSummary(projectId: projectId, startedAt: startedAt, finishedAt: DateTime.now(), items: items);
  }

  @override
  Future<void> cancelRun(String projectId) async {
    final cancel = _cancelRuns.remove(projectId);
    if (cancel == null || cancel.isCompleted) return;
    _runAlls.remove(projectId); // 다음 [전체 실행]은 새로 시작한다
    final started = _runStarted.remove(projectId) ?? const <ServiceConfig>[];
    cancel.complete();
    // 이번 실행이 시작한 항목은 거꾸로 멈춘다. 일부만 뜬 채 남으면 어디까지 떴는지 알기 어렵다.
    for (final s in started.reversed) {
      await _down(projectId, s, by: '시작 취소');
    }
  }

  static bool _isUp(ItemState s) => switch (s) {
        ItemState.starting || ItemState.running || ItemState.ready || ItemState.stopping || ItemState.readyTimeout => true,
        _ => false,
      };

  @override
  Future<ItemResult> waitLonger(ItemRef item) async {
    final service = _launched[item];
    if (stateOf(item) != ItemState.readyTimeout || service == null) {
      return ItemResult(item: item, outcome: ItemOutcome.failed, reason: '준비 시간을 넘긴 항목만 더 기다릴 수 있어요.');
    }
    if (_ups[item] case final up?) return up;
    final r = await _waitTracked(item, service);
    if (r.outcome == ItemOutcome.ok) await _resumeSkipped(item.projectId);
    return r;
  }

  /// [_waitOnce] 를 [_ups]·[_inFlight] 에 건다. 같은 항목을 또 시작하면 이걸 같이 기다리고, 앱 종료는 끝까지 기다린다.
  Future<ItemResult> _waitTracked(ItemRef item, ServiceConfig service, {String? reason}) {
    late final Future<ItemResult> up;
    up = _waitOnce(item, service, reason: reason).whenComplete(() {
      if (identical(_ups[item], up)) _ups.remove(item);
    });
    _inFlight.add(up);
    unawaited(up.whenComplete(() => _inFlight.remove(up)));
    return _ups[item] = up;
  }

  /// 떠 있는 항목의 준비 확인을 건다([더 기다리기], 함께 켜진 Docker 항목). 프로세스는 끄지 않는다.
  Future<ItemResult> _waitOnce(ItemRef item, ServiceConfig service, {String? reason}) async {
    final cancel = Completer<void>();
    _starting[item] = cancel; // 멈추면 기다림을 끊는다
    try {
      _set(item, ItemState.running, reason: reason);
      if (_lateReady.remove(item)) {
        _set(item, ItemState.ready);
        return ItemResult(item: item, outcome: ItemOutcome.ok);
      }
      final exited = _exits[item];
      final r = switch (service) {
        ProcessService(:final ready) => _running.containsKey(item) && exited != null
            ? await _readiness.wait(_conditions[item] ?? ready, lines: _lines[item], exited: exited, cancelled: cancel.future)
            : const ReadyResult.failed('이미 종료돼서 더 기다릴 수 없어요.'),
        ComposeService(:final ready) => await _readiness.wait(
            ready,
            lines: ready is LogReady ? launcher().logs(item.projectId, service) : null,
            composeHealthy: () => _composeHealthy(item.projectId, service),
            cancelled: cancel.future,
          ),
        RemoteService() => const ReadyResult.failed('원격 항목은 연결만 확인해요.'),
      };
      if (cancel.isCompleted) return _cancelled(item);
      if (r.ok || _lateReady.contains(item)) {
        _lateReady.remove(item);
        _set(item, ItemState.ready);
        return ItemResult(item: item, outcome: ItemOutcome.ok);
      }
      final evidence = await _evidence(item);
      if (cancel.isCompleted) return _cancelled(item);
      if (r.timedOut) return _fail(item, r.reason!, cause: ReadyTimeout(service.ready.timeout, evidence: evidence));
      final code = _exitCodes[item];
      if (code == 0) {
        _set(item, ItemState.stopped, reason: r.reason);
        return ItemResult(item: item, outcome: ItemOutcome.failed, reason: r.reason, exitCode: 0);
      }
      // 준비 시간 초과였다가 스스로 끝났으니 멈춤이다(§6 상태 전이)
      return _fail(item, r.reason!, exitCode: code, cause: Crashed(exitCode: code, evidence: evidence));
    } catch (e) {
      if (cancel.isCompleted) return _cancelled(item);
      return _fail(item, e is PopolingException ? e.message : '준비를 확인하지 못했어요: $e');
    } finally {
      if (identical(_starting[item], cancel)) _starting.remove(item);
    }
  }

  /// [더 기다리기]로 준비된 뒤, 앞 항목이 모두 준비된 `건너뜀` 항목을 시작 순서대로 이어서 시작한다.
  Future<void> _resumeSkipped(String projectId) async {
    final Project project;
    try {
      project = await _project(projectId);
    } on Exception {
      return; // 설정이 깨졌거나 목록에서 빠졌으면 이어서 시작하지 않는다
    }
    bool up(String id) => const {ItemState.ready, ItemState.connected}.contains(stateOf(ItemRef(projectId: projectId, serviceId: id)));
    for (final s in inStartOrder(_services(project))) {
      if (stateOf(_ref(project, s)) == ItemState.skipped && s.dependsOn.every(up)) await _up(project, s);
    }
  }

  @override
  Future<ItemResult> start(ItemRef item) async {
    final project = await _project(item.projectId);
    final service = _service(project, item.serviceId);
    if (await _blockedByDocker(item, service) case final blocked?) return blocked;
    return _fixLastRun(await _up(project, service));
  }

  /// 항목을 따로 켜서 성공했으면 마지막 전체 실행 기록의 그 항목도 성공으로 고친다.
  /// 안 그러면 카드가 `실행 중`인데 `마지막 실행 · 실패`로 남는다. 시각은 그대로 둔다.
  Future<ItemResult> _fixLastRun(ItemResult result) async {
    if (result.outcome != ItemOutcome.ok) return result;
    final last = await store.lastRun(result.item.projectId);
    if (last == null || !last.items.any((r) => r.item == result.item && r.outcome != ItemOutcome.ok)) return result;
    await store.saveRun(RunSummary(
      projectId: last.projectId,
      startedAt: last.startedAt,
      finishedAt: last.finishedAt,
      pull: last.pull,
      items: [for (final r in last.items) r.item == result.item ? result : r],
    ));
    return result;
  }

  @override
  Future<ItemResult> rebuildAndStart(ItemRef item) async {
    final project = await _project(item.projectId);
    final service = _service(project, item.serviceId);
    if (service is! ComposeService) return _fail(item, 'Docker 항목만 다시 빌드할 수 있어요.');
    if (await _blockedByDocker(item, service) case final blocked?) return blocked;
    return _fixLastRun(await _up(project, service, rebuild: true));
  }

  @override
  Future<ItemResult> stop(ItemRef item) async {
    // 띄운 항목은 프로젝트를 목록에서 뺐어도 멈출 수 있게 프로젝트를 찾지 않는다
    final service = _launched[item] ?? _service(await _project(item.projectId, checkConfig: false), item.serviceId);
    if (service is RemoteService) return ItemResult(item: item, outcome: ItemOutcome.ok);
    return _down(item.projectId, service);
  }

  @override
  Future<RunSummary?> lastRun(String projectId) async {
    await projects().getProject(projectId); // 없으면 ProjectNotFoundException
    return store.lastRun(projectId);
  }

  // ---- 띄우기 ----

  Future<ItemResult> _up(Project project, ServiceConfig service, {bool rebuild = false}) {
    final item = _ref(project, service);
    if (_ups[item] case final up?) return up;
    late final Future<ItemResult> up;
    up = _upOnce(project, service, item, rebuild: rebuild).whenComplete(() {
      if (identical(_ups[item], up)) _ups.remove(item);
    });
    if (service is! RemoteService) {
      _inFlight.add(up);
      unawaited(up.whenComplete(() => _inFlight.remove(up)));
    }
    return _ups[item] = up;
  }

  Future<ItemResult> _upOnce(Project project, ServiceConfig service, ItemRef item, {bool rebuild = false}) async {
    final state = stateOf(item);
    // 원격 항목(connected)은 그사이 끊겼을 수 있으니 매번 다시 확인한다.
    // 밖에서 켠 Docker 는 그사이 꺼졌을 수 있으니 다시 확인한다.
    if (state == ItemState.ready && !rebuild && !_outsideCompose.contains(item)) return ItemResult(item: item, outcome: ItemOutcome.ok);
    if (_stopping.contains(item)) {
      return ItemResult(item: item, outcome: ItemOutcome.failed, reason: '멈추는 중이에요. 다 멈춘 뒤 다시 시작해 주세요.');
    }
    // 띄운 뒤에 알면 부작용(DB 마이그레이션 등)만 남기고 멈추게 되니 먼저 확인한다.
    if (service.ready case LogReady(:final pattern)) {
      try {
        RegExp(pattern);
      } on FormatException {
        return _fail(item, '준비 조건의 정규식이 잘못됐어요: $pattern');
      }
    }
    if (service is! RemoteService) _launched[item] = service;

    final cancel = Completer<void>();
    _starting[item] = cancel; // 첫 await 전에 걸어야 동시에 두 번 들어온 시작을 막는다
    try {
      return await switch (service) {
        RemoteService() => _upRemote(project, service, item),
        ComposeService() => _upCompose(project, service, item, cancel, rebuild: rebuild),
        ProcessService() => _upProcess(project, service, item, cancel),
      };
    } on ImageBuildException catch (e) {
      // 실패 안내 카드(D, #180)가 빌드 로그 오류 줄과 [다시 빌드하고 시작]을 보이게 원인을 붙인다(기획서 §8).
      if (cancel.isCompleted) return _cancelled(item);
      return _fail(item, e.message, cause: ImageBuildFailed(evidence: e.errorLines));
    } on ImagePullException catch (e) {
      if (cancel.isCompleted) return _cancelled(item);
      return _fail(item, e.message, cause: const ImagePullFailed());
    } catch (e) {
      if (cancel.isCompleted) return _cancelled(item);
      // Docker 항목이 포트 때문에 못 떴으면 글이 아니라 포트 충돌로 알린다. 그래야 포트 주인 항목으로 이동·중지하는 버튼이 뜬다.
      // 이 항목 자신의 컨테이너는 주인으로 치지 않는다(`except`). 포트 주인을 모르면 아래의 이유 문장으로 간다.
      if (service is ComposeService) {
        if (await _busyPort(service.ports, except: item) case final busy? when busy.cause.owner != null) {
          return _fail(item, busy.reason, cause: busy.cause);
        }
      }
      return _fail(item, switch (e) {
        PopolingException(:final message) => message,
        ProcessException(:final message) => '시작하지 못했어요: $message',
        _ => '시작하지 못했어요: $e',
      });
    } finally {
      if (identical(_starting[item], cancel)) _starting.remove(item);
    }
  }

  Future<ItemResult> _upRemote(Project project, RemoteService service, ItemRef item) async {
    String? reason;
    try {
      final status = await launcher().start(project.id, service);
      if (status is RemoteStatus && status.connected) {
        _set(item, ItemState.connected);
        return ItemResult(item: item, outcome: ItemOutcome.ok);
      }
      reason = status is RemoteStatus ? status.probe.failureReason : null;
    } on PopolingException catch (e) {
      reason = e.message;
    }
    reason = '연결할 수 없어요${reason == null ? '' : ': $reason'}.';
    _set(item, ItemState.disconnected, reason: reason);
    return ItemResult(item: item, outcome: ItemOutcome.failed, reason: reason);
  }

  Future<ItemResult> _upCompose(Project project, ComposeService service, ItemRef item, Completer<void> cancel, {bool rebuild = false}) async {
    final readiness = _readiness; // 띄우기 전에 꺼내야 구현이 없을 때 컨테이너를 남기지 않는다
    // 밖에서 켠 것이 아직 정상이면 카드를 '시작 중'으로 돌리지 않는다. 꺼졌거나 아직 준비 전이면 아래 절차를 탄다.
    if (!rebuild && outsideCompose(item) && await _outsideStillHealthy(project.id, service)) {
      _launched.remove(item);
      return ItemResult(item: item, outcome: ItemOutcome.ok);
    }
    _set(item, ItemState.starting, reason: rebuild ? _building : null);
    final LaunchStatus launched;
    if (rebuild) {
      launched = await launcher().rebuildAndStart(project.id, service);
    } else {
      if (await _needsBuild(project, service) && !cancel.isCompleted) _set(item, ItemState.starting, reason: _building);
      launched = await launcher().start(project.id, service);
    }
    final outside = launched is ComposeStatus ? launched.outside : const <ContainerStatus>[];
    if (cancel.isCompleted) {
      // up 이 멈추기보다 늦게 끝났으면 컨테이너가 떠 있다. 그사이 새로 시작했으면 그 시작의 컨테이너라 두고 간다.
      final halted = stateOf(item) == ItemState.stopped || stateOf(item) == ItemState.stopping;
      if (halted && !_starting.containsKey(item)) await launcher().stop(project.id, service);
      return _cancelled(item);
    }

    _set(item, ItemState.running);
    if (outside.isEmpty) await _markCoStarted(project, service);
    // 밖에서 켠 것의 준비 로그는 이미 지나갔을 수 있어, 로그 조건은 떠 있으면 준비됐다고 본다.
    final r = outside.isNotEmpty && service.ready is LogReady
        ? const ReadyResult.ready()
        : await readiness.wait(
            service.ready,
            lines: service.ready is LogReady ? launcher().logs(project.id, service) : null,
            composeHealthy: () => _composeHealthy(project.id, service),
            cancelled: cancel.future,
          );
    if (cancel.isCompleted) return _cancelled(item);
    if (!r.ok) return _fail(item, r.reason!, cause: r.timedOut ? ReadyTimeout(service.ready.timeout) : const CommandFailed());
    if (outside.isNotEmpty) {
      _markOutsideCompose(item, outside);
    } else {
      _set(item, ItemState.ready);
    }
    return ItemResult(item: item, outcome: ItemOutcome.ok);
  }

  Future<bool> _composeHealthy(String projectId, ComposeService service) async {
    final status = await launcher().status(projectId, service);
    return status is ComposeStatus && (status.healthy || status.outsideHealthy);
  }

  Future<bool> _outsideStillHealthy(String projectId, ComposeService service) async {
    final status = await launcher().status(projectId, service);
    return status is ComposeStatus && status.outsideHealthy;
  }

  static const _building = '이미지 만드는 중 · 처음엔 몇 분 걸릴 수 있어요';

  /// 확인하지 못하면(Docker 응답 없음 등) 문구 없이 그냥 켠다. 켜다 실패하면 그때 알린다.
  Future<bool> _needsBuild(Project project, ComposeService service) async {
    try {
      return await launcher().needsBuild(project.id, service);
    } on Exception {
      return false;
    }
  }

  /// `depends_on` 으로 함께 켜진 같은 compose 파일의 항목을 `실행 중`으로 보이고 준비 확인을 건다. 포폴링에서 끌 수 있다.
  Future<void> _markCoStarted(Project project, ComposeService started) async {
    for (final s in _services(project).whereType<ComposeService>()) {
      final item = _ref(project, s);
      if (s.id == started.id || s.file != started.file || stateOf(item) != ItemState.stopped || _starting.containsKey(item)) continue;
      try {
        if (await launcher().status(project.id, s) case ComposeStatus(running: true) when stateOf(item) == ItemState.stopped) {
          _launched[item] = s;
          unawaited(_waitTracked(item, s, reason: '${started.id} 와 함께 켜졌어요'));
        }
      } on Exception {
        // 확인하지 못하면 지금 상태 그대로 둔다
      }
    }
  }

  Future<ItemResult> _upProcess(Project project, ProcessService service, ItemRef item, Completer<void> cancel) async {
    // 준비 시간을 넘겨 실패했지만 아직 살아 있는 이전 실행은 내가 띄운 것이니 먼저 멈춘다.
    // 포트 확인보다 먼저 해야 내 프로세스가 잡은 포트를 "다른 프로그램"으로 잘못 알리지 않는다.
    if (_running.containsKey(item)) {
      final halted = await _halt(project.id, service, item);
      if (halted.outcome != ItemOutcome.ok) return halted;
      if (cancel.isCompleted) return _cancelled(item);
    }

    final busy = await _busyPort(service.ports);
    if (cancel.isCompleted) return _cancelled(item);
    if (busy != null) return _fail(item, busy.reason, cause: busy.cause);

    final cwd = _inside(project.folderPath, service.cwd);
    if (cwd == null) return _fail(item, '작업 폴더를 찾을 수 없거나 프로젝트 폴더 밖이에요: ${service.cwd}');

    // 포트가 없으면 포트 검사로는 터미널에서 먼저 켠 것을 알 수 없다. 같은 폴더의 같은 명령을 찾는다.
    if (service.ports.isEmpty) {
      final pid = await _findOutside(project, service);
      if (cancel.isCompleted) return _cancelled(item);
      if (pid != null) {
        _markExternal(item, pid);
        // 켜져 있는 건 맞으니 실패로 세지 않는다. 두 개가 뜨지 않게 새로 띄우지만 않는다.
        return ItemResult(item: item, outcome: ItemOutcome.ok, reason: '터미널 등에서 이미 켜져 있어서 새로 띄우지 않았어요.');
      }
    }

    final env = <String, String>{};
    final secrets = <String>[]; // 로그에서 가릴 값은 .env 에서 읽은 것만(env 는 설정 파일 값이라 비밀이 아니다)
    if (service.envFile case final envFile?) {
      final path = _inside(project.folderPath, envFile);
      try {
        if (path == null) throw const FileSystemException();
        final fromFile = readEnvFile(path);
        env.addAll(fromFile);
        secrets.addAll(fromFile.values);
      } on FileSystemException {
        return _fail(item, '.env 파일을 읽을 수 없거나 프로젝트 폴더 밖이에요: $envFile', cause: EnvFileMissing(envFile));
      }
    }
    env.addAll(service.env);

    final readiness = _readiness; // 띄우기 전에 꺼내야 구현이 없을 때 프로세스를 남기지 않는다
    _set(item, ItemState.starting);
    final log = LogTarget(await logs.fileOf(item), secrets: secrets, maxBytes: logs.maxBytes, keep: logs.keep);
    var command = service.command;
    var condition = service.ready;
    _conditions.remove(item);
    String? note;
    if (mobile case final devices? when FlutterDevices.applies(command, cwd)) {
      _set(item, ItemState.starting, reason: '기기 확인 중');
      final targets = await devices.targets(desktop: FlutterDevices.hasDesktop(cwd), web: FlutterDevices.hasWeb(cwd));
      if (cancel.isCompleted) return _cancelled(item);
      if (targets.isEmpty) return _fail(item, '연결된 휴대폰·에뮬레이터 없음 · Android Studio 에서 에뮬레이터 생성 필요');
      final target = FlutterDevices.again(_selected[project.id], targets) ?? targets.first;
      _selected[project.id] = target;
      if (target.off) _set(item, ItemState.starting, reason: '에뮬레이터 켜는 중');
      final id = await devices.ready(target, cancelled: () => cancel.isCompleted);
      if (id == null || cancel.isCompleted) return _cancelled(item);
      command = [...command, '-d', id];
      note = '앱 빌드 중 · 처음엔 몇 분 소요';
      // 바로 `준비 완료`로 두면 아직 앱이 안 떴는데 켜진 것처럼 보인다
      if (condition is NoneReady) condition = const LogReady(pattern: 'Flutter run key commands', timeout: Duration(minutes: 10));
      _conditions[item] = condition;
    }
    final process = await processes.start(command, workingDirectory: cwd, environment: env, log: log);
    if (cancel.isCompleted) {
      await process.stop(service.stopTimeout); // 띄우는 사이에 멈추라고 했다
      return _cancelled(item);
    }
    _running[item] = process;
    unawaited(store.putProcess(ProcessRecord(
        item: item,
        pid: process.pid,
        pgid: process.pgid,
        command: command,
        startedAt: process.startedAt,
        appRunId: store.appRunId,
        jobName: process.jobName)));
    _exitCodes.remove(item);
    final exited = _allExited(process);
    unawaited(exited.then((code) => _onExit(item, process, code))); // 준비 확인보다 먼저 걸어야 실패에 종료 코드가 붙는다

    // 준비 확인이 첫 줄부터 보도록, 출력을 받기 시작하는 지금 바로 구독한다(사이에 await 를 두지 않는다).
    final lines = StreamController<String>.broadcast();
    process.output.listen((l) => lines.add(l.text), onDone: lines.close);
    _lines[item] = lines.stream;
    _exits[item] = exited;
    _lateReady.remove(item);
    final Future<ReadyResult> ready;
    try {
      // 로그 조건은 중계가 끝나면 더 나올 줄이 없다. 남은 자식(빌드 도구 등)까지 기다리면 실패해도 계속 `실행 중`이다
      ready = readiness.wait(condition,
          lines: lines.stream, exited: condition is LogReady ? process.exitCode : exited, cancelled: cancel.future);
    } catch (_) {
      // 준비 조건이 잘못됐으면(정규식 오류 등) 띄운 프로세스를 남기지 않는다.
      _running.remove(item);
      await process.stop(service.stopTimeout);
      unawaited(store.removeProcess(item));
      rethrow;
    }
    _set(item, ItemState.running, reason: note);

    final r = await ready;
    if (cancel.isCompleted) return _cancelled(item);
    if (!r.ok) {
      if (r.timedOut) _watchLateReady(item, condition, lines.stream, exited); // 근거를 읽는 사이 나온 줄도 잡게 먼저 건다
      var code = _exitCodes[item];
      if (code == null && !r.timedOut && condition is LogReady) code = await process.exitCode.timeout(const Duration(seconds: 1), onTimeout: () => -1);
      final evidence = await _evidence(item);
      if (cancel.isCompleted) return _cancelled(item);
      final FailureCause cause = r.timedOut
          ? ReadyTimeout(condition.timeout, evidence: evidence)
          : code == 127 // 명령을 찾지 못하면 중계·Windows 실행기가 127 로 끝낸다
              ? ToolMissing(service.command.first, evidence: evidence)
              : CommandFailed(exitCode: code, evidence: evidence);
      return _fail(item, r.reason!, exitCode: code, cause: cause); // 준비 시간 초과여도 자동 종료하지 않는다(§6)
    }
    _set(item, ItemState.ready);
    return ItemResult(item: item, outcome: ItemOutcome.ok);
  }

  /// 준비 시간을 넘긴 뒤에도 준비 로그를 지켜본다. 지난 출력은 다시 볼 수 없어서 [더 기다리기] 전에 나온 줄을 놓치지 않으려고.
  void _watchLateReady(ItemRef item, ReadyCondition ready, Stream<String> lines, Future<int> exited) {
    if (ready is! LogReady) return; // 포트·HTTP 는 다시 확인하면 된다
    final regex = RegExp(ready.pattern);
    late final StreamSubscription<String> sub;
    sub = lines.listen((l) {
      if (!regex.hasMatch(l)) return;
      if (stateOf(item) != ItemState.ready) _lateReady.add(item); // 다시 시작·종료·멈춤 때 지운다
      sub.cancel();
    });
    unawaited(exited.whenComplete(sub.cancel));
  }

  /// 띄운 명령과 그 자식이 모두 끝났다. 값은 띄운 명령의 종료 코드.
  /// 서버를 띄우고 먼저 끝나는 스크립트도 자식이 남아 있는 동안은 끝난 게 아니다.
  // shortcut: 리더가 끝난 뒤 1초마다 그룹을 확인한다. 그룹이 빈 뒤 1초 안에 같은 번호가 재사용되면 놓친다(PID 한 바퀴가 1초 안에 돌 때만).
  static Future<int> _allExited(RunningProcess process) async {
    final code = await process.exitCode;
    while (await process.groupAlive) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    return code;
  }

  /// 띄운 프로세스가 자식까지 스스로 끝났다. 준비 전 종료는 [_upProcess] 가, 멈추기는 [_halt] 가 상태를 바꾼다.
  void _onExit(ItemRef item, RunningProcess process, int code) {
    if (!identical(_running[item], process)) return;
    _exitCodes[item] = code;
    _running.remove(item);
    _lines.remove(item);
    _exits.remove(item);
    _lateReady.remove(item);
    unawaited(store.removeProcess(item));
    final recovered = _recovered.remove(item);
    final state = stateOf(item);
    if (_stopping.contains(item) || (state != ItemState.ready && state != ItemState.readyTimeout && !recovered)) return;
    if (code == 0) return _set(item, ItemState.stopped);
    final exitCode = code == -1 ? null : code;
    final reason = exitCode == null ? '앱을 다시 켠 뒤 종료됐어요.' : '실행 중에 종료됐어요 (종료 코드 $code).';
    // 근거 로그를 읽는 사이 다시 시작했으면 그 시작의 상태를 덮지 않는다.
    unawaited(_evidence(item).then((evidence) {
      if (stateOf(item) == state && !_running.containsKey(item)) {
        _fail(item, reason, exitCode: exitCode, cause: Crashed(exitCode: exitCode, evidence: evidence));
      }
    }));
  }

  /// 항목이 쓸 포트를 다른 프로그램이 쓰고 있으면 그 이유. 확인할 수 없으면 null(시작은 막지 않는다).
  /// 내가 띄운 다른 항목이 쓰고 있으면 그 항목을 알려 준다(AT-17).
  Future<({String reason, PortBusy cause})?> _busyPort(List<int> servicePorts, {ItemRef? except}) async {
    for (final port in servicePorts) {
      try {
        if (await ports().whoUses(port) case final PortInUse usage) {
          if (await runtime().ownerOf(usage) case final owner? when owner != except) {
            return (reason: '포트 $port 를 $owner 항목이 쓰고 있어요.', cause: PortBusy(usage, owner: owner));
          }
          final PortInUse(:processName, :pid) = usage;
          final who = processName == null ? '' : '($processName${pid == null ? '' : ', PID $pid'})';
          return (reason: '포트 $port 를 다른 프로그램$who이 쓰고 있어요.', cause: PortBusy(usage));
        }
      } on Object catch (e) {
        if (e is! Exception && e is! UnimplementedError) rethrow;
        continue; // shortcut: whoUses 가 아직 없는 OS 에서는 건너뛴다. C 의 진짜 구현이 들어오면 지운다.
      }
    }
    return null;
  }

  // ---- 멈추기 ----

  /// 사용자가 멈췄다. 진행 중인 시작이 있으면 끊고 멈춘다.
  Future<ItemResult> _down(String projectId, ServiceConfig service, {String by = '중지'}) async {
    final item = ItemRef(projectId: projectId, serviceId: service.id);
    _stoppedBy[item] = by;
    _ups.remove(item); // 끊긴 시작을 다음 시작이 같이 기다리지 않게
    _starting.remove(item)?.complete();
    if (_stopping.contains(item)) {
      return ItemResult(item: item, outcome: ItemOutcome.failed, reason: '이미 멈추는 중이에요.');
    }
    final r = await _halt(projectId, service, item);
    if (r.outcome == ItemOutcome.ok) _launched.remove(item); // 다 멈췄으니 더 멈출 게 없다
    return r;
  }

  Future<ItemResult> _halt(String projectId, ServiceConfig service, ItemRef item) async {
    if (externalPid(item) != null) {
      return ItemResult(item: item, outcome: ItemOutcome.skipped, reason: '터미널 등에서 켠 거라 포폴링이 끄지 않았어요. 그 창에서 꺼 주세요.');
    }
    if (outsideCompose(item)) {
      return ItemResult(item: item, outcome: ItemOutcome.skipped, reason: '터미널 등에서 켠 Docker라 포폴링이 끄지 않았어요. 그 터미널에서 꺼 주세요.');
    }
    if (stateOf(item) == ItemState.unknown) {
      return ItemResult(item: item, outcome: ItemOutcome.failed, reason: '포폴링이 띄운 것인지 확인할 수 없어 멈추지 않았어요.');
    }
    if (stateOf(item) == ItemState.stopped && !_running.containsKey(item) && !await _composeLeftUp(projectId, service)) {
      return ItemResult(item: item, outcome: ItemOutcome.ok);
    }
    _stopping.add(item);
    _set(item, ItemState.stopping);
    final process = _running.remove(item);
    _recovered.remove(item);
    _lines.remove(item);
    _exits.remove(item);
    _lateReady.remove(item);
    try {
      var forced = false;
      if (service is ComposeService) {
        await launcher().stop(projectId, service);
      } else if (process != null) {
        forced = (await process.stop((service as ProcessService).stopTimeout)).forced;
        unawaited(store.removeProcess(item));
      }
      _set(item, ItemState.stopped);
      return ItemResult(item: item, outcome: ItemOutcome.ok, forced: forced);
    } catch (e) {
      if (process != null) _running[item] ??= process; // 다시 멈출 수 있게 핸들을 되돌린다
      return _fail(item, e is PopolingException ? e.message : '멈추지 못했어요: $e', state: ItemState.failed);
    } finally {
      _stopping.remove(item);
    }
  }

  /// 상태는 멈춤인데 `popoling-<프로젝트ID>` 컨테이너가 남아 있다(앱을 다시 켜기 전에 띄운 것).
  /// 확인할 수 없으면(Docker 꺼짐 등) 남은 게 없다고 본다.
  Future<bool> _composeLeftUp(String projectId, ServiceConfig service) async {
    if (service is! ComposeService) return false;
    try {
      final status = await launcher().status(projectId, service);
      return status is ComposeStatus && status.containers.isNotEmpty;
    } on Exception {
      return false;
    }
  }

  // ---- 앱 종료 (FR-12) ----

  /// 지금 떠 있거나 시작하는 중인, 내가 멈출 수 있는 항목. 실패했지만 살아 있는 것도 들어 있다.
  Future<List<ItemRef>> stillUp() async {
    await _recovery?.timeout(const Duration(seconds: 3), onTimeout: () {}); // 앱을 켜자마자 닫을 때
    final up = <ItemRef>[];
    for (final MapEntry(key: item, value: service) in [..._launched.entries]) {
      final alive = switch (stateOf(item)) {
        ItemState.starting || ItemState.running || ItemState.ready || ItemState.stopping => true,
        final s when s.isFailure && service is ComposeService =>
          await _composeLeftUp(item.projectId, service).timeout(const Duration(seconds: 3), onTimeout: () => true),
        _ => false,
      };
      if (alive || _running.containsKey(item) || _starting.containsKey(item)) up.add(item);
    }
    return up;
  }

  /// 떠 있는 항목이 있는 프로젝트를 모두 전체 종료하고, 멈추지 못한 항목만 돌려준다.
  /// 시작하다 끊긴 것이 뒤늦게 뜨면 그 정리까지 기다린다. 먼저 앱이 꺼지면 기록 없는 프로세스가 남는다.
  Future<List<ItemResult>> stopEverything() async {
    while (_stopping.isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final failed = <ItemResult>[];
    final up = await stillUp();
    await Future.wait([
      for (final id in {for (final i in up) i.projectId})
        stopAll(id).then(
          (s) => failed.addAll(s.items.where((r) => r.outcome == ItemOutcome.failed && stateOf(r.item) != ItemState.unknown)),
          onError: (Object e) => failed.addAll([
            for (final i in up)
              if (i.projectId == id)
                ItemResult(
                    item: i, outcome: ItemOutcome.failed, reason: e is PopolingException ? e.message : '멈추지 못했어요: $e'),
          ]),
        ),
    ]);
    await Future.wait([..._inFlight]);
    await store.flush(); // 지운 기록이 남으면 다음에 '확인 불가'로 보일 수 있다
    return failed;
  }

  // ---- 도우미 ----

  /// 시작하는 중에 멈췄다. 상태는 멈추기가 정했으니 건드리지 않는다.
  /// 시작하다가 사용자가 멈춘 것은 실패가 아니다.
  ItemResult _cancelled(ItemRef item) =>
      ItemResult(item: item, outcome: ItemOutcome.skipped, reason: '켜는 중에 ${_stoppedBy[item] ?? '중지'}를 눌러서 멈췄어요.', stoppedByUser: true);

  /// 실패로 바꾼다. 상태는 [cause] 를 따르고, 원인이 없으면 명령 오류(시작 실패)로 본다.
  /// 시작이 아닌 실패(멈추지 못함)는 [state] 로 옛 `failed` 를 주고 원인은 두지 않는다.
  ItemResult _fail(ItemRef item, String reason, {int? exitCode, FailureCause? cause, ItemState? state}) {
    final c = state == null ? cause ?? CommandFailed(exitCode: exitCode) : cause;
    _set(item, state ?? c!.state, reason: reason, exitCode: exitCode, cause: c);
    return ItemResult(item: item, outcome: ItemOutcome.failed, reason: reason, exitCode: exitCode, cause: c);
  }

  void _set(ItemRef item, ItemState state, {String? reason, int? exitCode, FailureCause? cause}) {
    _states[item] = state;
    if (state != ItemState.ready) _externalPids.remove(item);
    if (state != ItemState.ready) _outsideCompose.remove(item);
    if (state == ItemState.ready && _launched[item] is ComposeService) _dockerDown.remove(item.projectId);
    if (cause == null) {
      _causes.remove(item);
    } else {
      _causes[item] = cause;
    }
    _events.add(ItemStateChanged(item, state, reason: reason, exitCode: exitCode, cause: cause));
    if (_launched[item] is ComposeService && (state == ItemState.running || state == ItemState.ready)) {
      _composeTimer ??= Timer.periodic(composeCheckInterval, (_) => unawaited(_checkCompose()));
    }
  }

  /// 실패 원인의 근거: 비밀값을 가린 이번 실행 로그에서 첫 오류 줄부터 6줄, 오류 줄이 없으면 마지막 6줄.
  /// 빈 줄과 중계가 남긴 시작·종료 코드 줄은 뺀다. 읽지 못하면 빈 목록.
  Future<List<String>> _evidence(ItemRef item) async {
    try {
      // Node 처럼 오류 문장 뒤에 스택을 길게 찍는 도구가 있어 넉넉히 읽는다.
      final tail = await logs.tail(item, lines: 40);
      // 로그 파일은 실행마다 이어 쓰므로, 지난 실행의 오류가 근거가 되지 않게 마지막 시작 줄 뒤만 본다.
      final lines = [
        for (final line in tail.skip(tail.lastIndexWhere((l) => l.startsWith('--- 시작 ')) + 1))
          if (exitCodeOf(line) == null && stripLogPrefix(line).trim().isNotEmpty) stripLogPrefix(line),
      ];
      final error = lines.indexWhere(errorLine.hasMatch);
      // 오류 줄이 끝에 가까우면(Python 등) 앞 줄까지 6줄을 채운다.
      final start = max(0, error < 0 ? lines.length - 6 : min(error, lines.length - 6));
      return lines.skip(start).take(6).toList();
    } on Object {
      return const [];
    }
  }

  /// popoling.yaml 을 다시 읽는다. 저장소가 다시 읽기를 못 하면(데모 모드의 가짜) null.
  /// 읽다 실패해도 실행을 막지 않고 null(받기 결과는 Git 탭이 보여 준다).
  Future<Project?> _reload(String projectId) async {
    if (projects() case final ConfigFileSync sync) {
      try {
        return await sync.reloadConfig(projectId);
      } on Exception {
        return null;
      }
    }
    return null;
  }

  /// 멈출 때는 설정이 깨져 있어도 띄운 것을 멈출 수 있게 [checkConfig] 를 끈다.
  Future<Project> _project(String projectId, {bool checkConfig = true}) async {
    final project = await projects().getProject(projectId); // 없으면 ProjectNotFoundException
    if (checkConfig && project.configIssues.isNotEmpty) throw ConfigFormatException(project.configIssues);
    return project;
  }

  static List<ServiceConfig> _services(Project project) => project.config?.services ?? const [];

  static ServiceConfig _service(Project project, String serviceId) => _services(project).firstWhere(
        (s) => s.id == serviceId,
        orElse: () => throw ArgumentError.value(serviceId, 'serviceId', '프로젝트에 없는 항목'),
      );

  static ItemRef _ref(Project project, ServiceConfig service) =>
      ItemRef(projectId: project.id, serviceId: service.id);

  /// 프로젝트 폴더 안의 [relative] 실제 경로. 없거나 폴더 밖(`..`·링크로 빠져나감)이면 null.
  static String? _inside(String folder, String relative) {
    try {
      final root = Directory(folder).resolveSymbolicLinksSync();
      final path = File('$root${Platform.pathSeparator}$relative').resolveSymbolicLinksSync();
      return path == root || path.startsWith('$root${Platform.pathSeparator}') ? path : null;
    } on FileSystemException {
      return null;
    }
  }
}
