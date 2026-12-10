import 'package:popoling_core/ui.dart' show projectSummary;

import '../catalog_view.dart';
import 'field_art.dart';
import 'field_panel.dart';

/// 운동장에 누구를 어디에 세울지. 화면과 떼어 두어 따로 시험한다.
class FieldLineup {
  const FieldLineup({required this.lanes, required this.running, required this.fallen, this.bench, this.benchProjectId, this.waiting, this.waitingCount = 0});

  /// 레인에 선 프로젝트: 넘어짐(실패)이 먼저, 그다음 실행 중. 많아야 [fieldLaneCount] 개이고,
  /// 넘치면 마지막 레인이 "외 n개" 묶음([FieldRunner.crowd])이다.
  final List<FieldRunner> lanes;

  /// 레인에 서지 않는 프로젝트(중지·실행 방법 없음·명령 확인 필요·설정 오류): 이름표 두 줄. 예: `출발 대기 3`, `중지 2 · 방법 없음 1`
  final (String, String)? waiting;

  /// 출발 대기 프로젝트 수. 잔디에 선수를 이만큼(많아야 둘) 세운다.
  final int waitingCount;

  /// 벤치에서 조는 프로젝트(오래됨): 이름과 상태 글자.
  final (String, String)? bench;

  /// 벤치에 앉힌 프로젝트의 ID. 누르면 그 프로젝트를 연다.
  final String? benchProjectId;

  /// 전광판 숫자. "외 n개"로 묶인 프로젝트까지 센다.
  final int running;
  final int fallen;

  /// 전광판 둘째 줄. 예: `3 실행 · 1 실패 · 2 대기`
  String get score => '$running 실행 · $fallen 실패 · $waitingCount 대기';
}

/// 프로젝트 목록으로 운동장 배치를 만든다.
///
/// - 레인에는 넘어진(실패) 프로젝트와 달리는(실행 중) 프로젝트만 세운다. 중지된 것까지 세우면
///   등록만 많아도 레인이 모자라서, 정작 실행 중인 것이 밀려났다.
/// - 실패한 프로젝트는 오래됐어도 레인에 넘어진 채로 둔다(왼쪽 "지금 상태"가 실패를 먼저 보여 주는 것과 같게).
/// - 벤치에는 가장 오래 쉰 프로젝트 하나를 앉히고, 나머지 오래된 프로젝트는 "외 n개"로 알린다.
FieldLineup fieldLineup(List<CatalogEntry> entries, DateTime now) {
  bool failed(CatalogEntry e) => !e.isRunning && e.run.lastSucceeded == false;

  final stale = [for (final e in entries) if (e.isStale(now) && !failed(e)) e]
    ..sort((a, b) => a.run.lastRunAt!.compareTo(b.run.lastRunAt!));
  final all = [for (final e in entries) if (!stale.contains(e)) _runner(e)];
  final active = [
    ...all.where((r) => r.pose == FieldPose.fallen),
    ...all.where((r) => r.pose == FieldPose.run),
  ];
  final lanes = active.length <= fieldLaneCount ? active : [...active.take(fieldLaneCount - 1), _crowd(active.skip(fieldLaneCount - 1))];

  (String, String)? bench;
  if (stale.isNotEmpty) {
    final rest = stale.length - 1;
    bench = (stale.first.project.name, [cardStateLabel(stale.first, now), if (rest > 0) '외 $rest개'].join(' '));
  }
  int count(String status) => all.where((r) => r.status == status).length;
  final idle = [
    for (final (status, short) in [('중지 · 출발선 대기', '중지'), ('실행 방법 없음', '방법 없음'), ('명령 확인 필요', '확인 필요'), ('설정 오류', '설정 오류')])
      if (count(status) > 0) '$short ${count(status)}',
  ];
  final idleCount = all.length - active.length;
  return FieldLineup(
    lanes: lanes,
    bench: bench,
    benchProjectId: stale.firstOrNull?.project.id,
    waiting: idleCount == 0 ? null : ('출발 대기 $idleCount', idle.join(' · ')),
    waitingCount: idleCount,
    running: active.where((l) => l.pose == FieldPose.run).length,
    fallen: active.where((l) => l.pose == FieldPose.fallen).length,
  );
}

/// 마지막 레인에 몰아 세우는 "외 n개" 묶음.
FieldRunner _crowd(Iterable<FieldRunner> rest) {
  final run = rest.where((r) => r.pose == FieldPose.run).length;
  final fallen = rest.length - run;
  return FieldRunner(
    name: '외 ${rest.length}개',
    status: [if (fallen > 0) '실패 $fallen', if (run > 0) '실행 중 $run'].join(' · '),
    pose: run > 0 ? FieldPose.run : FieldPose.fallen,
    crowd: true,
  );
}

FieldRunner _runner(CatalogEntry e) {
  final p = e.project;
  if (p.configIssues.any((i) => !i.isUnconfirmedCommands)) return FieldRunner(name: p.name, status: '설정 오류', pose: FieldPose.empty);
  // 명령을 아직 확인하지 않았으면 실행기가 실행하지 않는다(#34). 이미 떠 있는 것은 그대로 달린다.
  if (p.configIssues.isNotEmpty && !e.isRunning) return FieldRunner(name: p.name, status: '명령 확인 필요', pose: FieldPose.empty);
  if (e.serviceCount == 0 && (p.config?.services.isEmpty ?? true)) {
    return FieldRunner(projectId: p.id, name: p.name, status: '실행 방법 없음', pose: FieldPose.empty);
  }
  // 지금 항목 상태를 알면 프로젝트 화면 머리·카드와 같은 칩 글(`일부 실패 · 3/5`, `실행 중 · 5/5`, `시작 중 · 2/5`)을 쓴다.
  final sum = e.run.states.isEmpty ? null : projectSummary(e.run.states);
  if (sum != null && sum.label.startsWith('일부 실패')) return FieldRunner(projectId: p.id, name: p.name, status: sum.label, pose: FieldPose.fallen);
  if (sum != null && e.isRunning) return FieldRunner(projectId: p.id, name: p.name, status: sum.label, pose: FieldPose.run);
  // 시작 중·종료 중인 항목도 세므로 "준비 완료"라고 하지 않는다.
  if (e.isRunning) return FieldRunner(projectId: p.id, name: p.name, status: '실행 중 · ${e.run.running}/${e.serviceCount}', pose: FieldPose.run);
  if (sum == null && e.run.lastSucceeded == false) return FieldRunner(projectId: p.id, name: p.name, status: '실패 · 원인 보기', pose: FieldPose.fallen);
  return FieldRunner(projectId: p.id, name: p.name, status: '중지 · 출발선 대기', pose: FieldPose.wait);
}
