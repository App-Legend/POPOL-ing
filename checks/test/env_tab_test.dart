import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/screens/env_tab.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_checks/src/env/env_file.dart';

const _id = 'my-team-project';

class _BrokenPorts implements PortProbe {
  @override
  Future<PortUsage> whoUses(int port) async => throw StateError('boom');
  @override
  Future<ProbeResult> connect(int port, {String? host, Duration timeout = const Duration(seconds: 1)}) async => throw StateError('boom');
  @override
  Future<PortUsage> endProcess(PortInUse usage, {bool force = false}) async => throw StateError('boom');
}

class _BrokenDiff implements EnvDiff {
  @override
  Future<List<EnvChange>?> sinceLastSuccess(String projectId) async => throw StateError('boom');
}

class _PathChecker implements EnvChecker {
  @override
  Future<List<EnvCheckResult>> check(List<Requirement> requires) async => [
        for (final r in requires)
          EnvCheckResult(requirement: r, status: EnvStatus.passed, foundVersion: '1.0.0', installPath: r is CliRequirement ? '/opt/bin/${r.cli}' : null),
      ];
}

class _BrokenChecker implements EnvChecker {
  @override
  Future<List<EnvCheckResult>> check(List<Requirement> requires) async => throw StateError('boom');
}

/// 파일을 실제로 읽지 않는 .env 확인(위젯 테스트용).
class _NoEnvFiles extends EnvFileOps {
  const _NoEnvFiles();
  @override
  Future<List<EnvFileStatus>> statuses(String folder, List<ServiceConfig> services) async => const [];
}

void main() {
  late FakeProjectRepository projects;
  setUp(() => projects = FakeProjectRepository.withSamples());

  EnvTab tab({EnvChecker? env, PortProbe? ports, RuntimeQuery? runtime, EnvDiff? diff, Orchestrator? runner}) => EnvTab(
        projectId: _id,
        projects: projects,
        env: env ?? FakeEnvChecker(installed: {'node': '22.3.0', 'java': '17.0.9'}),
        ports: ports ?? FakePortProbe(),
        runtime: runtime ?? FakeRuntimeQuery(),
        diff: diff,
        runner: runner ?? FakeOrchestrator(projects),
        envFiles: const _NoEnvFiles(),
      );

  Future<void> pump(WidgetTester tester, Widget w) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: w))));
    await tester.pumpAndSettle();
  }

  testWidgets('all versions ok', (tester) async {
    await pump(tester, tab());
    expect(find.text('3개 모두 맞아요'), findsOneWidget);
    expect(find.text('22.3.0'), findsOneWidget);
  });

  testWidgets('설치 위치 칸', (tester) async {
    await pump(tester, tab(env: _PathChecker()));
    expect(find.text('설치 위치'), findsOneWidget);
    expect(find.text('/opt/bin/node'), findsOneWidget);
  });

  testWidgets('version mismatch shows label and badge', (tester) async {
    final env = FakeEnvChecker(installed: {'node': '18.0.0', 'java': '17.0.9'});
    await pump(tester, tab(env: env));
    expect(find.text('맞지 않음 1'), findsOneWidget);
    expect(find.text('버전이 맞지 않아요'), findsOneWidget);
    final count = await envProblemCount(projectId: _id, projects: projects, env: env, ports: FakePortProbe(), runtime: FakeRuntimeQuery(), envFiles: const _NoEnvFiles()).first;
    expect(count, greaterThanOrEqualTo(1));
  });

  testWidgets('외부 프로그램이 쓰면 이름만 보여 주고 버튼은 없다', (tester) async {
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5173, pid: 99, processName: 'java')])));
    expect(find.text('사용 중 1'), findsOneWidget);
    expect(find.text('java (PID 99)'), findsOneWidget);
    expect(find.textContaining('종료하고'), findsNothing);
    expect(find.textContaining('중지'), findsNothing);
    expect(find.textContaining('이동'), findsNothing);
  });

  testWidgets('외부 프로그램인데 PID 를 모르면 버튼 없이 이름만', (tester) async {
    await pump(tester, tab(ports: FakePortProbe(inUse: [const PortInUse(5173, processName: 'java')])));
    expect(find.textContaining('종료하고'), findsNothing);
  });

  testWidgets('no history', (tester) async {
    await pump(tester, tab(diff: FakeEnvDiff(projects)));
    expect(find.text('아직 성공한 실행 기록이 없어요.'), findsOneWidget);
  });

  testWidgets('diff rows', (tester) async {
    await pump(tester, tab(diff: FakeEnvDiff(projects, changes: {_id: [const EnvChange(name: 'node', before: '20.11.1', after: '22.3.0')]})));
    expect(find.text('1가지'), findsOneWidget);
    expect(find.text('달라진 것 1'), findsOneWidget);
    expect(find.text('20.11.1'), findsOneWidget, reason: '마지막 성공 때 칸');
  });

  testWidgets('버전 표: 결과가 설치 위치 앞, 필요 버전은 읽기 쉬운 말로', (tester) async {
    await pump(tester, tab(env: _PathChecker()));
    final result = tester.getTopLeft(find.text('결과')).dx;
    final path = tester.getTopLeft(find.text('설치 위치')).dx;
    expect(result, lessThan(path));
    expect(find.text('켜짐'), findsOneWidget, reason: 'Docker 필요 조건');
    expect(find.textContaining(' 이상'), findsWidgets, reason: '>=20 → 20 이상');
    expect(find.textContaining('>='), findsNothing);
  });

  testWidgets('맨 위 안내에 점검 시각', (tester) async {
    await pump(tester, tab());
    expect(find.textContaining(RegExp(r'비교했어요 · \d\d:\d\d에 점검')), findsOneWidget);
  });

  testWidgets('[환경 다시 점검]: 점검 중… 글자를 보여 주고, 끝나면 알린다', (tester) async {
    await pump(tester, tab());
    await tester.tap(find.text('환경 다시 점검'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('점검 중…'), findsOneWidget, reason: '빨리 끝나도 잠깐은 보인다');
    expect(find.byType(LinearProgressIndicator), findsNothing, reason: '진행 막대 없이 글자만');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.text('환경 다시 점검'), findsOneWidget);
    expect(find.text('환경을 다시 점검했어요'), findsOneWidget);
  });

  testWidgets('[환경 다시 점검]: requires 가 비어 있으면 실행 항목에서 채우고, 적혀 있으면 그대로 둔다', (tester) async {
    final p = await projects.getProject(_id);
    final written = p.config!.requires;
    await pump(tester, tab());
    await tester.tap(find.text('환경 다시 점검'));
    await tester.pump(const Duration(seconds: 1));
    expect((await projects.getProject(_id)).config!.requires.map((r) => r.toMap()), written.map((r) => r.toMap()), reason: '적혀 있으면 그대로');

    await projects.updateProject(p.copyWith(config: p.config!.copyWith(requires: const [])));
    await tester.tap(find.text('환경 다시 점검'));
    await tester.pump(const Duration(seconds: 1));
    expect((await projects.getProject(_id)).config!.requires, isNotEmpty, reason: '비어 있으면 채움');
  });

  testWidgets('port probe throws shows unknown, not free', (tester) async {
    await pump(tester, tab(ports: _BrokenPorts()));
    expect(find.text('비어 있음'), findsNothing);
    expect(find.text('확인하지 못함'), findsWidgets);
    expect(find.text('모두 비어 있어요'), findsNothing);
  });

  testWidgets('diff throws shows could not check', (tester) async {
    await pump(tester, tab(diff: _BrokenDiff()));
    expect(find.text('아직 성공한 실행 기록이 없어요.'), findsNothing);
    expect(find.text('마지막 성공 환경과 비교하지 못했어요'), findsOneWidget);
  });

  testWidgets('checker throws', (tester) async {
    await pump(tester, tab(env: _BrokenChecker()));
    expect(find.text('도구를 확인하지 못했어요'), findsOneWidget);
    expect(find.text('모두 비어 있어요'), findsOneWidget); // 포트 칸은 그대로
    expect(tester.takeException(), isNull);
  });
}
