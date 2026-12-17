import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling/ai_slots.dart';
import 'package:popoling/registry.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';

const _id = 'my-team-project';

void main() {
  late FakeProjectRepository projects;
  late FakeLlmClient llm;
  late Registry app;

  setUp(() {
    projects = FakeProjectRepository.withSamples();
    llm = FakeLlmClient();
    app = Registry();
  });


  testWidgets('실패 안내 자리에 원인 분석 패널을 넣는다', (tester) async {
    final runner = FakeOrchestrator(projects, failing: {const ItemRef(projectId: _id, serviceId: 'web')});
    final failure = projectPanels(app).failure!;
    app
      ..provide<ProjectRepository>(projects)
      ..provide<Orchestrator>(runner)
      ..provide<LlmClient>(llm);
    final run = await runner.runAll(_id);
    final item = run.items.firstWhere((r) => r.outcome == ItemOutcome.failed);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: Scaffold(body: Builder(builder: (c) => failure(c, item, run)))));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Btn, '원인 분석'), findsOneWidget);
    // API 키가 없어도 실행기가 준 원인으로 만든 실패 안내 카드(#89)가 먼저 보여야 한다.
    expect(item.cause, isNotNull);
    expect(find.text('이렇게 해 보세요'), findsOneWidget);
    expect(tester.getTopLeft(find.text('이렇게 해 보세요')).dy, lessThan(tester.getTopLeft(find.widgetWithText(Btn, '원인 분석')).dy));
    expect(llm.sent, isEmpty);
  });

  testWidgets('Git 탭의 CI 원인 분석 자리에 패널을 넣는다(AI-05)', (tester) async {
    final ci = FakeGitHubCi.withSamples();
    final pull = ((await ci.pullRequests('/repo')) as CiPulls).pulls.firstWhere((p) => p.state == CiState.failed);
    final slot = projectPanels(app).ciFailure!;
    app
      ..provide<GitHubCi>(ci)
      ..provide<LlmClient>(llm);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: Scaffold(body: Builder(builder: (c) => slot(c, _id, '/repo', pull)))));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Btn, '원인 분석'), findsOneWidget);
    expect(llm.sent, isEmpty);
  });
}
