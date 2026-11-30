import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling/main.dart';
import 'package:popoling/registry.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling/screens/splash_screen.dart';

/// 화면 테스트용 조립. 진짜 구현은 파일·OS 보안 저장소를 써서 테스트 대역(core/fakes)을 넣는다.
Registry testRegistry() {
  final projects = FakeProjectRepository.withSamples();
  final app = Registry()
    ..provide<ProjectRepository>(projects)
    ..provide<Orchestrator>(FakeOrchestrator(projects));
  registerScreens(app);
  return app;
}

void main() {
  testWidgets('카테고리 선택 화면이 데스크톱 기본 크기에서 오류 없이 그려진다', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(PopolingApp(registry: testRegistry(), splash: false));
    await tester.pumpAndSettle();
    expect(find.text('어떤 포트폴리오를 관리할까요?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('앱은 개발 홈(/home)부터 열리고, 뒤로 가면 카테고리 선택이다', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final registry = testRegistry()..route('/home', (_) => const Scaffold(body: Text('개발 홈')));

    await tester.pumpWidget(PopolingApp(registry: registry, splash: false));
    await tester.pumpAndSettle();
    expect(find.text('개발 홈'), findsOneWidget);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(find.text('어떤 포트폴리오를 관리할까요?'), findsOneWidget);
  });

  testWidgets('시작 로딩은 불러오기가 끝나면 사라지고 [건너뛰기]로 바로 닫힌다', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final loading = Completer<void>();
    Widget gate() => MaterialApp(home: SplashGate(load: () => loading.future, child: const Text('홈')));

    await tester.pumpWidget(gate());
    expect(find.text('프로젝트를 불러오고 있어요'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('프로젝트를 불러오고 있어요'), findsOneWidget, reason: '아직 불러오는 중');
    loading.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('프로젝트를 불러오고 있어요'), findsNothing);
    expect(find.text('홈'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(home: SplashGate(load: () => Completer<void>().future, child: const Text('홈'))));
    await tester.tap(find.text('건너뛰기'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('프로젝트를 불러오고 있어요'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 4)); // 남은 타이머를 비운다
  });

  testWidgets('불러오기가 오래 걸려도 3.5초 뒤에는 홈을 연다', (tester) async {
    await tester.pumpWidget(MaterialApp(home: SplashGate(load: () => Completer<void>().future, child: const Text('홈'))));
    await tester.pump(const Duration(milliseconds: 3500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('프로젝트를 불러오고 있어요'), findsNothing);
  });
}
