import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:popoling_checks/src/env/env_file.dart';
import 'package:popoling_checks/src/env/tool_finder.dart';
import 'package:popoling_checks/src/screens/env_tab.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';

const _id = 'my-team-project';

class _NoEnvFiles extends EnvFileOps {
  const _NoEnvFiles();
  @override
  Future<List<EnvFileStatus>> statuses(String folder, List<ServiceConfig> services) async => const [];
}

/// 파일을 읽지 않고 정해 둔 도구를 돌려준다(위젯 테스트는 실제 파일 읽기를 기다리지 못해서).
class _FakeFinder extends ToolFinder {
  _FakeFinder(this.tools, {this.fail = false});
  List<FoundTool> tools;
  final bool fail;
  var calls = 0;
  @override
  Future<List<FoundTool>> find(String folder) async {
    calls++;
    if (fail) throw StateError('boom');
    return tools;
  }
}

FoundTool _tool(String cli, {String? version, String evidence = 'package.json 이 있어요'}) =>
    FoundTool(CliRequirement(cli, version: version), evidence);

void main() {
  late FakeProjectRepository projects;
  setUp(() => projects = FakeProjectRepository.withSamples());

  Future<List<Requirement>> requires() async => (await projects.getProject(_id)).config!.requires;

  Future<void> pump(WidgetTester tester, ToolFinder? finder) async {
    tester.view.physicalSize = const Size(1280, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tab = EnvTab(
      projectId: _id,
      projects: projects,
      env: FakeEnvChecker(installed: {'node': '22.3.0', 'java': '17.0.9', 'pnpm': '9.1.0', 'go': '1.22.3'}),
      ports: FakePortProbe(),
      runtime: FakeRuntimeQuery(),
      runner: FakeOrchestrator(projects),
      envFiles: const _NoEnvFiles(),
      toolFinder: finder,
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: tab))));
    await tester.pumpAndSettle();
  }

  testWidgets('찾은 도구를 버전·근거와 함께 보여 준다. 이미 requires 에 있는 도구는 뺀다', (tester) async {
    final finder = _FakeFinder([
      _tool('pnpm', version: '=9', evidence: 'package.json 의 packageManager'),
      _tool('go', evidence: 'go.mod 이 있어요'),
      _tool('node', version: '>=18'), // 샘플 프로젝트에 이미 있다
    ]);
    await pump(tester, finder);

    expect(find.text('프로젝트에서 더 찾은 도구'), findsOneWidget);
    expect(find.text('package.json 의 packageManager'), findsOneWidget);
    expect(find.byKey(const ValueKey('tool-add-pnpm')), findsOneWidget);
    expect(find.byKey(const ValueKey('tool-add-go')), findsOneWidget);
    expect(find.byKey(const ValueKey('tool-add-node')), findsNothing);
    expect(find.text('설치돼 있으면 돼요'), findsWidgets);
  });

  testWidgets('보기만 해서는 popoling.yaml 에 아무것도 쓰지 않는다', (tester) async {
    final before = (await requires()).length;
    await pump(tester, _FakeFinder([_tool('pnpm', version: '=9')]));
    expect((await requires()).length, before);
  });

  testWidgets('[추가]를 누르면 requires 끝에 넣고, 제안 칸에서 빠지고, 버전 확인에 나온다', (tester) async {
    final before = await requires();
    await pump(tester, _FakeFinder([_tool('pnpm', version: '=9'), _tool('go')]));

    await tester.tap(find.byKey(const ValueKey('tool-add-pnpm')));
    await tester.pumpAndSettle();

    final after = await requires();
    expect(after.length, before.length + 1);
    expect(after.last, isA<CliRequirement>().having((r) => r.cli, 'cli', 'pnpm').having((r) => r.version, 'version', '=9'));
    expect(find.byKey(const ValueKey('tool-add-pnpm')), findsNothing);
    expect(find.byKey(const ValueKey('tool-add-go')), findsOneWidget);
    expect(find.text('9.1.0'), findsOneWidget); // 위 버전 확인 표에 점검 결과가 나온다
  });

  testWidgets('[모두 추가]는 남은 도구를 한꺼번에 넣고 칸을 없앤다', (tester) async {
    final before = (await requires()).length;
    await pump(tester, _FakeFinder([_tool('pnpm', version: '=9'), _tool('go', version: '>=1.22')]));

    await tester.tap(find.byKey(const ValueKey('tool-add-all')));
    await tester.pumpAndSettle();

    expect((await requires()).length, before + 2);
    expect(find.text('프로젝트에서 더 찾은 도구'), findsNothing);
  });

  testWidgets('찾는 사이 다른 곳에서 같은 도구가 들어갔으면 두 번 넣지 않는다', (tester) async {
    await pump(tester, _FakeFinder([_tool('pnpm', version: '=9')]));
    final p = await projects.getProject(_id);
    await projects.updateProject(p.copyWith(config: p.config!.copyWith(requires: [...p.config!.requires, const CliRequirement('pnpm')])));
    final before = (await requires()).length;

    await tester.tap(find.byKey(const ValueKey('tool-add-pnpm')));
    await tester.pumpAndSettle();

    expect((await requires()).length, before);
    expect((await requires()).whereType<CliRequirement>().where((r) => r.cli == 'pnpm'), hasLength(1));
  });

  testWidgets('찾기가 실패해도 점검 화면은 그대로 나온다', (tester) async {
    await pump(tester, _FakeFinder(const [], fail: true));
    expect(find.text('버전 확인'), findsOneWidget);
    expect(find.text('프로젝트에서 더 찾은 도구'), findsNothing);
  });

  testWidgets('찾은 게 없거나 찾기 도구가 없으면 칸을 만들지 않는다', (tester) async {
    await pump(tester, _FakeFinder(const []));
    expect(find.text('프로젝트에서 더 찾은 도구'), findsNothing);
    await pump(tester, null);
    expect(find.text('프로젝트에서 더 찾은 도구'), findsNothing);
  });

  testWidgets('[환경 다시 점검]을 누르면 다시 찾는다', (tester) async {
    final finder = _FakeFinder(const []);
    await pump(tester, finder);
    expect(finder.calls, 1);
    finder.tools = [_tool('go')];
    await tester.tap(find.text('환경 다시 점검'));
    await tester.pumpAndSettle();
    expect(finder.calls, 2);
    expect(find.byKey(const ValueKey('tool-add-go')), findsOneWidget);
  });
}
