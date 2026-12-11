/// 등록 분석(구조 파악, FR-23)의 결과. 기획서 v1.5 §5, 설계 `docs/superpowers/specs/2026-11-30-project-discovery-design.md`.
///
/// 모든 경로는 프로젝트 폴더 기준 상대 경로이고 `/` 로 잇는다. `.env` 값은 담지 않는다.
library;

import 'project_config.dart';
import 'requirement.dart';
import 'service_config.dart';

/// 프로젝트 안 부분(표지 파일이 있는 폴더 하나)의 역할.
enum PartRole { frontend, backend, app, other }

/// 분석을 누가 했는가. 규칙과 AI 결과를 합치면 둘 다 들어간다.
enum AnalysisSource { rules, ai }

/// 분석 진행 단계. 카드에 "분석 중… 구조 파악"처럼 보여 준다.
enum AnalysisStep { stack, structure, services, done }

/// 어느 파일에서 찾았는지. 화면에 근거로 보여 준다.
class Evidence {
  const Evidence({required this.path, this.detail});

  final String path;

  /// 그 파일 안의 단서. 예: `mysql:8`, `aws-sdk`. 값(비밀값)은 넣지 않는다.
  final String? detail;

  Map<String, Object?> toMap() => {'path': path, if (detail != null) 'detail': detail};

  factory Evidence.fromMap(Map<String, Object?> m) => Evidence(path: m['path'] as String, detail: m['detail'] as String?);

  @override
  String toString() => detail == null ? path : '$path ($detail)';
}

/// 프로젝트 안 부분 하나. 예: `frontend/` 의 React 앱.
class ProjectPart {
  const ProjectPart({required this.path, required this.role, this.stack = const [], required this.evidence});

  /// 부분 폴더. 프로젝트 루트면 `.`
  final String path;
  final PartRole role;
  final List<String> stack;
  final Evidence evidence;

  Map<String, Object?> toMap() => {'path': path, 'role': role.name, 'stack': stack, 'evidence': evidence.toMap()};

  factory ProjectPart.fromMap(Map<String, Object?> m) => ProjectPart(
        path: m['path'] as String,
        role: PartRole.values.byName(m['role'] as String),
        stack: [...(m['stack'] as List? ?? const []).cast<String>()],
        evidence: Evidence.fromMap((m['evidence'] as Map).cast<String, Object?>()),
      );
}

/// 찾은 DB·외부 연결 하나와 근거들.
class FoundThing {
  const FoundThing({required this.name, this.evidence = const []});

  final String name;
  final List<Evidence> evidence;

  Map<String, Object?> toMap() => {'name': name, 'evidence': [for (final e in evidence) e.toMap()]};

  factory FoundThing.fromMap(Map<String, Object?> m) => FoundThing(
        name: m['name'] as String,
        evidence: [for (final e in m['evidence'] as List? ?? const []) Evidence.fromMap((e as Map).cast<String, Object?>())],
      );
}

/// API 하나. 예: `GET /api/users`
class ApiRoute {
  const ApiRoute({required this.method, required this.path, required this.evidence});

  /// 대문자. 예: `GET`
  final String method;
  final String path;
  final Evidence evidence;

  Map<String, Object?> toMap() => {'method': method, 'path': path, 'evidence': evidence.toMap()};

  factory ApiRoute.fromMap(Map<String, Object?> m) =>
      ApiRoute(method: m['method'] as String, path: m['path'] as String, evidence: Evidence.fromMap((m['evidence'] as Map).cast<String, Object?>()));
}

/// 워크플로의 종류. 배포 환경(`environment:`)이나 배포 단서가 있으면 [deploy].
enum PipelineKind { ci, deploy }

/// GitHub Actions 워크플로 하나(FR-23 CI/CD, 설계 `docs/superpowers/specs/2026-12-10-architecture-cicd-design.md`).
/// 시크릿·변수(`${{ secrets.* }}`·`${{ vars.* }}`)는 이름도 값도 담지 않는다. 배포 주소도 담지 않는다.
class Pipeline {
  const Pipeline({
    required this.name,
    required this.file,
    required this.kind,
    this.triggers = const [],
    this.partPaths = const [],
    this.targets = const [],
    this.evidence = const [],
  });

  /// 워크플로 이름(`name:`). 없으면 파일 이름.
  final String name;

  /// 워크플로 파일. 예: `.github/workflows/ci-backend.yml`
  final String file;
  final PipelineKind kind;

  /// 실행 조건을 사람 말로. 예: `['PR 때', 'push 때']`, `['수동 실행']`
  final List<String> triggers;

  /// 이 워크플로가 다루는 부분 폴더([ProjectPart.path]). 근거가 없으면 빈 목록(저장소 전체).
  final List<String> partPaths;

  /// 배포 대상. 예: `AWS EC2 (SSH)` 와 그 근거. CI 면 빈 목록.
  final List<FoundThing> targets;

  /// 종류·이은 폴더를 정한 근거.
  final List<Evidence> evidence;

  Map<String, Object?> toMap() => {
        'name': name,
        'file': file,
        'kind': kind.name,
        if (triggers.isNotEmpty) 'triggers': triggers,
        if (partPaths.isNotEmpty) 'partPaths': partPaths,
        if (targets.isNotEmpty) 'targets': [for (final t in targets) t.toMap()],
        if (evidence.isNotEmpty) 'evidence': [for (final e in evidence) e.toMap()],
      };

  factory Pipeline.fromMap(Map<String, Object?> m) => Pipeline(
        name: m['name'] as String,
        file: m['file'] as String,
        kind: PipelineKind.values.asNameMap()[m['kind']] ?? PipelineKind.ci,
        triggers: [...(m['triggers'] as List? ?? const []).cast<String>()],
        partPaths: [...(m['partPaths'] as List? ?? const []).cast<String>()],
        targets: [for (final t in m['targets'] as List? ?? const []) FoundThing.fromMap((t as Map).cast<String, Object?>())],
        evidence: [for (final e in m['evidence'] as List? ?? const []) Evidence.fromMap((e as Map).cast<String, Object?>())],
      );
}

/// 폴더 하나를 분석한 결과.
/// 등록 분석이 만든 실행 항목 초안 중 설정 검증에 걸려 뺀 항목 하나(#315). 이름과 짧은 이유만 남긴다.
class SkippedService {
  const SkippedService({required this.id, required this.reason});

  /// 뺀 항목의 이름. 예: `backend`
  final String id;

  /// 빼 버린 이유. 화면에 그대로 보여줄 수 있는 짧은 말. 예: `서로 기다리는 순환`
  final String reason;

  Map<String, Object?> toMap() => {'id': id, 'reason': reason};

  factory SkippedService.fromMap(Map<String, Object?> m) => SkippedService(id: m['id'] as String, reason: m['reason'] as String);
}

class ProjectAnalysis {
  const ProjectAnalysis({
    this.summary,
    this.stack = const [],
    this.platforms = const [],
    this.parts = const [],
    this.databases = const [],
    this.externals = const [],
    this.apis = const [],
    this.services = const [],
    this.skipped = const [],
    this.requires = const [],
    this.pipelines = const [],
    this.sources = const {},
    required this.analyzedAt,
  });

  /// 한 줄 설명.
  final String? summary;
  final List<String> stack;

  /// 카테고리 뱃지. 예: `['데스크톱 앱', 'macOS', '웹']`. 못 정하면 빈 목록.
  final List<String> platforms;
  final List<ProjectPart> parts;
  final List<FoundThing> databases;
  final List<FoundThing> externals;
  final List<ApiRoute> apis;

  /// 실행 항목 초안. 확인 전에는 `popoling.yaml` 에 쓰지 않는다. 못 찾으면 빈 목록.
  final List<ServiceConfig> services;

  /// 검증에 걸려 초안에서 뺀 항목과 이유(#315). 없으면 빈 목록. 예전에 저장한 분석에는 없다.
  final List<SkippedService> skipped;

  /// 환경 점검 대상 초안. 실행 항목에서 뽑는다([requirementsFor]). 확인 전에는 `popoling.yaml` 에 쓰지 않는다.
  final List<Requirement> requires;

  /// GitHub Actions 워크플로(FR-23 CI/CD). 없으면 빈 목록. 12/10 이전에 저장한 분석에는 없다.
  final List<Pipeline> pipelines;
  final Set<AnalysisSource> sources;
  final DateTime analyzedAt;

  /// 프론트엔드와 백엔드가 따로 있는가.
  bool get hasFrontAndBack =>
      parts.any((p) => p.role == PartRole.frontend) && parts.any((p) => p.role == PartRole.backend);

  /// 프로젝트 화면 머리 한 줄. 예: `React · MySQL · API 12개`
  String get headline => [...stack, if (apis.isNotEmpty) 'API ${apis.length}개'].join(' · ');

  Map<String, Object?> toMap() => {
        if (summary != null) 'summary': summary,
        'stack': stack,
        if (platforms.isNotEmpty) 'platforms': platforms,
        'parts': [for (final p in parts) p.toMap()],
        'databases': [for (final d in databases) d.toMap()],
        'externals': [for (final e in externals) e.toMap()],
        'apis': [for (final a in apis) a.toMap()],
        'services': [for (final s in services) s.toMap()],
        if (skipped.isNotEmpty) 'skipped': [for (final s in skipped) s.toMap()],
        if (requires.isNotEmpty) 'requires': [for (final r in requires) r.toMap()],
        if (pipelines.isNotEmpty) 'pipelines': [for (final p in pipelines) p.toMap()],
        'sources': [for (final s in sources) s.name],
        'analyzedAt': analyzedAt.toIso8601String(),
      };

  factory ProjectAnalysis.fromMap(Map<String, Object?> m) {
    List<Map<String, Object?>> maps(String key) => [for (final x in m[key] as List? ?? const []) (x as Map).cast<String, Object?>()];
    final services = m['services'] as List? ?? const [];
    final requires = m['requires'] as List? ?? const [];
    return ProjectAnalysis(
      summary: m['summary'] as String?,
      stack: [...(m['stack'] as List? ?? const []).cast<String>()],
      platforms: [...(m['platforms'] as List? ?? const []).cast<String>()],
      parts: [for (final x in maps('parts')) ProjectPart.fromMap(x)],
      databases: [for (final x in maps('databases')) FoundThing.fromMap(x)],
      externals: [for (final x in maps('externals')) FoundThing.fromMap(x)],
      apis: [for (final x in maps('apis')) ApiRoute.fromMap(x)],
      // 실행 항목은 popoling.yaml 과 같은 읽기 방법으로 되살린다
      services: services.isEmpty ? const [] : ProjectConfig.fromMap({'version': ProjectConfig.supportedVersion, 'services': services}).services,
      skipped: [for (final x in maps('skipped')) SkippedService.fromMap(x)],
      requires: requires.isEmpty ? const [] : ProjectConfig.fromMap({'version': ProjectConfig.supportedVersion, 'requires': requires}).requires,
      pipelines: [for (final x in maps('pipelines')) Pipeline.fromMap(x)],
      sources: {for (final s in m['sources'] as List? ?? const []) AnalysisSource.values.byName(s as String)},
      analyzedAt: DateTime.parse(m['analyzedAt'] as String),
    );
  }
}

/// 실행 항목에서 필요한 도구를 뽑는다: 로컬 명령의 첫 낱말은 명령줄 도구, Compose 가 있으면 Docker.
/// 버전은 모르니 적지 않는다(설치만 확인). `./gradlew` 처럼 프로젝트 안 스크립트와 셸(`bash -c ...`)은 뺀다.
/// 셸은 `--version` 으로 점검하면 끝나지 않거나 엉뚱하게 실행될 수 있다.
const _shells = {'sh', 'bash', 'zsh', 'fish', 'cmd', 'cmd.exe', 'powershell', 'powershell.exe', 'pwsh', 'pwsh.exe'};

List<Requirement> requirementsFor(List<ServiceConfig> services) {
  final clis = <String>{
    for (final s in services)
      if (s is ProcessService &&
          s.command.isNotEmpty &&
          !s.command.first.startsWith('.') &&
          !s.command.first.contains('/') &&
          !s.command.first.contains('\\') &&
          !_shells.contains(s.command.first.toLowerCase()))
        s.command.first,
  };
  return [
    for (final c in clis) CliRequirement(c),
    if (services.any((s) => s is ComposeService)) const DockerRequirement(),
  ];
}
