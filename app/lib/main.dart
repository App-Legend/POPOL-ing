import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';
import 'package:popoling_ai/ai.dart' as ai;
import 'package:popoling_catalog/catalog.dart' as catalog;
import 'package:popoling_checks/checks.dart' as checks;
import 'package:popoling_compose/compose.dart' as compose;
import 'package:popoling_project/project.dart' as project;
import 'package:popoling_qa/qa.dart' as qa;
import 'package:popoling_runner/runner.dart' as runner;

import 'ai_slots.dart';
import 'registry.dart';
import 'screens/splash_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await runner.moveLegacyData(); // 등록한 프로젝트를 읽기 전에 옛 이름(ppoling)의 앱 데이터를 옮긴다
  runApp(PopolingApp(registry: buildRegistry()));
}

/// 기능 패키지의 진짜 구현을 엮는다. 새 기능이 생기면 아래 목록에 `<기능>.register(app);` 한 줄을 더한다.
Registry buildRegistry({bool demo = _demo}) {
  final app = Registry();
  project.register(app, openFile: runner.openFile, lastCommit: runner.lastCommitInFolder);
  runner.register(app, logsDir: demo ? _demoLogs : null);
  checks.register(app);
  compose.register(app);
  qa.register(app);
  catalog.register(app);
  ai.register(app, openUrl: runner.openUrl);
  app.provide<ProjectPanels>(projectPanels(app, openUrl: runner.openUrl));
  app.provide<AppSettingsPanels>(AppSettingsPanels(github: (_) => runner.gitHubSettings(app)));
  if (demo) _registerDemo(app);
  return app;
}

/// 기능 패키지에 속하지 않는 앱 화면. 카테고리 선택은 왼쪽 메뉴 "카테고리 · 개발"과 뒤로 가기로 연다.

/// `flutter run --dart-define=POPOLING_DEMO=true`: 진짜 화면에 샘플 데이터를 넣어 본다(화면 확인·발표 연습용).
/// 사용자 앱 데이터(등록 목록·실행 기록·환경 기록·AI 기록·로그)는 쓰지 않는다. 로그 탭은 임시 폴더의 샘플 로그를 읽는다.
const _demo = bool.fromEnvironment('POPOLING_DEMO');

void _registerDemo(AppRegistry app) {
  final projects = FakeProjectRepository.withSamples();
  final runner = FakeOrchestrator(projects, failing: {const ItemRef(projectId: 'shop-clone', serviceId: 'web')});
  // 상태가 여러 가지로 보이게 몇 개를 미리 실행해 둔다(가짜 실행이라 실제 프로세스는 없다).
  unawaited(runner.runAll('my-team-project'));
  unawaited(runner.runAll('shop-clone'));
  app
    ..provide<ProjectRepository>(projects)
    ..provide<Orchestrator>(runner)
    ..provide<QaRunner>(FakeQaRunner(projects))
    ..provide<EnvChecker>(FakeEnvChecker(installed: {'node': '22.3.0', 'java': '17.0.9'}))
    ..provide<EnvDiff>(FakeEnvDiff(projects, changes: {
      'my-team-project': const [EnvChange(name: 'node', before: '20.11.1', after: '22.3.0')],
    }))
    ..provide<PortProbe>(FakePortProbe())
    ..provide<RuntimeQuery>(FakeRuntimeQuery())
    ..provide<ItemLauncher>(FakeItemLauncher(projects))
    ..provide<LogExcerpt>(FakeLogExcerpt(projects, logs: _demoLogLines))
    ..provide<FileHistory>(FakeFileHistory(projects))
    ..provide<GitHubCi>(FakeGitHubCi.withSamples())
    // 등록 분석은 실제 폴더를 훑지 않는다(데모 PC 의 폴더가 화면에 나오지 않게)
    ..provide<ProjectAnalyzer>(FakeProjectAnalyzer())
    ..provide<ProjectAnalysisStore>(FakeProjectAnalysisStore())
    ..provide<ProjectDiscovery>(const FakeProjectDiscovery())
    // AI 기록은 임시 폴더에 둔다. 발표 연습 기록이 실제 기록에 섞이지 않게.
    ..provide<ai.AnalysisHistory>(ai.AnalysisHistory(() async => File('${Directory.systemTemp.path}${Platform.pathSeparator}popoling-demo-ai-history.json')));
}

/// 데모 로그 폴더. 가짜 실행기는 로그 파일을 쓰지 않으므로 로그 탭에 보일 샘플을 임시 폴더에 미리 써 둔다.
Future<Directory> _demoLogs() async {
  final root = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}popoling-demo-logs');
  for (final MapEntry(key: (projectId, serviceId), value: lines) in _demoLogLines.entries) {
    final file = File([root.path, projectId, '$serviceId.log'].join(Platform.pathSeparator));
    if (!file.existsSync()) await (await file.create(recursive: true)).writeAsString('${lines.join('\n')}\n');
  }
  return root;
}

const _demoLogLines = {
  ('shop-clone', 'web'): [
    '> shop-clone@0.1.0 dev',
    '> next dev -p 5173',
    '',
    'node:internal/modules/cjs/loader:1228',
    '  throw err;',
    '  ^',
    '',
    "Error: Cannot find module 'express'",
    'Require stack:',
    '- /projects/shop-clone/server.js',
    '    at Module._resolveFilename (node:internal/modules/cjs/loader:1225:15)',
    '    at Module._load (node:internal/modules/cjs/loader:1051:27)',
    "  code: 'MODULE_NOT_FOUND',",
    '',
    'Node.js v22.3.0',
  ],
  ('my-team-project', 'api'): [
    'Starting a Gradle Daemon, 1 incompatible Daemon could not be reused',
    '> Task :bootRun',
    "INFO  o.s.b.StartupInfoLogger : Starting ApiApplication using Java 17.0.9",
    'INFO  o.s.b.SpringApplication : The following 1 profile is active: "local"',
    'INFO  o.s.b.w.e.tomcat.TomcatWebServer : Tomcat started on port 8080 (http)',
    'INFO  o.s.b.StartupInfoLogger : Started ApiApplication in 4.812 seconds',
  ],
  ('my-team-project', 'web'): [
    '> frontend@0.0.0 dev',
    '> vite',
    '',
    '  VITE v5.2.8  ready in 412 ms',
    '',
    '  ➜  Local:   http://localhost:5173/',
  ],
};

/// 앱이 그리는 제목 줄(목업 v2). macOS 는 기본 제목 줄을 투명하게 해 그 자리에 그리고 신호등 단추만큼 비운다.
/// Windows 는 기본 제목 줄 아래에 그린다(창 옮기기는 기본 제목 줄이 한다).
final TitleBarStyle? _titleBar = Platform.isMacOS
    ? TitleBarStyle(
        height: 32,
        inset: 70,
        onDrag: () => _window.invokeMethod<void>('drag'),
        onDoubleTap: () => _window.invokeMethod<void>('zoom'),
      )
    : Platform.isWindows
        ? const TitleBarStyle()
        : null;

const _window = MethodChannel('popoling/window');

class PopolingApp extends StatelessWidget {
  PopolingApp({super.key, required this.registry, this.splash = true});

  final Registry registry;

  /// 시작 로딩(화면 0)을 보여 줄지. 화면 테스트는 끈다.
  final bool splash;
  final _navigator = GlobalKey<NavigatorState>();
  final _shell = ShellObserver();
  late final Widget _status = catalog.statusList(registry);

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: '포폴링',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        navigatorKey: _navigator,
        navigatorObservers: [_shell],
        builder: (_, child) {
          final shell = ShellScope(
            status: _status,
            // '/' 카테고리 선택에는 왼쪽 메뉴가 없다.
            child: AppShell(
              navigatorKey: _navigator,
              observer: _shell,
              showMenu: (r) => r != null && r != '/',
              titleBar: _titleBar,
              child: runner.usageTitle(registry, _navigator, runner.githubIntro(registry, _navigator, runner.exitGuard(registry, _navigator, child!))),
            ),
          );
          if (!splash) return shell;
          return SplashGate(load: () => registry.read<ProjectRepository>().listProjects(), child: shell);
        },
        routes: registry.routes,
        // 앱은 개발 홈부터 연다(카테고리는 개발 하나뿐이라). 카테고리 선택(`/`)은 왼쪽 메뉴 "카테고리 · 개발"이나 뒤로 가기로 연다.
        // 개발 홈이 없는 조립(화면 테스트)은 카테고리 선택부터.
        initialRoute: registry.routes.containsKey('/home') ? '/home' : '/',
      );
}
