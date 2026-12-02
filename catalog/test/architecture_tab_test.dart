import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_catalog/src/architecture/architecture_tab.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';

const _config = ProjectConfig(services: [
  ComposeService(id: 'mysql', file: 'docker-compose.yml', services: ['mysql'], ports: [3306]),
  ProcessService(id: 'api', command: ['gradlew', 'bootRun'], cwd: 'backend', ports: [8080], dependsOn: ['mysql']),
  ProcessService(id: 'web', command: ['npm', 'run', 'dev'], cwd: 'frontend', ports: [5173], dependsOn: ['api']),
]);

final _project = Project(id: 'shop', name: 'shop', folderPath: '/p/shop', registeredAt: DateTime(2026, 12, 1), config: _config);

final _analysis = ProjectAnalysis(
  parts: const [
    ProjectPart(path: 'frontend', role: PartRole.frontend, stack: ['React'], evidence: Evidence(path: 'frontend/package.json')),
    ProjectPart(path: 'backend', role: PartRole.backend, stack: ['Spring Boot'], evidence: Evidence(path: 'backend/build.gradle')),
  ],
  databases: const [
    FoundThing(name: 'MySQL', evidence: [Evidence(path: 'docker-compose.yml', detail: 'mysql:8')]),
  ],
  analyzedAt: DateTime(2026, 12, 2, 9, 30),
);

class _Env {
  _Env({ProjectAnalysis? analysis}) {
    projects = FakeProjectRepository(projects: [_project]);
    runner = FakeOrchestrator(projects);
    if (analysis != null) store.saved['shop'] = analysis;
  }

  late final FakeProjectRepository projects;
  late final FakeOrchestrator runner;
  final store = FakeProjectAnalysisStore();
  final opened = <String>[];

  Widget app({bool withOpener = true}) {
    Widget tab = ArchitectureTab(projectId: 'shop', projects: projects, analyses: store, runner: runner);
    if (withOpener) tab = ProjectTabOpener(open: opened.add, child: tab);
    return MaterialApp(theme: buildTheme(), home: Scaffold(body: SingleChildScrollView(child: tab)));
  }
}

Future<void> _pump(WidgetTester t, Widget w) async {
  t.view.physicalSize = const Size(1280, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(w);
  await t.pumpAndSettle();
}

Finder _box(String id) => find.byKey(ValueKey('arch-box-$id'));

void main() {
  testWidgets('AT-43: 프론트엔드 → 백엔드 → DB 순서로 상자 3개, 근거 있는 곳만 화살표', (t) async {
    final env = _Env(analysis: _analysis);
    await _pump(t, env.app());

    final front = t.getTopLeft(_box('part:frontend')).dx;
    final back = t.getTopLeft(_box('part:backend')).dx;
    final db = t.getTopLeft(_box('db:MySQL')).dx;
    expect(front < back && back < db, isTrue);
    expect(find.descendant(of: _box('part:frontend'), matching: find.text('React')), findsOneWidget);
    // web → api, api → mysql (dependsOn)
    expect(find.textContaining('화살표 2개'), findsOneWidget);
  });

  testWidgets('AT-43: 백엔드를 켜면 그 상자 라벨이 바뀐다 (색과 글자 함께)', (t) async {
    final env = _Env(analysis: _analysis);
    await _pump(t, env.app());
    expect(find.descendant(of: _box('part:backend'), matching: find.text('중지')), findsOneWidget);
    expect(find.descendant(of: _box('part:backend'), matching: find.text(':8080')), findsOneWidget);

    await env.runner.start(const ItemRef(projectId: 'shop', serviceId: 'api'));
    await t.pumpAndSettle();

    expect(find.descendant(of: _box('part:backend'), matching: find.text('준비 완료')), findsOneWidget);
    expect(find.descendant(of: _box('part:frontend'), matching: find.text('중지')), findsOneWidget);
  });

  testWidgets('AT-43: 상자를 누르면 근거 파일이 보인다', (t) async {
    final env = _Env(analysis: _analysis);
    await _pump(t, env.app());
    expect(find.text('docker-compose.yml'), findsNothing);

    await t.tap(_box('db:MySQL'));
    await t.pumpAndSettle();

    expect(find.text('docker-compose.yml'), findsOneWidget);
    expect(find.text('mysql:8'), findsOneWidget);
  });

  testWidgets('AT-43: 분석하지 않았으면 안내와 [다시 분석] → 설정 탭', (t) async {
    final env = _Env();
    await _pump(t, env.app());

    expect(find.text('아직 구조를 파악하지 않았어요'), findsOneWidget);
    await t.tap(find.text('다시 분석'));
    expect(env.opened, ['settings']);
  });

  testWidgets('탭을 열 수 없는 곳에서는 [다시 분석] 버튼을 두지 않는다', (t) async {
    final env = _Env();
    await _pump(t, env.app(withOpener: false));
    expect(find.text('아직 구조를 파악하지 않았어요'), findsOneWidget);
    expect(find.text('다시 분석'), findsNothing);
  });

  testWidgets('분석이 새로 저장되면 다시 그린다', (t) async {
    final env = _Env();
    await _pump(t, env.app());
    await env.store.save('shop', _analysis);
    await t.pumpAndSettle();
    expect(_box('part:backend'), findsOneWidget);
  });
}
