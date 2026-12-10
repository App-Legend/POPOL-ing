# Git 브랜치 흐름 그래프 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Git 탭에 브랜치마다 가로줄로 커밋·갈라진 선·합친 지점을 그리는 "브랜치 흐름" 패널을 넣는다(AT-30).

**Architecture:** `GitAdapter.history()`가 `git for-each-ref`·`git log`로 브랜치 끝과 커밋을 읽는다(기존 안전 검사 재사용). `layoutGraph()`라는 순수 함수가 커밋마다 줄·칸을 정하고, `BranchGraph` 위젯이 `CustomPainter`로 그린다. 이름 칸은 고정하고 그래프만 가로 스크롤한다.

**Tech Stack:** Flutter 데스크톱, Dart `dart:io` `Process`, `flutter_test`. 새 패키지 없음.

**Spec:** `docs/superpowers/specs/2026-11-30-git-branch-graph-design.md`

## Global Constraints

- 범위: 최근 30일(`--since=30.days.ago`), 브랜치 최대 10개, 커밋 최대 300개(`--max-count=300`, 큰 저장소에서 그래프가 끝없이 넓어지지 않게).
- 브랜치: `refs/heads/*`와 `refs/remotes/origin/*`(`origin/HEAD` 제외). 같은 이름은 한 줄. 순서는 `main`, `dev`, 그 뒤 최근 커밋 순.
- 저장소를 바꾸는 git 명령 금지. `status`와 같은 검사(`_isProjectRepository`, `_hasLocalConfig(folder, _readCommands)`)를 거친다. 예외를 던지지 않고 못 읽으면 null.
- 새 패키지 금지, `core/` 변경 금지. 코드는 `runner/` 안에만.
- 화면 문구는 간결한 존댓말. 상태를 색만으로 구분하지 않는다(현재 브랜치는 글자 "지금 내 브랜치").
- 색은 `package:popoling_core/ui.dart`의 `C` 토큰만.
- 명령: `cd runner && flutter test`, `cd runner && flutter analyze`, 루트에서 `.github/scripts/check-imports.sh`.

## Review Focus

1. 얕은 복제·30일 밖 부모: 부모가 목록에 없으면 그 선은 그리지 않고 오류 없이 넘어간다 → Task 2 테스트 `없는 부모는 선을 만들지 않는다`.
2. 원격 없음·detached HEAD: 로컬 브랜치만 보이고, `current`는 null이라 "지금 내 브랜치" 표시가 없다 → Task 1 테스트 `원격이 없고 detached 면 current 는 null`.
3. 지워진 브랜치의 커밋(합쳐진 뒤 브랜치를 지운 경우): 버리지 않고 맨 아래 "지워진 브랜치" 줄에 그려 합친 선이 끊기지 않는다 → Task 2 테스트 `어느 브랜치에도 없는 커밋은 지워진 브랜치 줄`.
4. 30일 안 커밋 0개: 패널에 "최근 30일 동안 커밋이 없어요" → Task 3 위젯 테스트.
5. 로컬과 원격 끝이 다를 때: 더 최근 커밋 쪽 끝을 쓴다 → Task 1 테스트 `같은 이름은 최근 끝 하나로 합친다`.

---

### Task 1: `GitAdapter.history()` 데이터 읽기

**Files:**
- Modify: `runner/lib/src/git/git_adapter.dart` (모델은 `GitStatus` 옆에, 메서드는 `status` 아래)
- Test: `runner/test/git_adapter_test.dart` (기존 `setUp`의 `remote.git`/`other`/`mine` 재사용, `group('history', ...)`)

**Interfaces:**
- Produces:
  ```dart
  class GraphCommit {
    const GraphCommit({required this.id, required this.parents, required this.time, required this.subject});
    final String id;            // 전체 해시
    final List<String> parents; // 첫 부모가 [0]
    final DateTime time;        // 커밋 시각(committer date)
    final String subject;
  }
  class BranchHistory {
    const BranchHistory({required this.branches, required this.commits, this.current});
    final List<({String name, String tip})> branches; // 정해진 순서, 최대 10
    final List<GraphCommit> commits;                  // 오래된 것 먼저(부모가 자식보다 앞)
    final String? current;                            // 지금 브랜치 이름, detached 면 null
  }
  Future<BranchHistory?> history(String folder) // 저장소가 아니거나 못 읽으면 null
  ```

- [ ] **Step 1: 실패하는 테스트 작성**

```dart
group('history', () {
  test('브랜치 3개와 합친 지점을 읽는다 (AT-30)', () async {
    git(mine, ['checkout', '-qb', 'dev']);
    commit(mine, 'b.txt', 'dev1');
    git(mine, ['checkout', '-qb', 'feat/login']);
    commit(mine, 'c.txt', 'login1');
    git(mine, ['checkout', '-q', 'dev']);
    git(mine, ['merge', '-q', '--no-ff', '-m', 'merge login', 'feat/login']);
    final h = (await adapter.history(mine))!;
    expect(h.branches.map((b) => b.name), ['main', 'dev', 'feat/login']);
    expect(h.current, 'dev');
    expect(h.commits.last.subject, 'merge login');
    expect(h.commits.last.parents, hasLength(2));
    expect(h.commits.first.subject, '1'); // 오래된 것 먼저
  });
  test('같은 이름은 최근 끝 하나로 합친다', () async {
    teammate('2');
    expect(await adapter.fetch(mine), isTrue); // origin/main 이 main 보다 앞섬
    final h = (await adapter.history(mine))!;
    expect(h.branches.where((b) => b.name == 'main'), hasLength(1));
    expect(h.branches.single.tip, git(mine, ['rev-parse', 'origin/main']));
  });
  test('원격이 없고 detached 면 current 는 null', () async {
    final solo = Directory(at('solo'))..createSync();
    git(solo.path, ['init', '-q', '-b', 'main']);
    commit(solo.path, 'a.txt', 'x');
    git(solo.path, ['checkout', '-q', '--detach']);
    final h = (await adapter.history(solo.path))!;
    expect((h.current, h.branches.map((b) => b.name).toList()), (null, ['main']));
  });
  test('저장소가 아니면 null', () async {
    expect(await adapter.history((Directory(at('plain'))..createSync()).path), isNull);
  });
});
```

- [ ] **Step 2: 실패 확인**

Run: `cd runner && flutter test test/git_adapter_test.dart --plain-name history`
Expected: FAIL (`history` 없음)

- [ ] **Step 3: `history` 구현**

순서: 안전 검사 → `for-each-ref --format=%(refname)%00%(objectname)%00%(committerdate:unix) refs/heads refs/remotes/origin` → `origin/` 떼고 이름별로 최근 끝 하나, `HEAD` 제외 → `main`·`dev` 먼저 나머지 최근순, 10개로 자름 → `symbolic-ref -q --short HEAD`(실패면 current null) → `log --date-order --reverse --since=30.days.ago --max-count=300 -z --format=%H%x1f%P%x1f%ct%x1f%s <tips...>`. `--reverse`는 `--max-count` 뒤에 적용되니 가장 최근 300개가 남는다. 브랜치가 0개면 `BranchHistory(branches: [], commits: [])`. 모든 git 호출은 기존 `_git`을 쓴다.

- [ ] **Step 4: 통과 확인**

Run: `cd runner && flutter test test/git_adapter_test.dart`
Expected: 전부 PASS

- [ ] **Step 5: 커밋**

```bash
git add runner/lib/src/git/git_adapter.dart runner/test/git_adapter_test.dart
git commit -m "feat(runner): Git 브랜치 흐름 데이터 읽기 (#85)"
```

### Task 2: 줄·칸 배정 `layoutGraph`

**Files:**
- Create: `runner/lib/src/screens/branch_graph.dart` (이 Task는 배정 부분만)
- Test: `runner/test/branch_graph_test.dart`

**Interfaces:**
- Consumes: Task 1의 `BranchHistory`, `GraphCommit`
- Produces:
  ```dart
  class GraphLayout {
    final List<String> lanes;                 // 줄 이름. 지워진 브랜치 줄이 있으면 마지막이 '지워진 브랜치'
    final List<({int lane, int column, bool merge, GraphCommit commit})> dots; // column == commits 인덱스
    final List<({int fromLane, int fromColumn, int toLane, int toColumn})> edges; // 부모 → 자식
  }
  GraphLayout layoutGraph(BranchHistory h)
  ```

배정 규칙: `branches` 순서대로 끝에서 첫 부모를 따라가며, 목록에 있고 아직 배정 안 된 커밋을 그 줄(인덱스 = 브랜치 순서)에 넣는다. 남은 커밋은 '지워진 브랜치' 줄 하나에. 칸 = `commits` 인덱스. 선 = 부모마다 하나(부모가 목록에 없으면 없음). `merge` = 부모가 2개 이상.

- [ ] **Step 1: 실패하는 테스트 작성** (테스트 파일 맨 위 도우미: `GraphCommit gc(String id, List<String> parents) => GraphCommit(id: id, parents: parents, time: DateTime(2026, 11, 30), subject: id);` Task 3도 같이 쓴다)

```dart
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
test('어느 브랜치에도 없는 커밋은 지워진 브랜치 줄', () {
  final l = layoutGraph(BranchHistory(
    branches: [(name: 'main', tip: 'm')],
    commits: [gc('a', []), gc('x', ['a']), gc('m', ['a', 'x'])],
  ));
  expect(l.lanes, ['main', '지워진 브랜치']);
  expect(l.dots.firstWhere((d) => d.commit.id == 'x').lane, 1);
});
test('없는 부모는 선을 만들지 않는다', () {
  final l = layoutGraph(BranchHistory(branches: [(name: 'main', tip: 'b')], commits: [gc('b', ['gone'])]));
  expect(l.edges, isEmpty);
});
```

- [ ] **Step 2: 실패 확인** — Run: `cd runner && flutter test test/branch_graph_test.dart` / Expected: FAIL

- [ ] **Step 3: `layoutGraph` 구현**

- [ ] **Step 4: 통과 확인** — 같은 명령 / Expected: PASS

- [ ] **Step 5: 커밋**

```bash
git add runner/lib/src/screens/branch_graph.dart runner/test/branch_graph_test.dart
git commit -m "feat(runner): 브랜치 그래프 줄·칸 배정 (#85)"
```

### Task 3: `BranchGraph` 위젯과 Git 탭 패널

**Files:**
- Modify: `runner/lib/src/screens/branch_graph.dart` (위젯·painter 추가)
- Modify: `runner/lib/src/screens/git_tab.dart` (`_load`에서 `history`도 읽고, "원격과 비교" 패널 아래 `Panel(title: '브랜치 흐름')`)
- Test: `runner/test/branch_graph_test.dart`, `runner/test/screens_test.dart`(GitTab 그룹이 있으면 거기, 없으면 branch_graph_test)

**Interfaces:**
- Consumes: Task 1 `GitAdapter.history`, Task 2 `layoutGraph`
- Produces: `class BranchGraph extends StatelessWidget { const BranchGraph({super.key, required this.history}); final BranchHistory history; }`

정한 값: 칸 너비 28, 줄 높이 36, 이름 칸 너비 160(고정, 스크롤 밖). 그래프는 `SingleChildScrollView(scrollDirection: Axis.horizontal)` 안의 `CustomPaint`이고, 첫 프레임 뒤 `jumpTo(maxScrollExtent)`로 오른쪽(최근)을 보인다. 합친 지점은 마름모, 커밋은 원. 아래 날짜 줄은 날이 바뀌는 칸에 `M/D`(앞 글자와 4칸 이상 떨어질 때만), 마지막 칸이 오늘이면 `오늘`. 현재 브랜치 줄 이름 옆에 `Tag('지금 내 브랜치')`. 점에 `Tooltip` 대신 painter라서 hover는 넣지 않는다(빌더 재량, 스펙상 선택). 커밋이 0개면 그래프 대신 `최근 30일 동안 커밋이 없어요`(색 `C.muted`).

- [ ] **Step 1: 실패하는 위젯 테스트 작성**

```dart
testWidgets('이름 칸과 지금 내 브랜치를 보여 주고 넓으면 오른쪽 끝부터', (tester) async {
  final commits = [for (var i = 0; i < 60; i++) gc('c$i', i == 0 ? [] : ['c${i - 1}'])];
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(width: 500,
      child: BranchGraph(history: BranchHistory(branches: [(name: 'main', tip: 'c59')], commits: commits, current: 'main'))))));
  await tester.pumpAndSettle();
  expect(find.text('main'), findsOneWidget);
  expect(find.text('지금 내 브랜치'), findsOneWidget);
  final s = tester.widget<SingleChildScrollView>(find.byType(SingleChildScrollView)).controller!;
  expect(s.offset, s.position.maxScrollExtent);
  expect(s.position.maxScrollExtent, greaterThan(0));
});
testWidgets('커밋이 없으면 안내 문구', (tester) async {
  await tester.pumpWidget(const MaterialApp(home: Scaffold(body: BranchGraph(history: BranchHistory(branches: [], commits: [])))));
  expect(find.text('최근 30일 동안 커밋이 없어요'), findsOneWidget);
});
```

- [ ] **Step 2: 실패 확인** — Run: `cd runner && flutter test test/branch_graph_test.dart` / Expected: FAIL

- [ ] **Step 3: `BranchGraph` 구현 후 `GitTab`에 패널 연결** (`history`가 null이면 패널을 그리지 않는다. 저장소가 아니면 이미 위에서 안내함)

- [ ] **Step 4: 통과 확인**

Run: `cd runner && flutter test && flutter analyze` 그리고 루트에서 `.github/scripts/check-imports.sh`
Expected: 테스트 전부 PASS, `No issues found!`, import 검사 통과

- [ ] **Step 5: macOS 실제 앱 확인** — `cd app && flutter run -d macos`, 포폴링 저장소 자체를 등록한 프로젝트의 Git 탭에서 그래프·가로 스크롤·"지금 내 브랜치"가 보이는지 확인(AT-30).

- [ ] **Step 6: 커밋**

```bash
git add runner/lib/src/screens/branch_graph.dart runner/lib/src/screens/git_tab.dart runner/test/
git commit -m "feat(runner): Git 탭 브랜치 흐름 그래프 (#85, AT-30)"
```
