import 'dart:io';

import 'package:popoling_core/contracts.dart';

import 'code_check.dart';

/// 코드 점검에 코드 파일과 따로 보낼 것(README·앱이 아는 실행 정보)을 만든다(기획서 §2 'AI가 보는 것', 12/09).
///
/// README 가 실제와 맞는지는 README 와 앱이 아는 실행 정보를 비교해서 본다. 둘 다 `core` 계약만으로 만들어 규칙 검사(C)를 기다리지 않는다.
/// 커밋 기록은 규칙 검사에 칸이 생긴 뒤에 잇는다(그동안 빈 목록).
///
/// **보내지 않는 것**: 환경 변수 값(`env`)·`.env` 파일 이름·원격 주소와 준비 확인 주소(host·URL)·내 컴퓨터 경로(도구 설치 경로, 절대 경로 폴더).
/// 보내는 줄에 비밀값처럼 보이는 글이 섞여 있으면 [prepareCodeCheck] 가 줄째 `●●●` 로 바꾼다.
class CheckExtrasBuilder {
  CheckExtrasBuilder({required this.projects, this.env, this.lastRun, this.analyses, this.readText = _readFile});

  final ProjectRepository projects;

  /// 환경 점검(도구 이름·버전). 없으면 도구 칸이 빈다.
  final EnvChecker? env;

  /// 프로젝트의 마지막 전체 실행. 보통 `Orchestrator.lastRun` 을 넘긴다. 없으면 "기록 없음"이다.
  final Future<RunSummary?> Function(String projectId)? lastRun;

  /// 등록 분석 결과(API 목록). 없으면 API 칸이 빈다.
  final ProjectAnalysisStore? analyses;

  /// 파일 글을 읽는다. 없거나 못 읽으면 null. 테스트에서 바꿔 끼운다.
  final Future<String?> Function(String path) readText;

  /// 앱에 등록된 계약으로 만든다. 프로젝트 저장소는 꼭 있어야 하고, 환경 점검·실행기·분석 저장소는 아직 등록되지 않았으면 없는 대로 둔다.
  /// 누를 때마다 만들어 데모 모드 등에서 나중에 바꿔 끼운 구현을 쓴다.
  factory CheckExtrasBuilder.fromRegistry(AppRegistry app, {Future<String?> Function(String path) readText = _readFile}) {
    T? tryRead<T extends Object>() {
      try {
        return app.read<T>();
      } on StateError {
        return null; // 아직 붙지 않은 기능
      }
    }

    return CheckExtrasBuilder(
      projects: app.read<ProjectRepository>(),
      env: tryRead<EnvChecker>(),
      lastRun: tryRead<Orchestrator>()?.lastRun,
      analyses: tryRead<ProjectAnalysisStore>(),
      readText: readText,
    );
  }

  /// README 에서 읽을 줄 수(AI-01 과 같다).
  static const readmeLines = 200;

  static Future<String?> _readFile(String path) async {
    try {
      final file = File(path);
      return await file.exists() ? await file.readAsString() : null;
    } on Object {
      return null;
    }
  }

  Future<CheckExtras> build(String projectId) async {
    final Project project;
    try {
      project = await projects.getProject(projectId);
    } on Object {
      return const CheckExtras();
    }
    return CheckExtras(readme: await _readme(project.folderPath), runInfo: await _runInfo(project));
  }

  /// 프로젝트 폴더 맨 위의 README(앞 [readmeLines] 줄). 하위 폴더의 README 는 보지 않는다.
  Future<CodeCheckFile?> _readme(String folder) async {
    for (final name in const ['README.md', 'README.MD', 'readme.md', 'README']) {
      final text = await readText('$folder${Platform.pathSeparator}$name');
      if (text != null) return CodeCheckFile(name, text.split('\n').take(readmeLines).join('\n'));
    }
    return null;
  }

  Future<RunInfo?> _runInfo(Project project) async {
    final config = project.config;
    final items = [for (final s in config?.services ?? const <ServiceConfig>[]) _item(s)];
    final tools = await _tools(config?.requires ?? const []);
    final succeeded = await _lastRun(project.id);
    final apis = await _apis(project.id);
    if (items.isEmpty && tools.isEmpty && succeeded == null && apis.isEmpty) return null; // 비교할 것이 없다
    return RunInfo(items: items, tools: tools, lastRunSucceeded: succeeded, apis: apis);
  }

  /// 실행 항목 한 줄. 예: `web: npm run dev · 폴더 web · 포트 5173`. 환경 변수·`.env`·원격 주소는 넣지 않는다.
  static String _item(ServiceConfig s) => switch (s) {
        ProcessService() => [
            '${s.id}: ${s.command.join(' ')}',
            if (_isRelative(s.cwd) && s.cwd != '.') '폴더 ${s.cwd}',
            if (s.ports.isNotEmpty) '포트 ${s.ports.join(', ')}',
          ].join(' · '),
        ComposeService() => [
            '${s.id}: docker compose ${s.file}${s.services.isEmpty ? '' : ' (서비스 ${s.services.join(', ')})'}',
            if (s.ports.isNotEmpty) '포트 ${s.ports.join(', ')}',
          ].join(' · '),
        RemoteService() => '${s.id}: 원격 연결 확인',
      };

  /// 프로젝트 폴더 안을 가리키는 상대 경로인가. 내 컴퓨터의 절대 경로(`/home/…`·`C:\…`)는 보내지 않는다.
  static bool _isRelative(String path) => !path.startsWith('/') && !path.startsWith(r'\') && !RegExp(r'^[A-Za-z]:').hasMatch(path) && !path.startsWith('..');

  /// 도구 이름·버전만. 설치 경로와 점검 설명은 내 컴퓨터 경로가 들어 있을 수 있어 쓰지 않는다.
  Future<List<String>> _tools(List<Requirement> requires) async {
    final checker = env;
    if (checker == null || requires.isEmpty) return const [];
    try {
      return [for (final r in await checker.check(requires)) _tool(r)];
    } on Object {
      return const [];
    }
  }

  static String _tool(EnvCheckResult r) {
    final (name, wanted) = switch (r.requirement) {
      CliRequirement(:final cli, :final version) => (cli, version),
      DockerRequirement() => ('docker', null),
      SdkRequirement(:final kind) => (kind, null),
    };
    // 맥이 아니면 Xcode 는 확인하지 않고 통과한다. 버전 없이 통과한 Xcode 를 있다고 보내지 않는다.
    if (name == SdkRequirement.xcode && r.status == EnvStatus.passed && r.foundVersion == null) return '$name 확인 못 함';
    return switch (r.status) {
      EnvStatus.passed => '$name ${r.foundVersion ?? '있음'}',
      EnvStatus.versionMismatch => '$name ${r.foundVersion ?? ''}${wanted == null ? '' : ' (필요 $wanted)'}'.replaceAll('  ', ' ').trim(),
      EnvStatus.notInstalled => '$name 없음',
      EnvStatus.daemonNotRunning => '$name 꺼져 있음',
      EnvStatus.checkFailed => '$name 확인 못 함',
    };
  }

  /// 마지막 전체 실행이 성공했는가. 한 번도 안 했거나 못 읽으면 null.
  Future<bool?> _lastRun(String projectId) async {
    try {
      return (await lastRun?.call(projectId))?.succeeded;
    } on Object {
      return null;
    }
  }

  Future<List<String>> _apis(String projectId) async {
    try {
      final a = await analyses?.get(projectId);
      return [for (final r in a?.apis ?? const <ApiRoute>[]) '${r.method} ${r.path}'];
    } on Object {
      return const [];
    }
  }
}
