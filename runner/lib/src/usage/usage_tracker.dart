import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:popoling_core/contracts.dart';

import '../orchestrator/runner_orchestrator.dart';
import '../process/process_launcher.dart';
import 'compose_usage.dart';

/// 항목 하나의 지금 사용량. [cpu] 는 컴퓨터 전체 중 몫(0~1), [memory] 는 바이트.
typedef ItemUsage = ({double cpu, int memory});

/// 여러 항목 사용량의 합.
ItemUsage sumUsage(Iterable<ItemUsage> items) =>
    items.fold((cpu: 0.0, memory: 0), (sum, u) => (cpu: sum.cpu + u.cpu, memory: sum.memory + u.memory));

/// 흐름 그래프의 점 하나: 그때 프로젝트 합계.
typedef UsagePoint = ({DateTime at, double cpu, int memory});

/// 포폴링이 띄운 항목의 CPU·메모리를 2초마다 잰다(FR-21). 프로젝트별 지금 값과 최근 30분 흐름을 갖고 있다.
///
/// 항목이 켜지면(실행기 이벤트) 재기 시작하고, 켜진 항목이 하나도 없으면 멈춘다. 흐름은 메모리에만 둔다.
/// 프로세스 항목은 띄운 묶음(macOS 그룹·Windows Job)만, Compose 항목은 `popoling-<프로젝트ID>` 컨테이너만 잰다.
/// 터미널 등에서 켜 둔 항목([outside])은 그 PID 가 든 그룹을 잰다.
class UsageTracker extends ChangeNotifier {
  UsageTracker({
    required Stream<RunEvent> events,
    required this.processes,
    this.outside = _none,
    this.outsideUsage = _unknown,
    required this.compose,
    required this.readCompose,
    required this.totalMemory,
    int? cores,
    this.interval = const Duration(seconds: 2),
    DateTime Function()? now,
  })  : cores = cores ?? Platform.numberOfProcessors,
        _now = now ?? DateTime.now {
    _events = events.listen((e) {
      if (e is ItemStateChanged) _wake();
    });
  }

  final Iterable<LiveProcess> Function() processes;

  /// 포폴링 밖에서 켜 둔 항목과 그 PID, 그리고 그 PID 그룹을 재는 방법.
  final Iterable<({ItemRef item, int pid})> Function() outside;
  final Future<GroupUsage?> Function(int pid) outsideUsage;
  static Iterable<({ItemRef item, int pid})> _none() => const [];
  static Future<GroupUsage?> _unknown(int pid) async => null;
  final Iterable<({ItemRef item, ComposeService service})> Function() compose;
  final Future<Map<String, ContainerUsage>> Function(String projectId) readCompose;
  final Future<int?> Function() totalMemory;

  /// CPU 몫을 나눌 코어 수.
  final int cores;
  final Duration interval;
  final DateTime Function() _now;

  /// 흐름을 남기는 기간.
  static const keep = Duration(minutes: 30);

  late final StreamSubscription<RunEvent> _events;
  Timer? _timer;
  var _ticking = false;
  var _disposed = false;
  int? _memoryTotal;

  final _items = <String, Map<String, ItemUsage>>{};
  final _history = <String, List<UsagePoint>>{};

  /// 프로세스마다 지난번 누적 CPU 시간과 잰 시각. 다시 시작하면 새 프로세스라 처음부터 잰다.
  /// 키는 띄운 프로세스([RunningProcess]) 또는 밖에서 켠 PID(int).
  final _lastCpu = <Object, (Duration, DateTime)>{};

  final _outside = <ItemRef>{};

  /// 지난번에 잰 [item] 이 터미널 등 포폴링 밖에서 켠 것인지.
  bool isOutside(ItemRef item) => _outside.contains(item);

  /// 이 컴퓨터의 메모리(바이트). 아직 모르면 null.
  int? get memoryTotal => _memoryTotal;

  /// [projectId] 의 항목별 지금 사용량. 켜진 항목이 없으면 비어 있다.
  Map<String, ItemUsage> itemsOf(String projectId) => _items[projectId] ?? const {};

  /// [projectId] 합계의 최근 30분 흐름(오래된 점이 앞).
  List<UsagePoint> historyOf(String projectId) => _history[projectId] ?? const [];

  /// 지금 켜진 항목이 있는 프로젝트들.
  Iterable<String> get projectIds => _items.keys;

  /// 모든 프로젝트를 더한 최근 30분 흐름. 한 번 잴 때 모든 프로젝트가 같은 시각을 쓰니 시각끼리 더한다.
  List<UsagePoint> get totalHistory {
    final byAt = SplayTreeMap<DateTime, UsagePoint>();
    for (final p in _history.values.expand((h) => h)) {
      final o = byAt[p.at];
      byAt[p.at] = o == null ? p : (at: p.at, cpu: o.cpu + p.cpu, memory: o.memory + p.memory);
    }
    return [...byAt.values];
  }

  /// 지금 맨 앞에 보이는 프로젝트를 알려 주는 곳(프로젝트 화면이 넣는다). 사용량 카드가 열 때 물어 그 프로젝트를 맨 위에 둔다.
  String? Function()? viewing;

  void _wake() {
    if (_timer != null) return;
    _timer = Timer.periodic(interval, (_) => tick());
    unawaited(tick());
  }

  /// 한 번 잰다. 앞의 재기가 아직 끝나지 않았으면 건너뛴다.
  Future<void> tick() async {
    if (_ticking || _disposed) return;
    _ticking = true;
    try {
      _memoryTotal ??= await totalMemory();
      final at = _now();
      final items = <String, Map<String, ItemUsage>>{};
      final seen = <Object>{};
      final terminal = <ItemRef>{};
      final measured = [
        for (final live in processes().toList()) (item: live.item, key: live.process as Object, read: live.process.usage),
        for (final o in outside().toList()) (item: o.item, key: o.pid as Object, read: () => outsideUsage(o.pid)),
      ];
      for (final (:item, :key, :read) in measured) {
        final usage = await read();
        // 같은 PID 를 두 항목이 찾았으면 한 번만 센다(합계가 두 배가 되지 않게).
        if (usage == null || seen.contains(key)) continue;
        if (key is int) terminal.add(item);
        seen.add(key);
        final before = _lastCpu[key];
        _lastCpu[key] = (usage.cpu, at);
        final seconds = before == null ? 0 : at.difference(before.$2).inMicroseconds / 1e6;
        // 그룹에서 끝난 자식의 CPU 시간은 macOS 합계에서 빠지니 음수는 0 으로 본다.
        final cpu = seconds <= 0 ? 0.0 : max(0, (usage.cpu - before!.$1).inMicroseconds / 1e6) / (seconds * cores);
        (items[item.projectId] ??= {})[item.serviceId] = (cpu: cpu, memory: usage.memory);
      }
      _lastCpu.removeWhere((key, _) => !seen.contains(key));

      final composeByProject = <String, List<({ItemRef item, ComposeService service})>>{};
      for (final c in compose()) {
        (composeByProject[c.item.projectId] ??= []).add(c);
      }
      for (final MapEntry(key: projectId, value: entries) in composeByProject.entries) {
        final containers = await readCompose(projectId);
        // 서비스를 적지 않은 항목(파일 전체)은 다른 항목이 적은 서비스를 빼고 센다.
        final named = {for (final e in entries) ...e.service.services};
        for (final e in entries) {
          var cpu = 0.0;
          var memory = 0;
          for (final MapEntry(key: name, value: u) in containers.entries) {
            if (e.service.services.isEmpty ? named.contains(name) : !e.service.services.contains(name)) continue;
            // shortcut: Docker 의 % 는 Docker 가상 컴퓨터 코어 기준인데 이 컴퓨터 코어 수로 나눈다. 가상 컴퓨터 코어 수를 읽게 되면 바꾼다.
            cpu += u.cpu / cores;
            memory += u.memory;
          }
          (items[projectId] ??= {})[e.item.serviceId] = (cpu: cpu, memory: memory);
        }
      }

      for (final projectId in {...items.keys, ..._history.keys}) {
        final now = items[projectId] ?? const {};
        final history = _history[projectId] ??= [];
        final sum = sumUsage(now.values);
        final total = (at: at, cpu: sum.cpu, memory: sum.memory);
        // 다 꺼진 프로젝트는 0 점 하나만 찍어 그래프가 0 으로 내려오게 한다.
        if (now.isNotEmpty || (history.isNotEmpty && (history.last.cpu > 0 || history.last.memory > 0))) history.add(total);
        history.removeWhere((p) => at.difference(p.at) > keep);
        if (history.isEmpty) _history.remove(projectId);
      }
      if (_disposed) return;
      _items
        ..clear()
        ..addAll(items);
      _outside
        ..clear()
        ..addAll(terminal);
      if (items.isEmpty) {
        _timer?.cancel();
        _timer = null;
      }
      notifyListeners();
    } finally {
      _ticking = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    unawaited(_events.cancel());
    super.dispose();
  }
}
