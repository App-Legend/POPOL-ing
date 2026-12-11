import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';

import 'ai_sender.dart';
import 'api_key_store.dart';
import 'messages.dart';
import 'redact.dart';
import 'reply_json.dart';

/// AI-01 프로젝트 파악(기획서 v1.5, #157). 규칙 분석(FR-23)이 못 찾은 구조·API 목록·실행 방법을 AI 로 채운다.
///
/// - 보낼 파일은 C 의 규칙 검사([ProjectScan])가 고른 것(설정·시작·큰 파일)에 루트 README 를 더해 최대 [maxUnderstandingFiles] 개.
///   규칙 검사가 `.env`·`.gitignore` 대상을 빼 주므로 그대로 따른다.
/// - 비밀값처럼 보이는 줄은 내 가리기 규칙과 규칙 검사 위치 중 하나라도 걸리면 `●●●` 로 바꾼다(AI-04 와 같게).
/// - [보내기] 를 누르기 전에는 아무것도 보내지 않는다. 취소·오류·못 읽은 답이면 null(오류는 화면 아래에 알린다).
/// - 실행 방법은 돌려주기만 한다. 저장은 부르는 쪽(A)이 [실행 방법 확인] 창을 거쳐 한다.
class GeminiProjectAnalyzer implements AiProjectAnalyzer {
  GeminiProjectAnalyzer(
      {required this.client, required this.projects, required this.scan, this.keys, this.envSecrets, this.clock, this.readText = _readFile});

  final LlmClient client;
  final ProjectRepository projects;
  final ProjectScan scan;
  final ApiKeyStore? keys;

  /// 그 프로젝트 `.env` 값(#225). 값이 든 줄을 가린다. 없으면 API 키와 줄 모양으로만 가린다.
  final ProjectSecrets? envSecrets;
  final DateTime Function()? clock;

  /// 파일 글을 읽는다. 없거나 못 읽으면 null. 테스트에서 바꿔 끼운다.
  final Future<String?> Function(String path) readText;

  static Future<String?> _readFile(String path) async {
    try {
      final file = File(path);
      return await file.exists() ? await file.readAsString() : null;
    } on Object {
      return null;
    }
  }

  @override
  Future<ProjectAnalysis?> analyze(BuildContext context, String folderPath, ProjectAnalysis base) async {
    void tell(String text) {
      if (context.mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
    }

    final project = (await projects.listProjects()).where((p) => _samePath(p.folderPath, folderPath)).firstOrNull;
    if (project == null) {
      tell('등록한 프로젝트에서만 AI로 파악할 수 있어요.');
      return null;
    }
    ScanReport? report;
    try {
      report = await scan.scan(project.id);
    } on Object {
      report = null; // 규칙 검사를 못 해도 README 만으로 해 본다
    }
    final readme = await _readme(folderPath);
    final files = [
      ?readme,
      for (final f in report?.filesToSend ?? const <ScanFile>[]) (f.path, f.text),
    ].take(maxUnderstandingFiles).toList();
    if (files.isEmpty) {
      tell('보낼 파일을 찾지 못해 AI로 파악할 수 없어요. 프로젝트 폴더가 그대로 있는지 확인해 주세요.');
      return null;
    }
    if (!context.mounted) return null;

    final prepared = prepareUnderstanding(
      files,
      base,
      secrets: [?await keys?.read(), ...await envValuesOf(envSecrets, project.id)],
      hideLines: {for (final s in report?.secretLines ?? const <SecretLine>[]) '$s'},
    );
    final String? reply;
    try {
      if (!context.mounted) return null;
      reply = await AiSender(client, keys: keys).send(
        context,
        requestName: 'AI 프로젝트 파악',
        content: prepared.content,
        system: understandingSystem,
        notes: const ['보낼 파일은 앱이 규칙으로 최대 5개까지 골라요. 비밀값처럼 보이는 줄은 ●●●로 바꿔 보내요.', '받은 실행 방법은 [실행 방법 확인]을 거쳐야 저장돼요.'],
        notSent: '.env처럼 비밀값만 담은 파일, API 키, node_modules·build 폴더, 고르지 않은 나머지 파일',
      );
    } on LlmException catch (e) {
      final text = llmErrorText(e.failure);
      tell('${text.title}. ${text.body}');
      return null;
    }
    if (reply == null) return null;
    final ai = parseUnderstanding(reply);
    if (ai == null) {
      tell('AI 답을 읽지 못했어요. 다시 해 주세요.');
      return null;
    }
    return mergeUnderstanding(base, ai, (clock ?? DateTime.now)());
  }

  static bool _samePath(String a, String b) {
    String norm(String p) => p.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
    return Platform.isWindows ? norm(a).toLowerCase() == norm(b).toLowerCase() : norm(a) == norm(b);
  }

  /// 루트 README(앞 [_readmeLines] 줄). 없으면 null.
  Future<(String, String)?> _readme(String folderPath) async {
    for (final name in const ['README.md', 'README.MD', 'readme.md', 'README']) {
      final text = await readText('$folderPath${Platform.pathSeparator}$name');
      if (text != null) return (name, text.split('\n').take(_readmeLines).join('\n'));
    }
    return null;
  }

  static const _readmeLines = 200;
}

/// AI-01 로 보낼 파일 수의 상한(기획서 AI-01).
const maxUnderstandingFiles = 5;

/// 보내기 직전 모양: 확인 창 미리보기와 보낼 글이 같다.
class PreparedUnderstanding {
  const PreparedUnderstanding({required this.content, required this.files, required this.hiddenAt});

  final String content;
  final List<String> files;

  /// 가린 곳의 `경로:줄`.
  final List<String> hiddenAt;
}

/// 파일과 규칙 결과로 보낼 글을 만든다. 맨 위에 보낼 파일과 가린 곳을 적어 확인 창에서 먼저 보이게 한다.
PreparedUnderstanding prepareUnderstanding(List<(String, String)> files, ProjectAnalysis base,
    {Iterable<String> secrets = const [], Set<String> hideLines = const {}}) {
  final hiddenAt = <String>[];
  final body = StringBuffer();
  final known = [
    if (base.stack.isNotEmpty) '스택 ${base.stack.join(', ')}',
    if (base.databases.isNotEmpty) 'DB ${base.databases.map((d) => d.name).join(', ')}',
    if (base.externals.isNotEmpty) '외부 연결 ${base.externals.map((d) => d.name).join(', ')}',
    'API ${base.apis.length}개',
    base.services.isEmpty ? '실행 방법 못 찾음' : '실행 항목 ${base.services.map((s) => s.id).join(', ')}',
  ];
  body.writeln('[규칙으로 찾은 것] ${known.join(' / ')}');
  for (final (path, text) in files) {
    body.writeln('=== $path ===');
    for (final (i, line) in text.split('\n').indexed) {
      if (hideLines.contains('$path:${i + 1}') || redactSecrets(line, secrets: secrets).count > 0) {
        hiddenAt.add('$path:${i + 1}');
        body.writeln('${i + 1}: ●●●');
      } else {
        body.writeln('${i + 1}: $line');
      }
    }
  }
  final names = [for (final (path, _) in files) path];
  return PreparedUnderstanding(
    content: [
      '[보낼 파일 ${names.length}개] ${names.join(', ')}',
      '[가린 비밀값 ${hiddenAt.length}곳] ${hiddenAt.isEmpty ? '없음' : hiddenAt.join(', ')}',
      body.toString(),
    ].join('\n'),
    files: names,
    hiddenAt: hiddenAt,
  );
}

/// AI 에 주는 지시. 답은 JSON 하나로만 받는다.
const understandingSystem = '너는 개인 프로젝트의 구조를 파악하는 도우미다. 받은 파일과 [규칙으로 찾은 것]만 근거로, 규칙이 놓친 것을 채운다. '
    '추측이 필요한 것은 넣지 않는다. ●●● 는 가린 비밀값이니 내용을 짐작하지 않는다. 포트는 파일에 숫자로 적혀 있을 때만 넣는다. '
    '답은 다른 글 없이 JSON 하나: {"summary":"한 줄 설명(한국어)","stack":["React"],'
    '"databases":[{"name":"MySQL","evidence":"근거 파일 경로"}],"externals":[{"name":"AWS S3","evidence":"경로"}],'
    '"apis":[{"method":"GET","path":"/api/users","evidence":"경로"}],'
    '"services":[{"id":"web","type":"process","cwd":"frontend","command":["npm","run","dev"],"ports":[5173],"dependsOn":["api"]}]}. '
    'services 의 command 는 셸 없이 실행할 인자 배열, cwd 는 프로젝트 폴더 기준 상대 경로. 실행 방법을 모르면 services 를 빈 배열로.';

/// AI 가 채워 준 것.
class AiUnderstanding {
  const AiUnderstanding({this.summary, this.stack = const [], this.databases = const [], this.externals = const [], this.apis = const [], this.services = const []});

  final String? summary;
  final List<String> stack;
  final List<FoundThing> databases;
  final List<FoundThing> externals;
  final List<ApiRoute> apis;

  /// 모양이 맞는 실행 항목 초안. 틀리면 빈 목록.
  final List<ServiceConfig> services;
}

/// AI 답을 읽는다. JSON 이 아니면 null. 근거에는 `AI` 를 붙인다.
AiUnderstanding? parseUnderstanding(String reply) {
  try {
    final json = replyJson(reply);
    if (json == null) return null;
    List<Map<Object?, Object?>> maps(String key) => [for (final x in json[key] as List? ?? const []) if (x is Map) x];
    Evidence evidence(Object? path) => Evidence(path: path is String && path.isNotEmpty ? path : '(AI)', detail: 'AI');
    FoundThing thing(Map<Object?, Object?> m) => FoundThing(name: '${m['name']}', evidence: [evidence(m['evidence'])]);
    List<ServiceConfig> services() {
      final list = json['services'];
      if (list is! List || list.isEmpty) return const [];
      try {
        return ProjectConfig.fromMap({'version': ProjectConfig.supportedVersion, 'services': list}).services;
      } on Object {
        return const []; // 모양이 틀린 초안은 버린다. 사용자가 [직접 적기]로 할 수 있다.
      }
    }

    return AiUnderstanding(
      summary: json['summary'] is String && (json['summary'] as String).trim().isNotEmpty ? (json['summary'] as String).trim() : null,
      stack: [for (final s in json['stack'] as List? ?? const []) if (s is String && s.trim().isNotEmpty) s.trim()],
      databases: [for (final m in maps('databases')) if (m['name'] is String) thing(m)],
      externals: [for (final m in maps('externals')) if (m['name'] is String) thing(m)],
      apis: [
        for (final m in maps('apis'))
          if (m['method'] is String && m['path'] is String) ApiRoute(method: (m['method'] as String).toUpperCase(), path: m['path'] as String, evidence: evidence(m['evidence'])),
      ],
      services: services(),
    );
  } on Object {
    return null;
  }
}

/// 규칙 결과([base])에 AI 결과를 더한다. 같은 이름(대소문자 무시)·같은 API 는 하나로 두고 규칙 쪽을 남긴다.
/// 실행 방법은 규칙이 못 찾았을 때만 AI 초안을 쓴다(규칙 결과가 더 확실해서).
ProjectAnalysis mergeUnderstanding(ProjectAnalysis base, AiUnderstanding ai, DateTime at) {
  List<String> names(List<String> a, List<String> b) {
    final seen = {for (final x in a) x.toLowerCase()};
    return [...a, for (final x in b) if (seen.add(x.toLowerCase())) x];
  }

  List<FoundThing> things(List<FoundThing> a, List<FoundThing> b) {
    final seen = {for (final x in a) x.name.toLowerCase()};
    return [...a, for (final x in b) if (seen.add(x.name.toLowerCase())) x];
  }

  final apiSeen = {for (final r in base.apis) '${r.method} ${r.path}'};
  final services = base.services.isNotEmpty ? base.services : ai.services;
  return ProjectAnalysis(
    summary: base.summary ?? ai.summary,
    stack: names(base.stack, ai.stack),
    parts: base.parts,
    databases: things(base.databases, ai.databases),
    externals: things(base.externals, ai.externals),
    apis: [...base.apis, for (final r in ai.apis) if (apiSeen.add('${r.method} ${r.path}')) r],
    services: services,
    skipped: base.services.isNotEmpty ? base.skipped : const [], // AI 가 새로 준 실행 항목이면 규칙이 뺀 항목 안내는 맞지 않는다
    requires: requirementsFor(services),
    pipelines: base.pipelines, // 워크플로는 규칙만 찾는다
    sources: {...base.sources, AnalysisSource.ai},
    analyzedAt: at,
  );
}
