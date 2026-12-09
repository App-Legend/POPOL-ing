import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_ai/ai.dart' as ai;
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';

/// `app/` 의 Registry 와 같은 규칙(나중에 등록한 것이 이긴다)의 테스트용 구현.
class TestRegistry implements AppRegistry {
  final Map<String, WidgetBuilder> routes = {};
  final Map<Type, Object> _services = {};
  final Map<String, ProjectTab> _tabs = {};

  @override
  void tab(ProjectTab tab) => _tabs[tab.id] = tab;

  @override
  List<ProjectTab> get tabs => _tabs.values.toList()..sort((a, b) => a.order.compareTo(b.order));

  @override
  void route(String path, WidgetBuilder builder) => routes[path] = builder;

  @override
  void provide<T extends Object>(T service) => _services[T] = service;

  @override
  T read<T extends Object>() {
    final service = _services[T];
    if (service == null) {
      throw StateError('$T 구현이 등록되지 않았습니다.'); // app/ 의 Registry 와 같게
    }
    return service as T;
  }
}

Future<void> openAi(WidgetTester tester, TestRegistry app) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildTheme(), routes: app.routes, initialRoute: '/ai'));
  await tester.pumpAndSettle();
}

void main() {
  test('Gemini 연결과 AI 검사 화면(/ai)을 등록한다', () {
    final app = TestRegistry()..provide<LlmClient>(FakeLlmClient());
    ai.register(app);
    expect(app.read<LlmClient>(), isA<ai.GeminiLlmClient>());
    expect(app.routes.keys, contains('/ai'));
    expect(app.routes.keys, contains('/app-settings'));
    expect(app.read<ai.AnalysisHistory>(), isA<ai.AnalysisHistory>());
    expect(app.read<AiProjectAnalyzer>(), isNot(isA<FakeAiProjectAnalyzer>()), reason: 'AI-01 진짜 구현을 등록한다');
  });

  testWidgets('/ai 는 OS 보안 저장소에 둔 키를 읽어 보여 준다', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'gemini_api_key': 'AQ.from-keychain-9876'});
    final repo = FakeProjectRepository.withSamples();
    final app = TestRegistry()
      ..provide<ProjectRepository>(repo)
      ..provide<ProjectScan>(FakeProjectScan(repo));
    ai.register(app);
    await openAi(tester, app);
    expect(find.text('${ai.GeminiLlmClient.defaultModel} · 키 ••••••••9876'), findsOneWidget);
    await tester.tap(find.text('키 바꾸기'));
    await tester.pumpAndSettle();
    expect(find.text('연결 확인'), findsOneWidget, reason: 'Gemini 로 키를 확인할 수 있다');
  });

  testWidgets('/ai 는 register 뒤에 바꿔 끼운 LlmClient 의 모델 이름을 쓴다', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'gemini_api_key': 'AQ.from-keychain-9876'});
    final repo = FakeProjectRepository.withSamples();
    final app = TestRegistry()
      ..provide<ProjectRepository>(repo)
      ..provide<ProjectScan>(FakeProjectScan(repo));
    ai.register(app);
    app.provide<LlmClient>(FakeLlmClient(modelName: 'local-model'));
    await openAi(tester, app);
    expect(find.text('local-model · 키 ••••••••9876'), findsOneWidget);
  });

  testWidgets('/ai 의 AI 검사는 프로젝트 폴더의 README 도 보낼 글에 담는다(확인 창에서 보인다)', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'gemini_api_key': 'AQ.from-keychain-9876'});
    final dir = Directory.systemTemp.createTempSync('popoling_ai_readme_');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on Object {
        // 윈도우에서 읽던 파일이 아직 잡혀 있으면 임시 폴더는 운영체제가 치운다
      }
    });
    File('${dir.path}${Platform.pathSeparator}README.md').writeAsStringSync('# 내 쇼핑몰\nnpm run dev');
    final repo = FakeProjectRepository(projects: [
      Project(id: 'shop', name: 'shop', folderPath: dir.path, registeredAt: DateTime(2026, 12, 1)),
    ]);
    final app = TestRegistry()
      ..provide<ProjectRepository>(repo)
      ..provide<ProjectScan>(FakeProjectScan(repo, reports: {
        'shop': ScanReport(projectId: 'shop', scannedAt: DateTime(2026, 12, 9), filesToSend: const [ScanFile(path: 'server.js', text: 'listen(3000)', reason: ScanFileReason.entry)]),
      }));
    ai.register(app);
    await openAi(tester, app);
    await tester.tap(find.widgetWithText(Btn, 'AI 검사 시작'));
    // 폴더의 README 를 실제로 읽으므로 진짜 시간을 조금씩 흘려 주며 확인 창이 뜰 때까지 기다린다
    // (위젯 테스트의 가짜 시간 안에서는 파일 읽기가 저절로 끝나지 않는다)
    for (var i = 0; i < 40 && find.byKey(const Key('send-preview')).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    final preview = tester.widget<SelectableText>(find.byKey(const Key('send-preview'))).data!;
    expect(preview, contains('[README] README.md'));
    expect(preview, contains('=== README.md ==='));
    expect(preview, contains('2: npm run dev'));
  });
}
