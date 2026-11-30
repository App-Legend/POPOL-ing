import '../git/git_adapter.dart';

/// 그래프에 그릴 줄·점·선. 칸 번호는 [BranchHistory.commits] 의 인덱스다.
class GraphLayout {
  const GraphLayout({required this.lanes, required this.dots, required this.edges});

  /// 줄 이름. 어느 브랜치에도 없는 커밋이 있으면 마지막 줄이 '지워진 브랜치'.
  final List<String> lanes;
  final List<({int lane, int column, bool merge, GraphCommit commit})> dots;

  /// 부모 → 자식.
  final List<({int fromLane, int fromColumn, int toLane, int toColumn})> edges;
}

const deletedLane = '지워진 브랜치';

/// 브랜치 순서대로 끝에서 첫 부모를 따라가며, 아직 줄이 없는 커밋을 그 브랜치 줄에 넣는다.
GraphLayout layoutGraph(BranchHistory h) {
  final column = {for (final (i, c) in h.commits.indexed) c.id: i};
  final byId = {for (final c in h.commits) c.id: c};
  final lane = <String, int>{};
  final lanes = [for (final b in h.branches) b.name];
  for (final (i, b) in h.branches.indexed) {
    for (var id = b.tip; byId.containsKey(id) && !lane.containsKey(id);) {
      lane[id] = i;
      final parents = byId[id]!.parents;
      if (parents.isEmpty) break;
      id = parents.first;
    }
  }
  if (h.commits.any((c) => !lane.containsKey(c.id))) {
    for (final c in h.commits) {
      lane.putIfAbsent(c.id, () => lanes.length);
    }
    lanes.add(deletedLane);
  }
  return GraphLayout(
    lanes: lanes,
    dots: [for (final c in h.commits) (lane: lane[c.id]!, column: column[c.id]!, merge: c.parents.length > 1, commit: c)],
    edges: [
      for (final c in h.commits)
        for (final p in c.parents)
          if (column[p] case final from?) (fromLane: lane[p]!, fromColumn: from, toLane: lane[c.id]!, toColumn: column[c.id]!),
    ],
  );
}
