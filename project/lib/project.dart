/// 프로젝트·설정(B). `app/` 은 [register] 하나만 부른다.
/// `import 'package:popoling_project/project.dart' as project;`
library;

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:popoling_core/contracts.dart';

import 'src/discovery/file_analysis_store.dart';
import 'src/discovery/file_project_discovery.dart';
import 'src/discovery/rule_project_analyzer.dart';
import 'src/discovery/setup_controller.dart';
import 'src/discovery/widgets/analysis_headline.dart';
import 'src/discovery/widgets/setup_status.dart';
import 'src/discovery/widgets/structure_panel.dart';
import 'src/file_project_repository.dart';
import 'src/schema_config_validator.dart';
import 'src/screens/add_project_screen.dart';
import 'src/screens/settings_tab.dart';

export 'src/command_summary.dart';

/// 앱 데이터 폴더의 파일.
Future<File> _appData(String name) async => File('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}$name');

/// 프로젝트·설정의 화면(프로젝트 추가, 프로젝트 화면 설정 탭)과 구현, 등록 분석(FR-22·23)을 앱에 등록한다.
///
/// 저장소·분석기는 화면을 그릴 때 읽는다. 데모 모드가 나중에 가짜로 바꿔 끼울 수 있어서.
///
/// [openFile]: 설정 파일을 기본 프로그램으로 여는 함수. OS별 코드라 `app/` 이 `runner/` 것을 넘겨 준다. 없으면 [파일 열기] 버튼이 안 보인다.
///
/// [lastCommit] 은 등록 전 확인 창에 popoling.yaml 의 마지막 커밋을 보여 줄 때 쓴다. Git 은 `runner/` 몫이라 `app/` 이 넘긴다.
void register(
  AppRegistry app, {
  Future<void> Function(String path)? openFile,
  Future<FileCommit?> Function(String folderPath, String path)? lastCommit,
}) {
  app.provide<ProjectRepository>(FileProjectRepository(() => _appData('projects.json')));
  app.provide<ConfigValidator>(const SchemaConfigValidator());
  app.provide<ProjectAnalyzer>(RuleProjectAnalyzer(const SchemaConfigValidator()));
  app.provide<ProjectAnalysisStore>(FileAnalysisStore(() => _appData('project-analysis.json')));
  app.provide<ProjectDiscovery>(_LazyDiscovery(app));
  app.provide<ProjectSetupPanels>(ProjectSetupPanels(
    setup: (context, p) => SetupStatus(
      project: p,
      controller: _setup(app),
      ai: _tryRead<AiProjectAnalyzer>(app),
      // [직접 적기]: 프로젝트 화면으로 가서 설정 탭을 고른다
      onEdit: () => Navigator.pushNamed(context, '/dashboard', arguments: p.id),
    ),
    // 개발 홈 카드: 상태와 안내만 보여 주고 다시 분석 버튼은 두지 않는다(카드는 짧게).
    cardSetup: (context, p) => SetupStatus(
      project: p,
      controller: _setup(app),
      ai: _tryRead<AiProjectAnalyzer>(app),
      onEdit: () => Navigator.pushNamed(context, '/dashboard', arguments: p.id),
      showActions: false,
    ),
    headline: (_, p) => AnalysisHeadline(project: p, store: app.read<ProjectAnalysisStore>()),
    aiMore: (context, p) async {
      final ai = _tryRead<AiProjectAnalyzer>(app);
      final base = await app.read<ProjectAnalysisStore>().get(p.id);
      if (ai == null || base == null || !context.mounted) return;
      final r = await ai.analyze(context, p.folderPath, base);
      if (r != null) await _setup(app).merge(p, r);
    },
  ));
  app.route('/add-project', (_) {
    final home = homeFolder();
    return AddProjectScreen(
      projects: app.read<ProjectRepository>(),
      discovery: app.read<ProjectDiscovery>(),
      roots: [?home],
      home: home,
      setup: _setup(app),
      lastCommit: lastCommit,
    );
  });
  app.tab(ProjectTab(
    id: 'settings',
    label: '설정',
    order: 30,
    build: (_, projectId) {
      final projects = app.read<ProjectRepository>(); // 데모 모드면 가짜 저장소라 파일을 지켜보지 않는다
      return SettingsTab(
        projectId: projectId,
        projects: projects,
        sync: projects is ConfigFileSync ? projects as ConfigFileSync : null,
        openFile: openFile,
        fileHistory: _tryRead<FileHistory>(app), // runner 가 나중에 올려도 탭을 그릴 때 읽는다
        analyzer: app.read<ProjectAnalyzer>(), // [폴더 고르기] 뒤 그 폴더의 실행 방법을 채운다
        structure: (p) => StructurePanel(project: p, store: app.read<ProjectAnalysisStore>(), controller: _setup(app), ai: _tryRead<AiProjectAnalyzer>(app)),
      );
    },
  ));
}

T? _tryRead<T extends Object>(AppRegistry app) {
  try {
    return app.read<T>();
  } on Object {
    return null; // 아직 붙지 않은 기능(예: AI-01)
  }
}

/// 앱 하나에 분석 진행 관리 하나. 카드·대시보드·설정 탭이 같은 상태를 본다.
final _setups = Expando<SetupController>();
SetupController _setup(AppRegistry app) => _setups[app] ??= SetupController(
      analyzer: app.read<ProjectAnalyzer>(),
      store: app.read<ProjectAnalysisStore>(),
      projects: app.read<ProjectRepository>(),
    );

/// 찾을 때마다 그때의 저장소로 "이미 등록됨"을 판단한다.
class _LazyDiscovery implements ProjectDiscovery {
  _LazyDiscovery(this.app);
  final AppRegistry app;

  @override
  Stream<DiscoveredProject> discover(List<String> roots) => FileProjectDiscovery(app.read<ProjectRepository>()).discover(roots);
}
