import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import 'catalog_view.dart';
import 'run_info.dart';

/// 왼쪽 메뉴 "지금 상태": 마지막 실행이 실패한 프로젝트와 오래된 프로젝트. 누르면 그 프로젝트 화면으로 간다.
class StatusList extends StatefulWidget {
  const StatusList({super.key, required this.projects, required this.runs, this.clock = DateTime.now});

  final ProjectRepository projects;
  final RunInfoSource runs;
  final DateTime Function() clock;

  @override
  State<StatusList> createState() => _StatusListState();
}

class _StatusListState extends State<StatusList> {
  List<Project> _projects = const [];
  Map<String, RunInfo> _runs = const {};
  final _subs = <StreamSubscription<Object?>>[];

  /// 눌러서 원인을 본 실패. 프로젝트 ID → 그때의 마지막 실행 시각과 실패 횟수.
  /// 전체 실행이나 항목 하나가 또 실패하면 둘 중 하나가 달라져 다시 `실패`로 보인다(#348). 앱을 끄면 잊는다.
  final _seen = <String, (DateTime?, int)>{};

  static (DateTime?, int) _failureOf(RunInfo run) => (run.lastRunAt, run.failures);

  @override
  void initState() {
    super.initState();
    _subs
      ..add(widget.projects.watchProjects().listen((p) => setState(() => _projects = p), onError: (_) {}))
      ..add(widget.runs.watchRunInfo().listen((r) => setState(() => _runs = r), onError: (_) {}));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.clock();
    final rows = <(Project, String, Color, MascotPose, bool)>[];
    for (final p in _projects) {
      final e = CatalogEntry(p, _runs[p.id] ?? RunInfo.none);
      // 지금 실패한 항목이 있으면 `실패`. 떠 있는 항목이 하나도 없으면 마지막 실행 결과로 본다.
      // 앱을 다시 켜면 항목 상태가 모두 `중지`로 읽혀서, 지금 상태만 보면 지난번 실패가 사라져 보이기 때문이다.
      final failingNow = e.run.states.isNotEmpty && projectSummary(e.run.states).label.startsWith('일부 실패');
      final failing = failingNow || (!e.isRunning && e.run.lastSucceeded == false);
      if (failing) {
        final seen = _seen[p.id] == _failureOf(e.run);
        rows.add(seen
            ? (p, '실패 · 확인함', C.navMuted, MascotPose.fallen, true)
            : (p, '실패 · 눌러서 원인 보기', const Color(0xFFFF8A80), MascotPose.fallen, false));
      } else if (e.isStale(now)) {
        rows.add((p, cardStateLabel(e, now), const Color(0xFFE0B36A), MascotPose.sleeping, false));
      }
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(10, 0, 10, 6),
        child: Text('지금 상태', style: TextStyle(fontSize: 12, color: C.navMuted, fontWeight: FontWeight.w600)),
      ),
      for (final (p, label, color, pose, seen) in rows)
        InkWell(
          key: ValueKey('status-${p.id}'),
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            if (label.startsWith('실패')) setState(() => _seen[p.id] = _failureOf(_runs[p.id] ?? RunInfo.none));
            appNavigator(context).pushNamed('/dashboard', arguments: p.id); // 왼쪽 메뉴(화면 밖)에 있다
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            child: Row(spacing: 10, children: [
              Opacity(opacity: seen ? 0.5 : 1, child: Mascot(pose, size: 40, dark: true)),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                  Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: seen ? C.navMuted : Colors.white)),
                  Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: color)),
                ]),
              ),
            ]),
          ),
        ),
    ]);
  }
}
