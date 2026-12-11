import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart' show AiProjectAnalyzer;
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/ui.dart' show RunnerLoader;
import 'package:popoling_project/src/discovery/setup_controller.dart';
import 'package:popoling_project/src/discovery/widgets/structure_panel.dart';

void main() {
  late FakeProjectRepository repo;
  late FakeProjectAnalysisStore store;
  late FakeProjectAnalyzer analyzer;
  late SetupController c;
  late Project p;

  final at38 = ProjectAnalysis(
    stack: const ['Java', 'Spring Boot', 'React', 'MySQL', 'AWS'],
    parts: const [
      ProjectPart(path: 'backend', role: PartRole.backend, stack: ['Java', 'Spring Boot'], evidence: Evidence(path: 'backend/build.gradle')),
      ProjectPart(path: 'frontend', role: PartRole.frontend, stack: ['Node.js', 'React'], evidence: Evidence(path: 'frontend/package.json')),
    ],
    databases: const [FoundThing(name: 'MySQL', evidence: [Evidence(path: 'docker-compose.yml', detail: 'mysql:8')])],
    externals: const [FoundThing(name: 'AWS', evidence: [Evidence(path: 'backend/build.gradle', detail: 'software.amazon.awssdk')])],
    apis: const [
      ApiRoute(method: 'GET', path: '/api/orders', evidence: Evidence(path: 'backend/openapi.yaml')),
      ApiRoute(method: 'GET', path: '/api/users', evidence: Evidence(path: 'backend/openapi.yaml')),
    ],
    sources: const {AnalysisSource.rules},
    analyzedAt: DateTime(2026, 11, 30, 14, 2),
  );

  setUp(() async {
    repo = FakeProjectRepository(existingFolders: ['/p/shop']);
    store = FakeProjectAnalysisStore();
    analyzer = FakeProjectAnalyzer(clock: () => DateTime(2026, 12, 1, 9, 5));
    c = SetupController(analyzer: analyzer, store: store, projects: repo);
    p = await repo.addProject('/p/shop');
  });

  Future<void> pump(WidgetTester t, {AiProjectAnalyzer? ai}) async {
    t.view.physicalSize = const Size(1280, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: StructurePanel(project: p, store: store, controller: c, ai: ai)))));
    await t.pumpAndSettle();
  }

  testWidgets('구성·DB·외부 연결·API 와 근거 파일을 보인다', (t) async {
    await store.save(p.id, at38);
    await pump(t);
    expect(find.text('프로젝트 구조'), findsOneWidget);
    expect(find.textContaining('분석: 11/30 14:02 · 규칙'), findsOneWidget);
    expect(find.textContaining('백엔드 · backend/ · Java, Spring Boot'), findsOneWidget);
    expect(find.textContaining('프론트엔드 · frontend/'), findsOneWidget);
    expect(find.textContaining('근거 docker-compose.yml (mysql:8)'), findsOneWidget);
    expect(find.textContaining('AWS'), findsWidgets);
    expect(find.text('GET /api/orders'), findsOneWidget);
    expect(find.textContaining('API 2개 · 근거 backend/openapi.yaml'), findsOneWidget);
  });

  testWidgets('CI/CD: 워크플로마다 종류·이름·실행 조건·이은 폴더 → 배포 대상·근거 파일', (t) async {
    await store.save(
      p.id,
      ProjectAnalysis(
        parts: at38.parts,
        pipelines: const [
          Pipeline(name: 'CI Front', file: '.github/workflows/ci.yml', kind: PipelineKind.ci, triggers: ['PR 때', 'push 때'], partPaths: ['frontend']),
          Pipeline(
            name: 'CD Backend',
            file: '.github/workflows/cd.yml',
            kind: PipelineKind.deploy,
            triggers: ['수동 실행'],
            partPaths: ['backend'],
            targets: [FoundThing(name: 'AWS EC2 (SSH)')],
          ),
          Pipeline(name: 'Lint', file: '.github/workflows/lint.yml', kind: PipelineKind.ci),
        ],
        analyzedAt: DateTime(2026, 12, 10),
      ),
    );
    await pump(t);
    expect(find.text('CI/CD'), findsOneWidget);
    expect(find.text('CI · CI Front · PR 때·push 때 · frontend · 근거 .github/workflows/ci.yml'), findsOneWidget);
    expect(find.text('배포 · CD Backend · 수동 실행 · backend → AWS EC2 (SSH) · 근거 .github/workflows/cd.yml'), findsOneWidget);
    expect(find.text('CI · Lint · 저장소 전체 · 근거 .github/workflows/lint.yml'), findsOneWidget);
  });

  testWidgets('CI/CD: 워크플로가 없으면(12/10 이전 분석 포함) 줄을 두지 않는다', (t) async {
    await store.save(p.id, at38);
    await pump(t);
    expect(find.text('CI/CD'), findsNothing);
  });

  testWidgets('12/09 AI 로 더 파악하는 동안 버튼 자리에 로딩이 보이고, 끝나면 버튼이 돌아온다', (t) async {
    await store.save(p.id, at38);
    final ai = _SlowAi();
    await pump(t, ai: ai);
    await t.tap(find.text('AI로 더 파악하기'));
    await t.pump();
    expect(find.text('AI가 프로젝트를 읽고 있어요…'), findsOneWidget);
    expect(find.byType(RunnerLoader), findsOneWidget);
    expect(find.text('AI로 더 파악하기'), findsNothing, reason: '그동안 또 눌러 두 번 보내지 않게');
    ai.gate.complete(null);
    await t.pumpAndSettle();
    expect(find.text('AI가 프로젝트를 읽고 있어요…'), findsNothing);
    expect(find.text('AI로 더 파악하기'), findsOneWidget);
    expect(ai.calls, 1);
  });

  testWidgets('#315 설정이 맞지 않아 뺀 항목이 있으면 이름과 이유를 알린다', (t) async {
    await store.save(
      p.id,
      ProjectAnalysis(
        stack: const ['Java'],
        skipped: const [SkippedService(id: 'backend', reason: '서로 기다리는 순환'), SkippedService(id: 'frontend', reason: '서로 기다리는 순환')],
        sources: const {AnalysisSource.rules},
        analyzedAt: DateTime(2026, 12, 9),
      ),
    );
    await pump(t);
    expect(find.text('뺀 항목'), findsOneWidget);
    expect(find.textContaining('자동으로 찾은 항목 중 2개는 설정이 맞지 않아 뺐어요: backend(서로 기다리는 순환), frontend(서로 기다리는 순환)'), findsOneWidget);
  });

  testWidgets('#315 뺀 항목이 없으면 "뺀 항목" 줄이 없다', (t) async {
    await store.save(p.id, at38);
    await pump(t);
    expect(find.text('뺀 항목'), findsNothing);
  });

  testWidgets('API 가 없으면 안내 문구, ai 가 있으면 [AI로 더 파악하기]', (t) async {
    await store.save(p.id, ProjectAnalysis(stack: const ['Node.js'], analyzedAt: DateTime(2026)));
    await pump(t, ai: FakeAiProjectAnalyzer());
    expect(find.text('API 목록은 [AI로 더 파악하기]로 찾을 수 있어요'), findsOneWidget);
    expect(find.text('AI로 더 파악하기'), findsOneWidget);
  });

  testWidgets('분석이 없으면 "아직 분석하지 않았어요" 와 [분석하기]', (t) async {
    await pump(t);
    expect(find.textContaining('아직 분석하지 않았어요'), findsOneWidget);
    expect(find.textContaining('[분석하기]를 누르면'), findsOneWidget, reason: '빈 상태에서 다음 행동을 알려 준다 (#56)');
    await t.tap(find.text('분석하기'));
    await t.pumpAndSettle();
    expect(find.textContaining('분석: 12/1 09:05'), findsOneWidget);
  });

  testWidgets('[다시 분석] 은 다시 분석해 시각을 바꾼다', (t) async {
    await store.save(p.id, at38);
    await pump(t);
    await t.tap(find.text('다시 분석'));
    await t.pumpAndSettle();
    expect(find.textContaining('분석: 12/1 09:05'), findsOneWidget);
  });
}

/// 답이 올 때까지 기다리는 가짜 AI. [gate] 를 끝내면 그 결과로 돌아온다.
class _SlowAi implements AiProjectAnalyzer {
  final gate = Completer<ProjectAnalysis?>();
  var calls = 0;

  @override
  Future<ProjectAnalysis?> analyze(BuildContext context, String folderPath, ProjectAnalysis base) {
    calls++;
    return gate.future;
  }
}
