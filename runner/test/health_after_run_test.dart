import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_runner/src/screens/health_section.dart';

const _id = 'my-team-project';

/// 검사 횟수를 세고, [slow] 면 문을 열기 전까지 답하지 않는다.
class _Qa extends FakeQaRunner {
  _Qa(super.projects, {super.clock});

  var count = 0;
  var slow = false;
  var fail = false;
  final gates = <Completer<void>>[];

  @override
  Future<QaRun> runChecks(String projectId, {QaTrigger trigger = QaTrigger.manual}) async {
    count++;
    if (slow) {
      gates.add(Completer());
      await gates.last.future;
    }
    if (fail) throw PopolingException('검사 실패');
    return super.runChecks(projectId, trigger: trigger);
  }
}

void main() {
  late FakeProjectRepository projects;
  late DateTime now;
  late _Qa qa;
  setUp(() {
    projects = FakeProjectRepository.withSamples();
    now = DateTime(2026, 1, 1, 10);
    qa = _Qa(projects, clock: () => now);
  });

  Future<void> show(WidgetTester tester, DateTime? ranAt, {bool settle = true}) async {
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: HealthSection(projectId: _id, qa: qa, projects: projects, changedAt: ranAt)))));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }
  }

  testWidgets('전체 실행 기록이 없으면 알아서 검사하지 않는다', (tester) async {
    await show(tester, null);
    expect(qa.count, 0);
  });

  testWidgets('화면을 켜 둔 채 전체 실행이 끝나면 한 번 검사하고, 다시 그려도 더 하지 않는다', (tester) async {
    await show(tester, null);
    final done = DateTime(2026, 1, 1, 11);
    now = DateTime(2026, 1, 1, 11, 0, 1);
    await show(tester, done);
    await show(tester, done);
    expect(qa.count, 1);
    expect(find.text('API 헬스'), findsOneWidget);
  });

  testWidgets('다른 곳에서 실행하고 들어오면 지난 결과가 실행보다 오래됐을 때만 검사한다', (tester) async {
    await qa.runChecks(_id); // 10시 결과
    qa.count = 0;
    await show(tester, DateTime(2026, 1, 1, 9));
    expect(qa.count, 0, reason: '실행 뒤에 이미 검사했다');

    await tester.pumpWidget(const SizedBox());
    now = DateTime(2026, 1, 1, 11, 0, 1);
    await show(tester, DateTime(2026, 1, 1, 11));
    expect(qa.count, 1);
  });

  testWidgets('검사하는 중에 전체 실행이 끝나면 그 검사 뒤에 한 번 더 한다', (tester) async {
    await show(tester, null);
    qa.slow = true;
    await tester.tap(find.text('다시 검사'));
    await tester.pump();
    await show(tester, DateTime(2026, 1, 1, 11), settle: false);
    expect(qa.count, 1);

    qa.gates[0].complete(); // 실행이 끝나기 전에 시작한 검사
    await show(tester, DateTime(2026, 1, 1, 11), settle: false);
    expect(qa.count, 2);
    now = DateTime(2026, 1, 1, 11, 0, 1);
    qa.gates[1].complete();
    await tester.pumpAndSettle();
    expect(qa.count, 2);
  });

  testWidgets('검사가 실패해도 되풀이하지 않는다', (tester) async {
    qa.fail = true;
    await show(tester, DateTime(2026, 1, 1, 11));
    expect(qa.count, 1);
    expect(find.text('헬스체크를 하지 못했어요'), findsOneWidget);
  });

  testWidgets('이 컴퓨터 밖으로 보내는 검사가 있으면 알아서 검사하지 않는다', (tester) async {
    final p = await projects.getProject(_id);
    for (final remote in const [
      CheckConfig(name: '밖', url: r'https://example.com/?t=${TOKEN}'),
      CheckConfig(name: '밖', url: 'http://localhost.example.com/'),
      CheckConfig(name: '밖', port: 5432, host: 'db.example.com'),
    ]) {
      await projects.updateProject(p.copyWith(config: p.config!.copyWith(checks: [...p.config!.checks, remote])));
      await tester.pumpWidget(const SizedBox());
      await show(tester, DateTime(2026, 1, 1, 11));
      expect(qa.count, 0, reason: remote.url ?? remote.host);
    }
  });

  testWidgets('검사할 것이 없으면 알아서 검사하지 않는다', (tester) async {
    final p = await projects.getProject(_id);
    await projects.updateProject(p.copyWith(config: p.config!.copyWith(checks: [])));
    await show(tester, DateTime(2026, 1, 1, 11));
    expect(qa.count, 0);
  });
}
