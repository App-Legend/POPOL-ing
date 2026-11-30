import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_project/project.dart' as project;

class _Registry implements AppRegistry {
  final services = <Type, Object>{};
  final routes = <String, WidgetBuilder>{};
  @override
  void provide<T extends Object>(T service) => services[T] = service;
  @override
  T read<T extends Object>() => services[T] as T;
  @override
  void route(String path, WidgetBuilder builder) => routes[path] = builder;
  @override
  void tab(ProjectTab tab) {}
  @override
  List<ProjectTab> get tabs => const [];
}

void main() {
  test('register 는 찾기·분석기·분석 저장소·끼울 자리를 provide 한다', () {
    final app = _Registry();
    project.register(app);
    expect(app.services[ProjectDiscovery], isA<ProjectDiscovery>());
    expect(app.services[ProjectAnalyzer], isA<ProjectAnalyzer>());
    expect(app.services[ProjectAnalysisStore], isA<ProjectAnalysisStore>());
    final panels = app.services[ProjectSetupPanels] as ProjectSetupPanels;
    expect(panels.setup, isNotNull);
    expect(panels.headline, isNotNull);
  });
}
