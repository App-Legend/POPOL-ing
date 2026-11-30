import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling/main.dart';
import 'package:popoling/registry.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';

void main() {
  test('나중에 등록한 구현이 가짜를 덮어쓴다', () {
    final app = Registry();
    final fake = FakeConfigValidator();
    final real = FakeConfigValidator(issues: const []);
    app.provide<ConfigValidator>(fake);
    app.provide<ConfigValidator>(real);
    expect(app.read<ConfigValidator>(), same(real));
  });

  test('tabs are sorted by order and same id replaces', () {
    final app = Registry();
    Widget empty(BuildContext _, String _) => const SizedBox();
    app.tab(ProjectTab(id: 'settings', label: '설정', order: 30, build: empty));
    app.tab(ProjectTab(id: 'env', label: '환경', order: 10, build: empty));
    expect(app.tabs.map((t) => t.id), ['env', 'settings']);
    app.tab(ProjectTab(id: 'env', label: '환경 점검', order: 10, build: empty));
    expect(app.tabs, hasLength(2));
    expect(app.tabs.first.label, '환경 점검');
  });

  test('등록하지 않은 타입을 꺼내면 StateError', () {
    expect(() => Registry().read<QaRunner>(), throwsStateError);
  });

  test('기본 조립은 기능 패키지의 진짜 구현으로 바꿔 끼운다', () {
    final app = buildRegistry();
    expect(app.read<ProjectRepository>(), isNot(isA<FakeProjectRepository>()));
    expect(app.read<ConfigValidator>(), isNot(isA<FakeConfigValidator>()));
    expect(app.read<ItemLauncher>(), isNot(isA<FakeItemLauncher>()));
    expect(app.read<LlmClient>(), isNot(isA<FakeLlmClient>()));
    expect(app.read<HttpProbe>(), isNot(isA<FakeHttpProbe>()));
    expect(app.read<Orchestrator>(), isNot(isA<FakeOrchestrator>()));
    expect(app.read<QaRunner>(), isNot(isA<FakeQaRunner>()));
  });

  test('앱 조립에는 카테고리 선택만 있고 옛 확인 창 시안(/dialogs)은 없다', () {
    final app = buildRegistry();
    expect(app.routes.keys, contains('/'));
    expect(app.routes.keys, isNot(contains('/dialogs')));
  });

  test('기본 조립에 가짜 구현이 남지 않는다', () {
    final app = buildRegistry();
    expect(app.read<PortProbe>(), isNot(isA<FakePortProbe>()));
    expect(app.read<RuntimeQuery>(), isNot(isA<FakeRuntimeQuery>()));
    expect(app.read<ProjectScan>(), isNot(isA<FakeProjectScan>()));
  });
}
