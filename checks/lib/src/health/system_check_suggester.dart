import 'dart:convert';
import 'dart:io';

import 'package:popoling_core/contracts.dart';

import 'env_port.dart';

/// [CheckSuggester] 의 진짜 구현(#308).
///
/// 포트는 popoling.yaml 의 실행 항목에서(없으면 `env`·`envFile` 의 `PORT`·`SERVER_PORT`), DB·화면 서버 여부는 등록 때 저장한 분석에서 가져오고,
/// 헬스 경로는 그 항목 폴더의 파일에 근거가 있을 때만 채운다.
class SystemCheckSuggester implements CheckSuggester {
  SystemCheckSuggester({required this.analysis, required this.http, required this.ports});

  // register 순서와 상관없게 쓸 때 읽는다.
  final ProjectAnalysisStore Function() analysis;
  final HttpProbe Function() http;
  final PortProbe Function() ports;

  static const _dbPorts = {3306, 5432, 6379, 27017};
  static const _noPort = '포트를 몰라서 채우지 못했어요.';
  static const _noPath = '헬스 경로를 못 찾았어요. 주소 뒤에 경로를 적어 주세요.';
  static const _springMoved = 'Spring 설정이 경로를 바꿔서 채우지 않았어요. 주소 뒤에 경로를 적어 주세요.';

  @override
  Future<CheckSuggestion> suggest(Project project, ServiceConfig service) async {
    final id = service.id;
    final ready = service.ready;
    if (ready is HttpReady) {
      return CheckSuggestion(
        name: '$id 헬스',
        options: [CheckConfig(name: '$id 헬스', url: ready.url, expectStatus: ready.expectStatus)],
      );
    }
    if (service is RemoteService) {
      return CheckSuggestion(name: '$id 포트', options: [
        if (ready is PortReady) CheckConfig(name: '$id 포트', port: ready.port, host: ready.host),
      ]);
    }
    var open = switch (service) {
      ProcessService(:final ports) || ComposeService(:final ports) => ports,
      RemoteService() => const <int>[],
    };
    // 포트를 따로 적지 않은 실행 항목은 실행할 때 쓰는 PORT 값에서 찾는다.
    if (open.isEmpty && service is ProcessService) open = await portsFromEnv(project.folderPath, service);
    ProjectAnalysis? found;
    try {
      found = await analysis().get(project.id);
    } catch (_) {} // 분석이 없어도 포트와 파일만으로 채운다

    // 받아 쓰는 Docker 이미지(DB·메시지 서버 등)는 웹 주소가 있는지 알 수 없어 포트만 본다. 켜져 있는데 실패로 나오지 않게.
    final folder = _folderOf(project, service, found);
    final database = _isDatabase(service, open, found);
    if (database || (service is ComposeService && folder == null)) {
      return CheckSuggestion(
        portOnly: true,
        name: '$id 포트',
        options: [for (final p in open) CheckConfig(name: '$id 포트', port: p)],
        note: open.isEmpty ? _noPort : null,
      );
    }
    final name = '$id 헬스';
    if (open.isEmpty) return CheckSuggestion(name: name, note: _noPort);

    var paths = const <String>[];
    var note = _noPath;
    var screen = false;
    if (folder != null) {
      try {
        final (rel, dir) = folder;
        (paths, note) = await _healthPaths(dir);
        screen = paths.isEmpty && note == _noPath && await _isScreen(rel, dir, found);
      } catch (_) {} // 못 읽은 폴더는 근거가 없는 것과 같다
    }
    final shown = paths.isEmpty ? const ['/'] : paths;
    return CheckSuggestion(
      name: name,
      options: [
        for (final p in open)
          for (final path in shown) CheckConfig(name: name, url: 'http://localhost:$p$path'),
      ],
      note: paths.isEmpty && !screen ? note : null,
    );
  }

  @override
  Future<ProbeResult?> tryOnce(CheckConfig check) async {
    final url = check.url;
    if (url != null) {
      if (url.contains(r'${') || !_isLocal(Uri.tryParse(url)?.host)) return null;
      return http().get(url, expectStatus: check.expectStatus);
    }
    final port = check.port;
    if (port == null || (check.host != null && !_isLocal(check.host))) return null;
    return ports().connect(port, host: check.host);
  }

  static bool _isLocal(String? host) => host == 'localhost' || host == '127.0.0.1' || host == '::1' || host == '0.0.0.0';

  /// 분석이 compose 이미지에서 DB 로 본 서비스이거나, 알려진 DB 포트를 연다.
  static bool _isDatabase(ServiceConfig service, List<int> open, ProjectAnalysis? found) {
    if (service is ComposeService) {
      final names = service.services.isEmpty ? [service.id] : service.services;
      for (final db in found?.databases ?? const <FoundThing>[]) {
        if (db.evidence.any((e) => names.any((n) => e.detail?.startsWith('$n: ') ?? false))) return true;
      }
    }
    return open.any(_dbPorts.contains);
  }

  /// 이 항목의 코드 폴더(프로젝트 기준 상대 경로, 절대 경로). 프로젝트 밖이거나 모르면 null.
  static (String, Directory)? _folderOf(Project project, ServiceConfig service, ProjectAnalysis? found) {
    final cwd = switch (service) {
      ProcessService(:final cwd) => cwd,
      // 폴더를 빌드하는 compose 항목은 이름이 그 폴더 이름이다(등록 분석의 규칙).
      ComposeService() => found?.parts.where((p) => p.path != '.' && p.path.split('/').last == service.id).firstOrNull?.path,
      RemoteService() => null,
    };
    if (cwd == null) return null;
    final root = Uri.directory(project.folderPath);
    final target = root.resolveUri(Uri.directory(cwd));
    if (!target.path.startsWith(root.path)) return null;
    final rel = target.path.substring(root.path.length).split('/').where((s) => s.isNotEmpty).map(Uri.decodeComponent).join('/');
    return (rel.isEmpty ? '.' : rel, Directory.fromUri(target));
  }

  /// (찾은 경로들, 못 찾았을 때 이유).
  static Future<(List<String>, String)> _healthPaths(Directory dir) async {
    final root = dir.uri.path;
    final found = <String>{};
    var actuator = false;
    var springMoved = false;
    var seen = 0;

    Future<void> walk(Directory d) async {
      await for (final e in d.list(followLinks: false)) {
        if (seen >= _maxFiles) return;
        final rel = e.uri.path.substring(root.length);
        final name = rel.split('/').lastWhere((s) => s.isNotEmpty, orElse: () => '');
        if (e is Directory) {
          if (!_skipDirs.contains(name)) await walk(e);
          continue;
        }
        if (e is! File) continue;
        if (_nextRoute.hasMatch(rel)) found.add('/api/health');
        final isBuild = name == 'pom.xml' || name.startsWith('build.gradle');
        final isSpringConfig = _springConfig.hasMatch(name);
        final isCode = _codeFile.hasMatch(name);
        if (!isBuild && !isSpringConfig && !isCode) continue;
        seen++;
        if (await e.length() > _maxBytes) continue;
        final text = utf8.decode(await e.readAsBytes(), allowMalformed: true);
        if (isBuild && text.contains('spring-boot-starter-actuator')) actuator = true;
        if (isSpringConfig && (_springPathKey.hasMatch(text) || _movesManagementPort(text))) springMoved = true;
        if (!isCode) continue;
        // 앞에 붙는 경로가 따로 있을 수 있는 선언(@RequestMapping)이 있는 파일은 믿지 않는다.
        if ((name.endsWith('.java') || name.endsWith('.kt')) && text.contains('@RequestMapping')) continue;
        for (final m in _route.allMatches(text)) {
          found.add(m.group(1)!);
        }
        // 라우터 없이 `req.url === '/health'` 로 직접 가르는 서버. 헬스 이름과 정확히 같을 때만 믿는다.
        for (final m in _directCompare.allMatches(text)) {
          found.add(m.group(1)!);
        }
      }
    }

    await walk(dir);
    if (springMoved) return (const <String>[], _springMoved);
    if (actuator) return (const ['/actuator/health'], _noPath);
    return (found.toList()..sort(), _noPath);
  }

  /// `management.server.port` 가 있는가. properties 의 점 표기와 yml 의 들여쓰기를 같이 본다.
  static bool _movesManagementPort(String text) {
    final parents = <(int, String)>[];
    for (final line in const LineSplitter().convert(text)) {
      final m = _configKey.firstMatch(line);
      if (m == null) continue;
      final indent = m.group(1)!.length;
      parents.removeWhere((p) => p.$1 >= indent);
      parents.add((indent, m.group(2)!));
      if (parents.map((p) => p.$2).join('.') == 'management.server.port') return true;
    }
    return false;
  }

  /// 헬스 경로가 따로 없는 화면 서버는 첫 주소로 확인한다.
  static Future<bool> _isScreen(String rel, Directory dir, ProjectAnalysis? found) async {
    if (found?.parts.any((p) => p.path == rel && p.role == PartRole.frontend) ?? false) return true;
    final package = File.fromUri(dir.uri.resolve('package.json'));
    if (!await package.exists()) return false;
    return RegExp(r'"(?:vite|next|react-scripts)"\s*:').hasMatch(await package.readAsString());
  }

  static const _maxFiles = 500;
  static const _maxBytes = 200 * 1024;
  static const _skipDirs = {'.git', '.dart_tool', '.gradle', '.next', '.venv', 'venv', 'node_modules', 'build', 'dist', 'target', 'out', '__pycache__', 'test', 'tests', '__tests__'};
  static final _codeFile = RegExp(r'\.(?:js|mjs|cjs|ts|py|java|kt)$');
  static final _springConfig = RegExp(r'^application(?:-[\w-]+)?\.(?:properties|ya?ml)$');
  static final _configKey = RegExp(r'^( *)([A-Za-z][\w.-]*)\s*[:=]');
  static final _springPathKey = RegExp(r'context-?path|base-?path|servlet\.path|path-mapping', caseSensitive: false);
  static final _nextRoute = RegExp(r'^(?:src/)?(?:app/api/health/route|pages/api/health)\.[jt]s$');
  // 어디에 붙는지 아는 선언만: app·server·fastify 에 바로 건 GET 과 Spring 의 @GetMapping. router 는 앞 경로를 몰라 뺀다.
  static final _directCompare = RegExp(
    r'''(?:\b(?:req|request)\.(?:url|path)|\bpathname)\s*={2,3}\s*['"`](/health(?:z|check|-check)?)/?['"`]''',
  );
  static final _route = RegExp(
    r'''(?:\b(?:app|server|fastify)\.(?:get|route)|@GetMapping)\(\s*(?:value\s*=\s*)?['"`](/(?:api/)?(?:health|healthz|healthcheck|health-check))/?['"`]''',
  );
}
