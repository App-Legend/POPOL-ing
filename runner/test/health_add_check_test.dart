import 'dart:async';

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

class _SaveFails extends FakeProjectRepository {
  _SaveFails(Project p) : super(projects: [p]);

  @override
  Future<Project> updateProject(Project project) async => throw PopolingException('저장 실패');
}

/// 문을 열기 전까지 답하지 않는 느린 검사.
class _SlowQa extends FakeQaRunner {
  _SlowQa(super.projects);

  Completer<void>? gate;

  @override
  Future<QaRun> runChecks(String projectId, {QaTrigger trigger = QaTrigger.manual}) async {
    await (gate = Completer<void>()).future;
    return super.runChecks(projectId, trigger: trigger);
  }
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

  testWidgets('주소 저장소가 없으면 [검사 추가]를 숨긴다', (tester) async {
    await _pump(tester, HealthSection(projectId: _id, qa: FakeQaRunner(projects)));
    expect(find.text('검사 추가'), findsNothing);
  });

  testWidgets('표에 검사 시각 칸이 있다', (tester) async {
    await openAndCheck(tester);
    expect(find.text('검사 시각'), findsOneWidget);
  });

  testWidgets('새 검사를 추가하면 checks 끝에 저장하고 바로 다시 검사한다', (tester) async {
    await openAndCheck(tester);
    await tester.tap(find.text('검사 추가'));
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
    await tester.tap(find.text('검사 추가'));
    await tester.pumpAndSettle();

    final hint = tester.widget<Tooltip>(find.byKey(const ValueKey('check-env-hint')));
    expect(hint.message, contains(r'${API_TOKEN}'));
    expect(hint.message, contains('.env'));

    await tester.enterText(find.byKey(const ValueKey('check-name')), '외부 API');
    await tester.enterText(find.byKey(const ValueKey('check-url')), r'https://api.example.com/health?token=${API_TOKEN}');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    expect((await checksOf(_id)).last.url, r'https://api.example.com/health?token=${API_TOKEN}');
  });

  testWidgets('실행 항목을 고르면 채운 값으로 저장하고, 창을 연 사이 다른 곳에서 더한 검사는 남긴다', (tester) async {
    final service = (await projects.getProject(_id)).config!.services.first;
    final suggester = FakeCheckSuggester(suggestions: {
      service.id: const CheckSuggestion(name: '채운 검사', options: [CheckConfig(name: '채운 검사', port: 1234)]),
    });
    await _pump(tester, HealthSection(projectId: _id, qa: FakeQaRunner(projects), projects: projects, suggester: suggester));
    await tester.tap(find.text('검사 추가'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('직접 입력'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('check-service')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(service.id).last);
    await tester.pumpAndSettle();

    final p = await projects.getProject(_id);
    await projects.updateProject(p.copyWith(config: p.config!.copyWith(checks: [...p.config!.checks, const CheckConfig(name: '밖에서 더한 검사', port: 1)])));
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    final names = [for (final c in await checksOf(_id)) c.name];
    expect(names, containsAll(['밖에서 더한 검사', '채운 검사']));
  });

  testWidgets('[검사 추가]의 감지 목록에서 고른 것만 저장한다', (tester) async {
    final services = (await projects.getProject(_id)).config!.services;
    final before = (await checksOf(_id)).length;
    final suggester = FakeCheckSuggester(suggestions: {
      services.first.id: const CheckSuggestion(name: '감지', options: [CheckConfig(name: '감지', port: 4321)]),
    });
    await _pump(tester, HealthSection(projectId: _id, qa: FakeQaRunner(projects), projects: projects, suggester: suggester));
    await tester.tap(find.text('검사 추가'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('감지'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1개 추가'));
    await tester.pumpAndSettle();

    final checks = await checksOf(_id);
    expect(checks.length, before + 1);
    expect(checks.last.toMap(), {'name': '감지', 'port': 4321});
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
    await tester.tap(find.text('검사 추가'));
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
    await tester.tap(find.text('검사 추가'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('check-name')), findsNothing);
    expect(find.textContaining('popoling.yaml)에 고칠 곳이 있어'), findsOneWidget);
  });

  testWidgets('검사하는 동안 "검사 중…"을 보여 주고 끝나면 없앤다(주소를 추가한 뒤 검사할 때도)', (tester) async {
    final qa = _SlowQa(projects);
    await _pump(tester, HealthSection(projectId: _id, qa: qa, projects: projects));
    expect(find.text('검사 중…'), findsNothing);

    await tester.tap(find.text('다시 검사'));
    await tester.pump();
    expect(find.text('검사 중…'), findsOneWidget);
    qa.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('검사 중…'), findsNothing);

    await tester.tap(find.text('검사 추가'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('check-name')), '결제 API');
    await tester.enterText(find.byKey(const ValueKey('check-url')), 'http://localhost:9000/health');
    await tester.tap(find.text('저장'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // 창이 닫히고 저장이 끝날 때까지(돌아가는 표시 때문에 pumpAndSettle 은 안 된다)
    }
    expect(find.text('검사 중…'), findsOneWidget);
    qa.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('검사 중…'), findsNothing);
  });

  group('검사 삭제 (#308)', () {
    Future<void> tapDelete(WidgetTester tester, String name, String answer) async {
      await tester.tap(find.byKey(ValueKey('delete-$name')));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text(answer)));
      await tester.pumpAndSettle();
    }

    testWidgets('확인 창에서 [삭제]하면 그 검사만 설정과 표에서 빠진다', (tester) async {
      await openAndCheck(tester);
      final before = [for (final c in await checksOf(_id)) c.name];
      await tapDelete(tester, 'API 헬스', '삭제');

      expect([for (final c in await checksOf(_id)) c.name], before.where((n) => n != 'API 헬스'));
      expect(find.byKey(const ValueKey('delete-API 헬스')), findsNothing);
      expect(find.byKey(const ValueKey('delete-관리자 페이지')), findsOneWidget);
    });

    testWidgets('[취소]하면 아무것도 지우지 않는다', (tester) async {
      await openAndCheck(tester);
      await tapDelete(tester, 'API 헬스', '취소');

      expect(await checksOf(_id), hasLength(3));
      expect(find.byKey(const ValueKey('delete-API 헬스')), findsOneWidget);
    });

    testWidgets('지운 검사는 화면에 다시 들어와 마지막 검사 기록을 읽어도 안 보인다', (tester) async {
      final qa = FakeQaRunner(projects);
      await qa.runChecks(_id);
      await _pump(tester, HealthSection(projectId: _id, qa: qa, projects: projects));
      await tapDelete(tester, 'API 헬스', '삭제');

      await _pump(tester, const SizedBox());
      await _pump(tester, HealthSection(projectId: _id, qa: qa, projects: projects));
      expect(find.text('API 헬스'), findsNothing);
      expect(find.text('관리자 페이지'), findsOneWidget);
    });

    testWidgets('확인 창을 띄운 사이 다시 검사해도, 다른 곳에서 더한 검사는 지우지 않는다', (tester) async {
      final recheck = ValueNotifier(0);
      await _pump(tester, HealthSection(projectId: _id, qa: FakeQaRunner(projects), projects: projects, recheck: recheck));
      await tester.tap(find.text('다시 검사'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('delete-API 헬스')));
      await tester.pumpAndSettle();

      final project = await projects.getProject(_id);
      await projects.updateProject(project.copyWith(
          config: project.config!.copyWith(checks: [...project.config!.checks, const CheckConfig(name: '새 검사', port: 1234)])));
      recheck.value++;
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('삭제')));
      await tester.pumpAndSettle();

      expect([for (final c in await checksOf(_id)) c.name], contains('새 검사'));
      expect(find.text('API 헬스'), findsNothing);
      expect(find.text('새 검사'), findsOneWidget);
    });

    testWidgets('저장하지 못하면 줄을 남기고 알려 준다', (tester) async {
      final repo = _SaveFails((await projects.getProject(_id)));
      await _pump(tester, HealthSection(projectId: _id, qa: FakeQaRunner(repo), projects: repo));
      await tester.tap(find.text('다시 검사'));
      await tester.pumpAndSettle();
      await tapDelete(tester, 'API 헬스', '삭제');

      expect(find.text('검사를 삭제하지 못했어요'), findsOneWidget);
      expect(find.byKey(const ValueKey('delete-API 헬스')), findsOneWidget);
    });

    testWidgets('다른 프로젝트가 바뀌었다는 알림에는 [AI 요약]에 넘긴 결과가 그대로다', (tester) async {
      final seen = <QaRun>[];
      await _pump(
        tester,
        HealthSection(
          projectId: _id,
          qa: FakeQaRunner(projects),
          projects: projects,
          summary: (_, run) {
            seen.add(run);
            return const SizedBox();
          },
        ),
      );
      await tester.tap(find.text('다시 검사'));
      await tester.pumpAndSettle();
      await tapDelete(tester, 'API 헬스', '삭제');
      final shown = seen.last;

      for (final other in (await projects.listProjects()).where((p) => p.id != _id)) {
        await projects.updateProject(other.copyWith(name: '${other.name} 2'));
      }
      await tester.pumpAndSettle();
      expect(identical(seen.last, shown), isTrue);
    });

    testWidgets('저장소가 없으면 [삭제]를 숨긴다', (tester) async {
      await _pump(tester, HealthSection(projectId: _id, qa: FakeQaRunner(projects)));
      await tester.tap(find.text('다시 검사'));
      await tester.pumpAndSettle();
      expect(find.text('삭제'), findsNothing);
    });
  });
}
