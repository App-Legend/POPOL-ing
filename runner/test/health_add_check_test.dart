import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_runner/src/screens/health_section.dart';

const _id = 'my-team-project';

Future<void> _pump(WidgetTester tester, Widget w) async {
  tester.view.physicalSize = const Size(1400, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: w))));
  await tester.pumpAndSettle();
}

void main() {
  late FakeProjectRepository projects;
  setUp(() => projects = FakeProjectRepository.withSamples());

  Future<List<CheckConfig>> checksOf(String id) async => (await projects.getProject(id)).config!.checks;

  Future<void> openAndCheck(WidgetTester tester) async {
    await _pump(tester, HealthSection(projectId: _id, qa: FakeQaRunner(projects), projects: projects));
    await tester.tap(find.text('다시 검사'));
    await tester.pumpAndSettle();
  }

  testWidgets('주소 저장소가 없으면 [검사할 주소 추가]를 숨긴다', (tester) async {
    await _pump(tester, HealthSection(projectId: _id, qa: FakeQaRunner(projects)));
    expect(find.text('검사할 주소 추가'), findsNothing);
  });

  testWidgets('표에 검사 시각 칸이 있다', (tester) async {
    await openAndCheck(tester);
    expect(find.text('검사 시각'), findsOneWidget);
  });

  testWidgets('새 검사를 추가하면 checks 끝에 저장하고 바로 다시 검사한다', (tester) async {
    await openAndCheck(tester);
    await tester.tap(find.text('검사할 주소 추가').first);
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('check-name')), '결제 API');
    await tester.enterText(find.byKey(const ValueKey('check-url')), 'http://localhost:9000/health');
    await tester.enterText(find.byKey(const ValueKey('check-status')), '204');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    final checks = await checksOf(_id);
    expect(checks.last.name, '결제 API');
    expect(checks.last.url, 'http://localhost:9000/health');
    expect(checks.last.expectStatus, 204);
    expect(find.text('결제 API'), findsOneWidget, reason: '저장한 뒤 다시 검사해 표에 나온다');
  });

  testWidgets('주소 칸 아래에 토큰은 \${이름}으로 적으라는 안내가 있고, \${이름} 주소도 저장된다', (tester) async {
    await openAndCheck(tester);
    await tester.tap(find.text('검사할 주소 추가').first);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('check-env-hint')), findsOneWidget);
    expect(find.textContaining('.env'), findsWidgets);

    await tester.enterText(find.byKey(const ValueKey('check-name')), '외부 API');
    await tester.enterText(find.byKey(const ValueKey('check-url')), r'https://api.example.com/health?token=${API_TOKEN}');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    expect((await checksOf(_id)).last.url, r'https://api.example.com/health?token=${API_TOKEN}');
  });

  testWidgets('"설정 필요" 줄에서 열면 그 검사에 포트를 채운다', (tester) async {
    await openAndCheck(tester);
    await tester.tap(find.byKey(const ValueKey('fill-관리자 페이지')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('포트만'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('check-port')), '8081');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    final checks = await checksOf(_id);
    expect(checks, hasLength(3), reason: '새로 더하지 않고 채운다');
    final admin = checks.firstWhere((c) => c.name == '관리자 페이지');
    expect((admin.port, admin.host, admin.url), (8081, null, null));
    expect(find.byKey(const ValueKey('fill-관리자 페이지')), findsNothing, reason: '이제 설정 필요가 아니다');
  });

  testWidgets('잘못 적으면 쉬운 말로 알려 주고 저장하지 않는다', (tester) async {
    await openAndCheck(tester);
    await tester.tap(find.text('검사할 주소 추가').first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(find.text('검사 이름을 적어 주세요.'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('check-name')), 'API 헬스');
    await tester.enterText(find.byKey(const ValueKey('check-url')), 'http://localhost:1/x');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(find.text('같은 이름의 검사가 이미 있어요.'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('check-name')), '새 검사');
    await tester.enterText(find.byKey(const ValueKey('check-url')), 'localhost:8080');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(find.textContaining('http:// 나 https:// 로 시작해야 해요'), findsOneWidget);

    await tester.tap(find.text('포트만'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('check-port')), '70000');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(find.textContaining('포트는 1~65535'), findsOneWidget);

    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(await checksOf(_id), hasLength(3));
  });

  testWidgets('설정 파일에 고칠 곳이 있으면 창을 열지 않고 알려 준다', (tester) async {
    final broken = (await projects.getProject(_id)).copyWith(
      configIssues: const [ConfigIssue(path: 'services', message: '형식이 달라요')],
    );
    final repo = FakeProjectRepository(projects: [broken]);
    await _pump(tester, HealthSection(projectId: _id, qa: FakeQaRunner(repo), projects: repo));
    await tester.tap(find.text('검사할 주소 추가'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('check-name')), findsNothing);
    expect(find.textContaining('popoling.yaml)에 고칠 곳이 있어'), findsOneWidget);
  });
}
