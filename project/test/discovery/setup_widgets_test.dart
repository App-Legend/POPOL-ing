import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart' show AiProjectAnalyzer;
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_project/src/discovery/setup_controller.dart';
import 'package:popoling_project/src/discovery/widgets/analysis_headline.dart';
import 'package:popoling_project/src/discovery/widgets/setup_status.dart';

void main() {
  late Directory folder;
  late FakeProjectRepository repo;
  late FakeProjectAnalyzer analyzer;
  late FakeProjectAnalysisStore store;
  late SetupController c;
  late Project p;

  final found = ProjectAnalysis(
    stack: const ['React', 'MySQL'],
    services: const [ProcessService(id: 'web', command: ['npm', 'run', 'dev'], ports: [5173])],
    sources: const {AnalysisSource.rules},
    analyzedAt: DateTime(2026, 11, 30),
  );

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('popoling_widgets');
    repo = FakeProjectRepository(existingFolders: [folder.path]);
    analyzer = FakeProjectAnalyzer(byFolder: {folder.path: found});
    store = FakeProjectAnalysisStore();
    c = SetupController(analyzer: analyzer, store: store, projects: repo);
    p = await repo.addProject(folder.path);
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Future<void> pump(WidgetTester t, {AiProjectAnalyzer? ai, VoidCallback? onEdit, bool showActions = true}) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: SetupStatus(project: p, controller: c, ai: ai, onEdit: onEdit ?? () {}, showActions: showActions)),
    ));
  }

  testWidgets('처음 그리면 분석을 시작하고, 끝나면 "실행 방법 확인 필요" 와 [실행 방법 확인]', (t) async {
    await pump(t);
    expect(find.text('분석 중…'), findsOneWidget);
    await t.pumpAndSettle();
    expect(find.text('실행 방법 확인 필요'), findsOneWidget);
    expect(find.text('React · MySQL'), findsOneWidget);
    expect(find.text('실행 방법 확인'), findsOneWidget);
  });

  testWidgets('12/09 실행 방법을 못 찾아 AI 로 파악하는 동안 로딩이 보이고 끝나면 버튼이 돌아온다', (t) async {
    analyzer.byFolder[folder.path] = ProjectAnalysis(stack: const ['React'], sources: const {AnalysisSource.rules}, analyzedAt: DateTime(2026, 12, 9));
    final gate = Completer<ProjectAnalysis?>();
    await pump(t, ai: _GatedAi(gate));
    await t.pumpAndSettle();
    await t.tap(find.text('AI로 파악하기'));
    await t.pump();
    expect(find.text('AI가 프로젝트를 읽고 있어요…'), findsOneWidget);
    expect(find.text('AI로 파악하기'), findsNothing);
    gate.complete(null);
    await t.pumpAndSettle();
    expect(find.text('AI가 프로젝트를 읽고 있어요…'), findsNothing);
    expect(find.text('AI로 파악하기'), findsOneWidget);
  });

  testWidgets('#315 뺀 항목이 있으면 확인 창에 이름과 이유가 보이고, 없으면 안 보인다', (t) async {
    analyzer.byFolder[folder.path] = ProjectAnalysis(
      stack: const ['React'],
      services: const [ProcessService(id: 'web', command: ['npm', 'run', 'dev'], ports: [5173])],
      skipped: const [SkippedService(id: 'api', reason: '서로 기다리는 순환')],
      sources: const {AnalysisSource.rules},
      analyzedAt: DateTime(2026, 12, 9),
    );
    await pump(t);
    await t.pumpAndSettle();
    await t.tap(find.text('실행 방법 확인'));
    await t.pumpAndSettle();
    expect(find.textContaining('자동으로 찾은 항목 중 1개는 설정이 맞지 않아 뺐어요: api(서로 기다리는 순환)'), findsOneWidget);
    expect(find.textContaining('규칙으로 찾았어요'), findsOneWidget);
  });

  testWidgets('#315 실행 항목이 전부 빠져 못 찾음이면 카드에 이유와 [직접 적기] 안내가 보인다', (t) async {
    analyzer.byFolder[folder.path] = ProjectAnalysis(
      stack: const ['React'],
      skipped: const [SkippedService(id: 'web', reason: '이름이 같은 항목이 있음')],
      sources: const {AnalysisSource.rules},
      analyzedAt: DateTime(2026, 12, 9),
    );
    await pump(t);
    await t.pumpAndSettle();
    expect(find.text('실행 방법 못 찾음'), findsOneWidget);
    expect(find.textContaining('web(이름이 같은 항목이 있음). [직접 적기]로 고칠 수 있어요.'), findsOneWidget);
  });

  testWidgets('[실행 방법 확인] → 창에 명령 목록, [취소] 하면 저장 안 됨', (t) async {
    await pump(t);
    await t.pumpAndSettle();
    await t.tap(find.text('실행 방법 확인'));
    await t.pumpAndSettle();
    expect(find.textContaining('명령: npm run dev'), findsOneWidget);
    expect(find.text('규칙으로 찾았어요'), findsOneWidget);
    await t.tap(find.text('취소'));
    await t.pumpAndSettle();
    expect((await repo.getProject(p.id)).config?.services ?? const [], isEmpty);
    expect(find.text('실행 방법 확인 필요'), findsOneWidget);
  });

  testWidgets('[확인하고 저장] 하면 services 와 함께 저장되고 위젯은 사라진다', (t) async {
    await pump(t);
    await t.pumpAndSettle();
    await t.tap(find.text('실행 방법 확인'));
    await t.pumpAndSettle();
    await t.tap(find.text('확인하고 저장'));
    await t.pump();
    // confirm 은 실제 폴더를 확인하므로 진짜 시간으로 기다린다
    for (var i = 0; i < 10 && find.text('실행 방법 확인 필요').evaluate().isNotEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
    }
    expect((await repo.getProject(p.id)).config!.services.single.id, 'web');
    expect(find.text('실행 방법 확인 필요'), findsNothing);
  });

  testWidgets('못 찾으면 "실행 방법 못 찾음", ai 가 없으면 [AI로 파악하기] 를 숨기고 [직접 적기] 는 onEdit', (t) async {
    analyzer.byFolder.clear();
    var edited = false;
    await pump(t, onEdit: () => edited = true);
    await t.pumpAndSettle();
    expect(find.text('실행 방법 못 찾음'), findsOneWidget);
    expect(find.text('AI로 파악하기'), findsNothing);
    await t.tap(find.text('직접 적기'));
    expect(edited, isTrue);
  });

  testWidgets('못 찾은 폴더에 index.html 이 있으면 브라우저로 열 수 있다고 알린다 (#217)', (t) async {
    analyzer.byFolder.clear();
    File('${folder.path}/index.html').writeAsStringSync('<p>hi</p>');
    await pump(t);
    await t.pumpAndSettle();
    expect(find.textContaining('브라우저로 바로 열기'), findsOneWidget);
  });

  testWidgets('못 찾은 뒤 코드를 넣으면 [다시 분석]으로 실행 방법을 찾는다 (#217)', (t) async {
    analyzer.byFolder.clear(); // 빈 폴더로 등록해 '실행 방법 못 찾음' 이 저장된다
    await pump(t);
    await t.pumpAndSettle();
    expect(find.text('실행 방법 못 찾음'), findsOneWidget);
    expect(find.text('다시 분석'), findsOneWidget);

    analyzer.byFolder[folder.path] = found; // 그 뒤 코드를 넣었다
    await t.tap(find.text('다시 분석'));
    await t.pumpAndSettle();
    expect(find.text('실행 방법 확인 필요'), findsOneWidget);
    expect(find.text('실행 방법 못 찾음'), findsNothing);
    expect(find.text('실행 방법 확인'), findsOneWidget);
  });

  testWidgets('처음부터 코드가 있던 폴더는 "나중에 코드를 넣었다면" 안내를 하지 않는다 (#240 리뷰)', (t) async {
    analyzer.byFolder[folder.path] = ProjectAnalysis(
      parts: const [ProjectPart(path: '.', role: PartRole.frontend, stack: ['React'], evidence: Evidence(path: 'package.json'))],
      services: const [],
      sources: const {AnalysisSource.rules},
      analyzedAt: DateTime(2026, 11, 30),
    ); // 코드는 있지만 실행 방법은 못 찾는 폴터
    await pump(t);
    await t.pumpAndSettle();
    expect(find.text('실행 방법 못 찾음'), findsOneWidget);
    expect(find.textContaining('나중에 코드를 넣었다면'), findsNothing);
    expect(find.textContaining('[다시 분석]으로 코드를 다시 살펴봐요'), findsOneWidget);
    expect(find.text('다시 분석'), findsOneWidget);
  });

  testWidgets('[AI로 파악하기] 에서 null(보내기 취소) 이면 그대로, 결과가 오면 확인 필요로', (t) async {
    analyzer.byFolder.clear();
    final ai = FakeAiProjectAnalyzer();
    await pump(t, ai: ai);
    await t.pumpAndSettle();
    await t.tap(find.text('AI로 파악하기'));
    await t.pumpAndSettle();
    expect(find.text('실행 방법 못 찾음'), findsOneWidget);
    ai.result = found;
    await t.tap(find.text('AI로 파악하기'));
    await t.pumpAndSettle();
    expect(find.text('실행 방법 확인 필요'), findsOneWidget);
  });

  testWidgets('카드 모드(showActions: false)에서는 버튼이 없고 상태와 기술 스택만 보인다', (t) async {
    analyzer.byFolder.clear();
    await pump(t, ai: FakeAiProjectAnalyzer(), showActions: false);
    await t.pumpAndSettle();
    expect(find.text('실행 방법 못 찾음'), findsOneWidget);
    expect(find.text('다시 분석'), findsNothing);
    expect(find.text('AI로 파악하기'), findsNothing);
    expect(find.text('직접 적기'), findsNothing);
    expect(find.textContaining('프로젝트 화면에서 다시 찾거나'), findsOneWidget);
  });

  testWidgets('카드 모드에서도 실행 방법 확인은 그대로 누를 수 있다', (t) async {
    await pump(t, showActions: false);
    await t.pumpAndSettle();
    expect(find.text('실행 방법 확인 필요'), findsOneWidget);
    expect(find.text('실행 방법 확인'), findsOneWidget, reason: '남이 만든 설정은 실행 전에 확인받아야 한다');
    await t.tap(find.text('실행 방법 확인'));
    await t.pumpAndSettle();
    expect(find.textContaining('명령: npm run dev'), findsOneWidget);
  });

  testWidgets('AnalysisHeadline 은 카테고리 뱃지와 API 개수를 보이고(스택은 빼고) 저장소가 바뀌면 갱신', (t) async {
    await t.pumpWidget(MaterialApp(home: Scaffold(body: AnalysisHeadline(project: p, store: store))));
    await t.pumpAndSettle();
    expect(find.byType(Text), findsNothing);
    await store.save(
        p.id,
        ProjectAnalysis(
          stack: const ['React'],
          platforms: const ['웹'],
          apis: const [ApiRoute(method: 'GET', path: '/a', evidence: Evidence(path: 'a.js'))],
          analyzedAt: DateTime(2026),
        ));
    await t.pumpAndSettle();
    expect(find.text('웹'), findsOneWidget);
    expect(find.text('API 1개'), findsOneWidget);
    expect(find.text('React'), findsNothing, reason: '스택은 머리 뱃지에 이미 있다');
  });
}

/// 답이 올 때까지 기다리는 가짜 AI.
class _GatedAi implements AiProjectAnalyzer {
  _GatedAi(this.gate);

  final Completer<ProjectAnalysis?> gate;

  @override
  Future<ProjectAnalysis?> analyze(BuildContext context, String folderPath, ProjectAnalysis base) => gate.future;
}
