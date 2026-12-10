
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';
import 'package:popoling_runner/src/git/git_adapter.dart';
import 'package:popoling_runner/src/screens/git_tab.dart';
import 'package:popoling_runner/src/screens/health_section.dart';

const _id = 'my-team-project';

/// 가짜가 아닌 QaRunner(샘플 라벨이 없어야 한다).
class _RealishQa implements QaRunner {
  _RealishQa(this.inner);
  final QaRunner inner;
  @override
  Future<QaRun> runChecks(String projectId, {QaTrigger trigger = QaTrigger.manual}) => inner.runChecks(projectId, trigger: trigger);
  @override
  Future<List<QaRun>> history(String projectId) => inner.history(projectId);
}

class _BrokenQa implements QaRunner {
  @override
  Future<QaRun> runChecks(String projectId, {QaTrigger trigger = QaTrigger.manual}) async => throw StateError('boom');
  @override
  Future<List<QaRun>> history(String projectId) async => throw StateError('boom');
}

class _Git extends GitAdapter {
  _Git(this.s, {this.incomingCommits = const [], this.incomingPaths = const {}, this.fetched});
  GitStatus? s;
  final List<IncomingCommit> incomingCommits;
  final Set<String> incomingPaths;
  final DateTime? fetched;
  @override
  Future<GitStatus?> status(String folder) async => s;
  @override
  Future<List<IncomingCommit>> incoming(String folder, {int max = 30}) async => incomingCommits;
  @override
  Future<Set<String>> incomingFiles(String folder) async => incomingPaths;
  @override
  Future<DateTime?> fetchedAt(String folder) async => fetched;
  @override
  Future<bool> fetch(String folder) async => false;
}

Future<void> _pump(WidgetTester tester, Widget w) async {
  tester.view.physicalSize = const Size(1280, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: w))));
  await tester.pumpAndSettle();
}

void main() {
  final projects = FakeProjectRepository.withSamples();

  testWidgets('health sample label', (tester) async {
    await _pump(tester, HealthSection(projectId: _id, qa: FakeQaRunner(projects)));
    expect(find.text('샘플 · 진짜 검사 기능이 아직 없어요'), findsOneWidget);
  });

  testWidgets('no sample label for real runner', (tester) async {
    await _pump(tester, HealthSection(projectId: _id, qa: _RealishQa(FakeQaRunner(projects))));
    expect(find.text('샘플 · 진짜 검사 기능이 아직 없어요'), findsNothing);
  });

  testWidgets('health failure row', (tester) async {
    await _pump(tester, HealthSection(projectId: _id, qa: FakeQaRunner(projects, failing: {'API 헬스'})));
    expect(find.text('아직 헬스체크 결과가 없어요.'), findsOneWidget);
    await tester.tap(find.text('다시 검사'));
    await tester.pumpAndSettle();
    expect(find.text('실패 1'), findsOneWidget);
    expect(find.text('API 헬스'), findsOneWidget);
  });

  testWidgets('health summary slot gets the run', (tester) async {
    await _pump(tester, HealthSection(projectId: _id, qa: FakeQaRunner(projects), summary: (_, run) => Text('요약 ${run.results.length}')));
    await tester.tap(find.text('다시 검사'));
    await tester.pumpAndSettle();
    expect(find.textContaining('요약 '), findsOneWidget);
  });

  testWidgets('health error', (tester) async {
    await _pump(tester, HealthSection(projectId: _id, qa: _BrokenQa()));
    await tester.tap(find.text('다시 검사'));
    await tester.pumpAndSettle();
    expect(find.text('헬스체크를 하지 못했어요'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('창으로 돌아오면 Git 탭의 브랜치를 다시 읽는다(#268)', (tester) async {
    final git = _Git(const GitStatus(branch: 'dev', changed: 0));
    await _pump(tester, GitTab(projectId: _id, projects: projects, git: git));
    expect(find.textContaining('test-268', findRichText: true), findsNothing);
    git.s = const GitStatus(branch: 'test-268', changed: 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.textContaining('test-268', findRichText: true), findsWidgets);
  });

  testWidgets('git tab behind', (tester) async {
    await _pump(tester, GitTab(projectId: _id, projects: projects, git: _Git(const GitStatus(branch: 'dev', changed: 2, upstream: 'origin/dev', behind: 3))));
    expect(find.textContaining('3커밋 뒤처짐', findRichText: true), findsOneWidget);
    expect(find.textContaining('커밋 안 한 변경 2개', findRichText: true), findsWidgets, reason: '첫 줄 요약과 변경 칸');
    expect(find.text('dev'), findsOneWidget);
  });

  group('원격과 비교 (목업 6-1)', () {
    final incoming = [
      const IncomingCommit(author: '김하늘', subject: '예약 목록 정렬 추가'),
      const IncomingCommit(author: '이도윤', subject: '로그인 문구 수정'),
      const IncomingCommit(author: '김하늘', subject: '오타 고침'),
    ];

    testWidgets('받을 커밋을 제목 한 줄과 작성자로 보이고 [펼치기]로 모두 본다', (tester) async {
      await _pump(
          tester,
          GitTab(
              projectId: _id,
              projects: projects,
              git: _Git(const GitStatus(branch: 'dev', changed: 0, upstream: 'origin/dev', behind: 3), incomingCommits: incoming)));
      expect(find.textContaining('받을 커밋 3개 · 예약 목록 정렬 추가 외 2개 · 김하늘, 이도윤', findRichText: true), findsOneWidget);
      expect(find.text('로그인 문구 수정  ·  이도윤'), findsNothing);
      await tester.tap(find.text('펼치기'));
      await tester.pumpAndSettle();
      expect(find.text('로그인 문구 수정  ·  이도윤'), findsOneWidget);
      expect(find.text('오타 고침  ·  김하늘'), findsOneWidget);
      await tester.tap(find.text('접기'));
      await tester.pumpAndSettle();
      expect(find.text('로그인 문구 수정  ·  이도윤'), findsNothing);
    });

    testWidgets('뒤처지지 않았으면 받을 커밋 줄이 없다', (tester) async {
      await _pump(tester, GitTab(projectId: _id, projects: projects, git: _Git(const GitStatus(branch: 'dev', changed: 0, upstream: 'origin/dev'))));
      expect(find.textContaining('받을 커밋 ', findRichText: true), findsNothing, reason: '목록 줄은 없고 위 숫자 칸의 이름만 있다');
      expect(find.text('펼치기'), findsNothing);
    });

    testWidgets('커밋 안 한 변경은 파일 이름과 함께 보이고, 받지 않는 이유를 정직하게 적는다', (tester) async {
      await _pump(
          tester,
          GitTab(
              projectId: _id,
              projects: projects,
              git: _Git(const GitStatus(
                  branch: 'dev', changed: 5, upstream: 'origin/dev', behind: 1, files: ['frontend/src/App.tsx', 'backend/.env.example', 'a.txt', 'b.txt', 'c.txt'])),
              pull: () async => const PullResult(outcome: ItemOutcome.ok, message: '')));
      expect(find.textContaining('frontend/src/App.tsx, backend/.env.example, a.txt 외 2개', findRichText: true), findsOneWidget);
      expect(find.text('커밋 안 한 변경 5건'), findsOneWidget, reason: '못 받는 이유가 버튼 왼쪽에 짧게 보인다');
      expect(tester.widgetList<Btn>(find.byType(Btn)).firstWhere((b) => b.label == '최신 코드 받기').onPressed, isNull);
    });

    testWidgets('받을 커밋과 같은 파일을 내가 바꿨으면 겹친다고 알린다', (tester) async {
      await _pump(
          tester,
          GitTab(
              projectId: _id,
              projects: projects,
              git: _Git(const GitStatus(branch: 'dev', changed: 2, upstream: 'origin/dev', behind: 1, files: ['a.txt', 'mine.txt']),
                  incomingCommits: incoming.take(1).toList(), incomingPaths: {'a.txt', 'other.txt'})));
      expect(find.text('받을 커밋과 겹치는 파일: a.txt'), findsOneWidget);
    });

    testWidgets('겹치는 파일이 없으면 겹침 안내가 없다', (tester) async {
      await _pump(
          tester,
          GitTab(
              projectId: _id,
              projects: projects,
              git: _Git(const GitStatus(branch: 'dev', changed: 1, upstream: 'origin/dev', behind: 1, files: ['mine.txt']), incomingPaths: {'other.txt'})));
      expect(find.textContaining('겹쳐요'), findsNothing);
    });

    testWidgets('원격을 마지막으로 확인한 때를 첫 줄에 적는다', (tester) async {
      await _pump(
          tester,
          GitTab(
              projectId: _id,
              projects: projects,
              git: _Git(const GitStatus(branch: 'dev', changed: 0, upstream: 'origin/dev'), fetched: DateTime.now().subtract(const Duration(minutes: 5)))));
      expect(find.text('5분 전'), findsOneWidget);
      expect(find.text('마지막 확인'), findsOneWidget);
    });

    testWidgets('새로고침에서 원격 확인이 실패하면 안내하고, 실패 중 탭을 벗어나도 오류가 없다', (tester) async {
      await _pump(tester, GitTab(projectId: _id, projects: projects, git: _Git(const GitStatus(branch: 'dev', changed: 0, upstream: 'origin/dev'))));
      expect(find.textContaining('원격 확인 실패'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('git-refresh')));
      await tester.pumpAndSettle();
      expect(find.textContaining('원격 확인 실패'), findsOneWidget);
      expect(find.text('인터넷 연결 확인해주세요.'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('git-refresh')));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('작은 창(640×480)에서 원격과 비교 칸의 긴 제목·작성자·파일 이름이 넘치지 않는다', (tester) async {
    tester.view.physicalSize = const Size(640, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final long = 'x' * 80;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: GitTab(
            projectId: _id,
            projects: projects,
            git: _Git(
              GitStatus(branch: 'feature/${'아주-긴-브랜치-이름' * 6}', changed: 9, upstream: 'origin/dev', behind: 12, files: ['frontend/src/$long/App.tsx', 'backend/$long/.env.example', 'a.txt']),
              incomingCommits: [IncomingCommit(author: '아주 긴 이름의 작성자 $long', subject: '아주 긴 커밋 제목 $long')],
              incomingPaths: {'a.txt'},
            ),
            pull: () async => const PullResult(outcome: ItemOutcome.skipped, message: '커밋하지 않은 변경 9개가 있어요.'),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('펼치기'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('fetchedLabel: 방금·분·시간·날짜', () {
    final now = DateTime(2026, 12, 2, 18, 0);
    expect(fetchedLabel(now.subtract(const Duration(seconds: 20)), now), '방금 확인');
    expect(fetchedLabel(now.subtract(const Duration(minutes: 5)), now), '5분 전 확인');
    expect(fetchedLabel(now.subtract(const Duration(hours: 3)), now), '3시간 전 확인');
    expect(fetchedLabel(DateTime(2026, 11, 30, 9), now), '11월 30일 확인');
  });

  testWidgets('git tab pull button shows result and reloads (#84)', (tester) async {
    final g = _Git(const GitStatus(branch: 'dev', changed: 0, upstream: 'origin/dev', behind: 3));
    await _pump(
        tester,
        GitTab(projectId: _id, projects: projects, git: g, pull: () async {
          g.s = const GitStatus(branch: 'dev', changed: 0, upstream: 'origin/dev');
          return const PullResult(outcome: ItemOutcome.ok, message: 'origin/dev에서 새 커밋 3개를 받았어요.');
        }));
    await tester.tap(find.text('최신 코드 받기'));
    await tester.pumpAndSettle();
    expect(find.text('origin/dev에서 새 커밋 3개를 받았어요.'), findsOneWidget);
    expect(find.textContaining('과 동일', findRichText: true), findsOneWidget);
  });

  testWidgets('git tab pull skipped', (tester) async {
    await _pump(
        tester,
        GitTab(
            projectId: _id,
            projects: projects,
            git: _Git(const GitStatus(branch: 'dev', changed: 0, upstream: 'origin/dev', behind: 1)),
            pull: () async => const PullResult(outcome: ItemOutcome.skipped, message: '원격과 갈라져 있어요.')));
    await tester.tap(find.text('최신 코드 받기'));
    await tester.pumpAndSettle();
    expect(find.text('받지 않음 · 원격과 갈라져 있어요.'), findsOneWidget);
  });

  testWidgets('git tab not a repo', (tester) async {
    await _pump(tester, GitTab(projectId: _id, projects: projects, git: _Git(null)));
    expect(find.text('Git 저장소 아님'), findsOneWidget);
  });

  testWidgets('받을 커밋이 없으면 [최신 코드 받기]는 눌리지 않고, [폴더 열기]는 없다', (tester) async {
    await _pump(
        tester,
        GitTab(
            projectId: _id,
            projects: FakeProjectRepository.withSamples(),
            git: _Git(const GitStatus(branch: 'dev', changed: 0, upstream: 'origin/dev')),
            pull: () async => const PullResult(outcome: ItemOutcome.ok, message: '')));
    expect(tester.widgetList<Btn>(find.byType(Btn)).firstWhere((b) => b.label == '최신 코드 받기').onPressed, isNull);
    expect(find.text('폴더 열기'), findsNothing);
  });
}
