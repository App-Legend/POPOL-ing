/// 실행 제어(A). `app/` 은 [register] 하나만 부른다.
/// `import 'package:popoling_runner/runner.dart' as runner;`
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:popoling_core/contracts.dart';

import 'src/process/flutter_devices.dart';
import 'src/git/git_adapter.dart';
import 'src/git/runner_file_history.dart';
import 'src/github/github_ci.dart';
import 'src/github/open_url.dart';
import 'src/github/token_store.dart';
import 'src/log/log_store.dart';
import 'src/log/runner_log_excerpt.dart';
import 'src/orchestrator/runner_orchestrator.dart';
import 'src/orchestrator/runner_project_secrets.dart';
import 'src/process/process_launcher.dart';
import 'src/ready/web_page.dart';
import 'src/runtime/legacy_data.dart';
import 'src/runtime/runner_runtime_query.dart';
import 'src/runtime/runtime_store.dart';
import 'src/screens/dashboard_screen.dart';
import 'src/screens/exit_guard.dart';
import 'src/screens/git_tab.dart';
import 'src/screens/github_connect.dart';
import 'src/screens/run_flow.dart';
import 'src/screens/usage_button.dart';
import 'src/usage/compose_usage.dart';
import 'src/usage/usage_tracker.dart';

// app/ 이 실패 안내 카드(ai/)에 [다시 빌드하고 시작]을 넘길 때 쓴다(#180).
export 'src/orchestrator/compose_rebuild.dart' show ComposeRebuild;

/// 실행 제어의 화면(프로젝트 화면 `/dashboard`)과 구현([Orchestrator]·[RuntimeQuery]·[LogExcerpt]·[FileHistory])을 앱에 등록한다.
///
/// 다른 기능의 구현([ProjectRepository]·[ItemLauncher]·[PortProbe]·[HttpProbe]·[RuntimeQuery])은 처음 쓸 때 꺼낸다.
///
/// [logsDir] 를 주면 로그를 그 폴더에서 읽고 쓴다(데모 모드가 샘플 로그를 보여 줄 때).
void register(AppRegistry app, {Future<Directory> Function()? logsDir}) {
  Future<String> data() async => (await getApplicationSupportDirectory()).path;
  final logs = LogStore(logsDir ?? () async => Directory('${await data()}${Platform.pathSeparator}logs'));
  final git = GitAdapter(environment: toolEnvironment);
  final orchestrator = RunnerOrchestrator(
    projects: () => app.read<ProjectRepository>(),
    launcher: () => app.read<ItemLauncher>(),
    ports: () => app.read<PortProbe>(),
    http: () => app.read<HttpProbe>(),
    runtime: () => app.read<RuntimeQuery>(),
    processes: ProcessLauncher.forPlatform(relay: relayPath()),
    logs: logs,
    store: RuntimeStore(() async => File('${await data()}${Platform.pathSeparator}runtime.json')),
    git: git,
    env: () => app.read<EnvChecker>(),
    mobile: FlutterDevices(environment: toolEnvironment),
  );
  app.provide<Orchestrator>(orchestrator);
  // 사용량 패널(FR-21). 항목이 켜져 있는 동안 2초마다 잰다.
  final usage = UsageTracker(
    events: orchestrator.events,
    processes: () => orchestrator.liveProcesses,
    outside: () => orchestrator.outsideProcesses,
    outsideUsage: orchestrator.processes.usageOf,
    compose: () => orchestrator.liveCompose,
    readCompose: (projectId) async => readComposeUsage(projectId, environment: await toolEnvironment()),
    totalMemory: totalMemory,
  );
  app.provide<UsageTracker>(usage);
  // 앱을 다시 켜기 전에 띄운 항목을 되살린다(FR-11). 다른 기능이 모두 등록된 뒤 돈다.
  // 데모 모드처럼 Orchestrator 가 가짜로 바뀌었으면 실제 runtime.json 을 건드리지 않는다.
  scheduleMicrotask(() {
    if (identical(app.read<Orchestrator>(), orchestrator)) {
      unawaited(orchestrator.recover());
      orchestrator.watchRemovedProjects(); // 목록에서 뺀 프로젝트의 상태·기록을 비운다
    }
  });
  app.provide<RuntimeQuery>(RunnerRuntimeQuery(
    processes: () => orchestrator.liveProcesses,
    launcher: () => app.read<ItemLauncher>(),
  ));
  app.provide<LogExcerpt>(RunnerLogExcerpt(projects: () => app.read<ProjectRepository>(), logs: logs));
  // AI 로 보낼 내용에서 가릴 .env 값(#225). 로그를 가릴 때와 같은 파일을 읽는다.
  app.provide<ProjectSecrets>(RunnerProjectSecrets(projects: () => app.read<ProjectRepository>()));
  final history = RunnerFileHistory(projects: () => app.read<ProjectRepository>(), git: git);
  app.provide<FileHistory>(history);
  app.provide<GitHubCi>(RunnerGitHubCi(git: git, tokens: SecureTokenStore()));
  // 프로젝트 화면과 개발 홈 카드의 [전체 실행]이 같은 앞단(명령 확인 → 실행 → 확인 뒤 다시 실행)을 쓴다
  final runFlow = RunnerRunFlow(runner: () => app.read<Orchestrator>(), projects: () => app.read<ProjectRepository>(), fileHistory: () => history);
  app.provide<RunFlow>(runFlow);

  Object? args(BuildContext context) => ModalRoute.of(context)?.settings.arguments;
  app.route('/dashboard', (context) {
    // 데모 모드처럼 가짜 실행기면 잴 프로세스·지울 기록이 없으니 숨긴다
    final real = identical(app.read<Orchestrator>(), orchestrator);
    return DashboardScreen(
      projectId: args(context) as String? ?? '', // 인자 없이 열리면 '목록에 없는 프로젝트' 로 보인다
      projects: app.read<ProjectRepository>(),
      runner: app.read<Orchestrator>(),
      ports: app.read<PortProbe>(),
      runtime: app.read<RuntimeQuery>(),
      git: git,
      logs: logs,
      launcher: app.read<ItemLauncher>(),
      tabs: app.tabs,
      panels: _tryRead<ProjectPanels>(app) ?? const ProjectPanels(),
      setupPanels: _tryRead<ProjectSetupPanels>(app) ?? const ProjectSetupPanels(),
      rail: _tryRead<ProjectRail>(app),
      qa: _tryRead<QaRunner>(app),
      suggester: _tryRead<CheckSuggester>(app),
      fileHistory: history,
      runFlow: runFlow,
      usage: real ? usage : null,
      forget: real ? orchestrator.forget : null,
      unknownPid: real ? orchestrator.unknownPid : null,
      externalPid: real ? orchestrator.externalPid : null,
      outsideCompose: real ? orchestrator.outsideCompose : null,
      checkExternal: real ? orchestrator.checkExternal : null,
      endOutside: real ? orchestrator.endOutside : null,
      containsSelf: real ? orchestrator.containsSelf : null,
      dockerDown: real ? orchestrator.dockerDown : null,
      dockerOff: real ? orchestrator.dockerOff : null,
      webPage: real ? servesWebPage : null,
      hasMobile: real ? orchestrator.hasMobile : null,
      deviceList: real ? orchestrator.deviceList : null,
      selectDevice: real ? orchestrator.selectDevice : null,
    );
  });
  app.tab(ProjectTab(
    id: 'git',
    label: 'Git',
    order: 20,
    build: (_, projectId) => GitTab(
        projectId: projectId,
        projects: app.read<ProjectRepository>(),
        git: git,
        pull: () => orchestrator.pullNow(projectId),
        ci: app.read<GitHubCi>(),
        ciFailure: _tryRead<ProjectPanels>(app)?.ciFailure),
  ));
}

/// https 주소를 기본 브라우저로 연다. `app/` 이 AI 패널의 [로그 전체]에 넘긴다.
Future<void> openUrl(Uri url) => openInBrowser(url);

/// 설정 파일을 OS 기본 프로그램으로 연다. `app/` 이 `project.register(openFile:)` 로 넘긴다(프로젝트 [설정] 탭의 [파일 열기]).
Future<void> openFile(String path) => openFileWithDefaultApp(path);

/// 등록 전 폴더의 파일을 마지막으로 바꾼 커밋. `app/` 이 `project.register(lastCommit:)` 로 넘긴다(등록 확인 창).
/// 저장소가 아니거나 커밋된 적 없으면 null, 폴더 밖 경로는 [ArgumentError].
Future<FileCommit?> lastCommitInFolder(String folderPath, String path) =>
    RunnerFileHistory.inFolder(GitAdapter(environment: toolEnvironment), folderPath, path);

/// 앱 설정의 'GitHub 연동' 칸(FR-20). `app/` 이 `AppSettingsPanels.github` 로 끼운다.
Widget gitHubSettings(AppRegistry app) => GitHubSettings(ci: app.read<GitHubCi>());

/// [child] 를 감싸, 앱을 처음 열었을 때 한 번만 GitHub 연동을 권한다(기획서 §9 0-1).
Widget githubIntro(AppRegistry app, GlobalKey<NavigatorState> navigatorKey, Widget child) {
  final ci = _tryRead<GitHubCi>(app);
  if (ci == null) return child; // 기능 없이 조립한 화면(목업 테스트)
  Future<File> marker() async => File('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}github-intro-shown');
  return GitHubIntroGate(
    ci: ci,
    navigatorKey: navigatorKey,
    shown: () async => (await marker()).exists(),
    markShown: () async => (await (await marker()).create(recursive: true)).writeAsString(DateTime.now().toIso8601String()),
    child: child,
  );
}

/// 제목 줄의 [사용량](FR-21). 어느 화면에서든 포폴링 전체 사용량 카드를 연다.
/// 데모 모드처럼 실행기가 가짜면 잴 프로세스가 없으니 붙이지 않는다.
Widget usageTitle(AppRegistry app, GlobalKey<NavigatorState> navigatorKey, Widget child) => switch (app.read<Orchestrator>()) {
      RunnerOrchestrator() => UsageTitle(usage: app.read<UsageTracker>(), projects: app.read<ProjectRepository>(), child: child),
      _ => child,
    };

/// [child] 를 감싸, 앱을 닫을 때 실행 중인 항목이 있으면 묻는다(FR-12). 가짜 구현이면 그대로 둔다.
Widget exitGuard(AppRegistry app, GlobalKey<NavigatorState> navigatorKey, Widget child) =>
    switch (app.read<Orchestrator>()) {
      final RunnerOrchestrator o =>
        ExitGuard(navigatorKey: navigatorKey, stillUp: o.stillUp, stopEverything: o.stopEverything, child: child),
      _ => child,
    };

/// 앱에 함께 넣은 중계 실행 파일. 앱 실행 파일과 같은 폴더에 있다(macOS 는 `앱.app/Contents/MacOS/`).
String relayPath() =>
    '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}popoling-relay${Platform.isWindows ? '.exe' : ''}';

/// 앱 이름을 ppoling 에서 popoling 으로 바꾸기 전의 앱 데이터를 새 폴더로 옮긴다. 다른 기능이 데이터를 읽기 전에 `main` 에서 한 번 부른다.
Future<void> moveLegacyData() async => moveLegacyDataDir(await getApplicationSupportDirectory());

/// 등록된 구현을 꺼낸다. 아직 없으면 null.
T? _tryRead<T extends Object>(AppRegistry app) {
  try {
    return app.read<T>();
  } on StateError {
    return null;
  }
}
