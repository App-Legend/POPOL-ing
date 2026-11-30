import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_runner/src/git/git_adapter.dart';
import 'package:popoling_runner/src/screens/branch_graph.dart';

GraphCommit gc(String id, List<String> parents) => GraphCommit(id: id, parents: parents, time: DateTime(2026, 11, 30), subject: id);

void main() {
  group('layoutGraph', () {
    test('합친 커밋은 dev 줄에, 둘째 부모 선은 feat 줄에서 온다', () {
      // a(main) ← b(dev) ← m(dev, 부모 b, c), a ← c(feat)
      final l = layoutGraph(BranchHistory(
        branches: [(name: 'main', tip: 'a'), (name: 'dev', tip: 'm'), (name: 'feat', tip: 'c')],
        commits: [gc('a', []), gc('b', ['a']), gc('c', ['a']), gc('m', ['b', 'c'])],
      ));
      expect(l.lanes, ['main', 'dev', 'feat']);
      expect(l.dots.map((d) => (d.commit.id, d.lane, d.column, d.merge)),
          [('a', 0, 0, false), ('b', 1, 1, false), ('c', 2, 2, false), ('m', 1, 3, true)]);
      expect(l.edges, contains((fromLane: 2, fromColumn: 2, toLane: 1, toColumn: 3)));
      expect(l.edges, contains((fromLane: 0, fromColumn: 0, toLane: 2, toColumn: 2)));
    });

    test('어느 브랜치 줄에도 없는 커밋은 다른 브랜치 줄', () {
      final l = layoutGraph(BranchHistory(
        branches: [(name: 'main', tip: 'm')],
        commits: [gc('a', []), gc('x', ['a']), gc('m', ['a', 'x'])],
      ));
      expect(l.lanes, ['main', '다른 브랜치']);
      expect(l.dots.firstWhere((d) => d.commit.id == 'x').lane, 1);
    });

    test('같은 이름의 끝 두 개는 한 줄을 함께 쓴다', () {
      // a ← o(origin/main), a ← u(main, 올리지 않음)
      final l = layoutGraph(BranchHistory(
        branches: [(name: 'main', tip: 'o'), (name: 'main', tip: 'u')],
        commits: [gc('a', []), gc('o', ['a']), gc('u', ['a'])],
      ));
      expect(l.lanes, ['main']);
      expect(l.dots.map((d) => d.lane).toSet(), {0});
    });

    test('없는 부모는 선을 만들지 않는다', () {
      final l = layoutGraph(BranchHistory(branches: [(name: 'main', tip: 'b')], commits: [gc('b', ['gone'])]));
      expect(l.edges, isEmpty);
    });
  });

  group('BranchGraph', () {
    testWidgets('이름 칸과 지금 내 브랜치를 보여 주고 넓으면 오른쪽 끝부터', (tester) async {
      final commits = [for (var i = 0; i < 60; i++) gc('c$i', i == 0 ? [] : ['c${i - 1}'])];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 500,
            child: BranchGraph(history: BranchHistory(branches: [(name: 'main', tip: 'c59')], commits: commits, current: 'main')),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('main'), findsOneWidget);
      expect(find.text('지금 내 브랜치'), findsOneWidget);
      final s = tester.widget<SingleChildScrollView>(find.byType(SingleChildScrollView)).controller!;
      expect(s.position.maxScrollExtent, greaterThan(0));
      expect(s.offset, s.position.maxScrollExtent);
    });

    testWidgets('커밋이 없으면 안내 문구', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: BranchGraph(history: BranchHistory(branches: [], commits: [])))));
      expect(find.text('최근 30일 동안 커밋이 없어요'), findsOneWidget);
    });
  });
}
