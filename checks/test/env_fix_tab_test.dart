import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/env/env_file.dart';
import 'package:popoling_checks/src/fix/fix_recipe.dart';
import 'package:popoling_checks/src/fix/fix_runner.dart';
import 'package:popoling_checks/src/screens/env_tab.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';

const _id = 'my-team-project'; // requires: node >=20, java >=17, docker

/// 도구마다 상태를 정해 두고 바꿀 수 있는 점검기. [extra] 는 표에 더 보일 결과.
class _ScriptedChecker implements EnvChecker {
  _ScriptedChecker(this.tools, {this.extra = const []});
  final Map<String, (EnvStatus, String?)> tools;
  final List<EnvCheckResult> extra;
  @override
  Future<List<EnvCheckResult>> check(List<Requirement> requires) async => [
        for (final r in requires)
          switch (r) {
            CliRequirement(:final cli) when tools.containsKey(cli) =>
              EnvCheckResult(requirement: r, status: tools[cli]!.$1, foundVersion: tools[cli]!.$2),
            _ => EnvCheckResult(requirement: r, status: EnvStatus.passed, foundVersion: '1.0.0'),
          },
        ...extra,
      ];
}

class _NoEnvFiles extends EnvFileOps {
  const _NoEnvFiles();
  @override
  Future<List<EnvFileStatus>> statuses(String folder, List<ServiceConfig> services) async => const [];
}

void main() {
  late FakeProjectRepository projects;
  late List<List<String>> ran;
  setUp(() {
    projects = FakeProjectRepository.withSamples();
    ran = [];
  });

  EnvTab tab(EnvChecker env, {FixRunner? runner, bool Function(String)? has}) => EnvTab(
        projectId: _id,
        projects: projects,
        env: env,
        ports: FakePortProbe(),
        runtime: FakeRuntimeQuery(),
        runner: FakeOrchestrator(projects),
        envFiles: const _NoEnvFiles(),
        fixOs: FixOs.windows,
        hasCli: has ?? (_) => true,
        fixRunner: runner ??
            (commands) async {
              ran.addAll(commands);
              return const FixRunResult.ok();
            },
      );

  Future<void> pump(WidgetTester tester, Widget w) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: w))));
    await tester.pumpAndSettle();
  }

  testWidgets('node 버전이 다르면 [버전 바꾸기], [취소]하면 아무 명령도 실행하지 않는다 (AT-29)', (tester) async {
    await pump(tester, tab(_ScriptedChecker({'node': (EnvStatus.versionMismatch, '18.2.0')})));
    await tester.tap(find.text('버전 바꾸기'));
    await tester.pumpAndSettle();
    expect(find.text('node 버전을 20(으)로 바꿀까요?'), findsOneWidget);
    expect(find.text('nvm install 20\nnvm use 20'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(ran, isEmpty);
  });

  testWidgets('[바꾸기]를 누르면 명령을 차례로 실행하고 다시 점검해 새 버전을 보여 준다 (AT-29)', (tester) async {
    final checker = _ScriptedChecker({'node': (EnvStatus.versionMismatch, '18.2.0')});
    await pump(
        tester,
        tab(checker, runner: (commands) async {
          ran.addAll(commands);
          checker.tools['node'] = (EnvStatus.passed, '20.18.0');
          return const FixRunResult.ok();
        }));
    await tester.tap(find.text('버전 바꾸기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('바꾸기'));
    await tester.pumpAndSettle();
    expect(ran, [
      ['nvm', 'install', '20'],
      ['nvm', 'use', '20'],
    ]);
    expect(find.text('20.18.0'), findsOneWidget);
    expect(find.text('버전 바꾸기'), findsNothing);
  });

  testWidgets('실행하는 동안 그 줄은 진행 표시로 바뀌어 다시 누를 수 없다', (tester) async {
    final gate = Completer<FixRunResult>();
    await pump(tester, tab(_ScriptedChecker({'java': (EnvStatus.notInstalled, null)}), runner: (_) => gate.future));
    await tester.tap(find.text('설치하기'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '설치하기'));
    await tester.pump(const Duration(milliseconds: 500)); // 확인 창이 닫히는 동안(진행 동그라미가 돌아 settle 하지 않는다)
    await tester.pump();
    expect(find.text('설치하는 중…'), findsOneWidget);
    expect(find.widgetWithText(Btn, '설치하기'), findsNothing, reason: '표의 버튼이 진행 표시로 바뀐다');
    gate.complete(const FixRunResult.ok());
    await tester.pumpAndSettle();
  });

  testWidgets('실행이 실패하면 실패한 명령과 이유를 그 줄에 보여 준다', (tester) async {
    await pump(
        tester,
        tab(_ScriptedChecker({'java': (EnvStatus.notInstalled, null)}),
            runner: (_) async => const FixRunResult.failed(['winget', 'install', 'x'], 'No package found')));
    await tester.tap(find.text('설치하기'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '설치하기'));
    await tester.pumpAndSettle();
    expect(find.textContaining('winget install x 이(가) 실패했어요'), findsOneWidget);
    expect(find.textContaining('No package found'), findsOneWidget);
  });

  testWidgets('설치했는데 다시 점검해도 못 찾으면 포폴링을 다시 켜라고 안내한다', (tester) async {
    await pump(tester, tab(_ScriptedChecker({'java': (EnvStatus.notInstalled, null)})));
    await tester.tap(find.text('설치하기'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '설치하기'));
    await tester.pumpAndSettle();
    expect(ran, isNotEmpty);
    expect(find.textContaining('포폴링을 다시 켜야'), findsOneWidget);
  });

  testWidgets('도구 관리자가 없으면 실행하지 않고 안내 창, [다시 점검]', (tester) async {
    await pump(tester, tab(_ScriptedChecker({'node': (EnvStatus.notInstalled, null)}), has: (c) => c == 'winget'));
    await tester.tap(find.text('설치하기'));
    await tester.pumpAndSettle();
    expect(find.text('nvm-windows가 필요해요'), findsOneWidget);
    expect(find.text('복사'), findsOneWidget);
    await tester.tap(find.text('다시 점검'));
    await tester.pump(const Duration(seconds: 1)); // [환경 다시 점검]은 잠깐(0.5초) "점검 중…"을 보여 준다
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(ran, isEmpty);
    expect(find.text('nvm-windows가 필요해요'), findsNothing);
  });

  testWidgets('java 버전이 다르면 앱이 바꾸지 않고 설치 안내 창', (tester) async {
    await pump(tester, tab(_ScriptedChecker({'java': (EnvStatus.versionMismatch, '11.0.2')})));
    await tester.tap(find.text('버전 바꾸기'));
    await tester.pumpAndSettle();
    expect(find.text('java 17을(를) 설치해 주세요'), findsOneWidget);
    expect(find.textContaining('EclipseAdoptium.Temurin.17.JDK'), findsOneWidget);
    await tester.tap(find.text('닫기'));
    await tester.pumpAndSettle();
    expect(ran, isEmpty);
  });

  testWidgets('표에 없는 도구는 버튼 없이 직접 설치 안내', (tester) async {
    await pump(
        tester,
        tab(_ScriptedChecker({}, extra: [
          const EnvCheckResult(requirement: CliRequirement('flutter'), status: EnvStatus.notInstalled),
        ])));
    expect(find.text('설치하기'), findsNothing);
    expect(find.text('직접 설치해 주세요'), findsOneWidget);
  });
}
