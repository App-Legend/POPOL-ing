import 'package:popoling_core/models.dart';

import 'database_rule.dart';
import 'folder_reader.dart';
import 'parts_rule.dart';

/// 실행 항목 초안을 만든다. Compose 를 먼저 두고 나머지 항목이 그걸 기다린다. 명령은 인자 배열로만.
Future<List<ServiceConfig>> findServices(FolderReader r, List<ProjectPart> parts) async {
  final ids = <String>{};
  String uniqueId(String base) {
    var id = base;
    for (var n = 2; ids.contains(id); n++) {
      id = '$base-$n';
    }
    ids.add(id);
    return id;
  }

  final composes = <ComposeService>[];
  final dockerDirs = <String>{}; // Compose 가 build 하는 폴더. 같은 폴더를 로컬 명령으로 또 띄우면 포트가 겹친다
  final partPaths = {for (final p in parts) p.path};
  final appComposes = <String>{}; // 부분 폴더를 빌드하는 Compose 항목(앱). DB·도구와 달리 로컬 항목이 늘 기다리지는 않는다
  for (final file in await findComposeFiles(r, parts)) {
    final doc = await r.yaml(file);
    final services = doc is Map ? doc['services'] : null;
    if (services is! Map || services.isEmpty) {
      composes.add(ComposeService(id: uniqueId('docker'), file: './$file', ready: const ComposeHealthyReady()));
      continue;
    }
    final dir = file.contains('/') ? file.substring(0, file.lastIndexOf('/')) : '.';
    // 항목으로 만들지 않는 서비스:
    // - 다른 서비스가 끝나기를 기다리는(service_completed_successfully) 한 번 돌고 끝나는 서비스(migrate 등).
    //   준비 완료가 될 수 없어 [전체 실행]이 시간 초과로 실패한다. 기다리는 서비스를 띄우면 Compose 가 알아서 돌린다.
    // - profiles 가 붙은 서비스. 프로필을 켜야만 뜨는 선택용이다.
    final oneShots = {
      for (final svc in services.values)
        if (svc is Map && svc['depends_on'] is Map)
          for (final MapEntry(:key, :value) in (svc['depends_on'] as Map).entries)
            if (value is Map && value['condition'] == 'service_completed_successfully') '$key',
    };
    bool skipped(Object? name, Object? svc) => oneShots.contains('$name') || (svc is Map && svc['profiles'] is List && (svc['profiles'] as List).isNotEmpty);
    String? builtDir(Object? svc) {
      if (svc is! Map) return null;
      final build = svc['build'] is Map ? (svc['build'] as Map)['context'] : svc['build'];
      return build is String ? _join(dir, build) : null;
    }

    // 부분 폴더를 빌드하는 항목은 그 폴더 이름으로 짓는다(구조 탭이 그 폴더 상자에 잇는다. Compose 서비스 이름은 services 에 그대로).
    // 한 폴더를 여럿이 빌드하면 어느 쪽이 그 폴더인지 몰라 이름을 그대로 둔다.
    final builders = <String, List<String>>{};
    for (final MapEntry(:key, :value) in services.entries) {
      if (skipped(key, value)) continue;
      if (builtDir(value) case final d? when d != '.' && partPaths.contains(d)) (builders[d] ??= []).add('$key');
    }
    final folderOf = {for (final MapEntry(key: d, value: keys) in builders.entries) if (keys.length == 1) keys.single: d};
    final ids = {
      for (final MapEntry(:key, :value) in services.entries)
        if (!skipped(key, value)) '$key': uniqueId((folderOf['$key']?.split('/').last ?? '$key').replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '-')),
    };
    for (final MapEntry(:key, :value) in services.entries) {
      final svc = value is Map ? value : const {};
      final built = builtDir(svc);
      // 끝나는 서비스도 Docker 안에서 도니 그 폴더를 로컬로 또 띄우지 않는다. 프로필 서비스는 기본으로 안 뜨니 로컬 명령을 막지 않는다.
      if (built != null && !(svc['profiles'] is List && (svc['profiles'] as List).isNotEmpty)) dockerDirs.add(built);
      if (skipped(key, value)) continue;
      if (built != null && partPaths.contains(built)) appComposes.add(ids['$key']!);
      final deps = svc['depends_on'];
      final ports = _hostPorts(svc['ports']);
      composes.add(ComposeService(
        id: ids['$key']!,
        file: './$file',
        services: ['$key'],
        ports: ports,
        dependsOn: [for (final d in deps is Map ? deps.keys : deps is List ? deps : const []) ?ids['$d']],
        ready: const ComposeHealthyReady(), // Docker 가 포트를 먼저 열어 두어 포트 열림으로는 준비를 알 수 없다
      ));
    }
  }
  // 로컬 항목은 Compose 의 DB·도구를 먼저 기다린다. 부분 폴더를 빌드하는 Compose 항목(앱)은 부르는 근거가 있을 때만 기다린다.
  // dependsOn 은 구조 탭에서 부분 → 부분 선이 되므로, 근거 없이 넣으면 틀린 선이 생긴다.
  final waitFor = [for (final c in composes) if (!appComposes.contains(c.id)) c.id];
  final planned = <(ProjectPart, String, List<String>, int?)>[];
  for (final part in parts) {
    if (dockerDirs.contains(part.path)) continue;
    final plan = await _plan(r, part);
    if (plan == null) continue;
    final (command, port) = plan;
    // 항목 이름은 영문·숫자·-·_ 만 쓸 수 있어 폴더 경로의 마지막 이름만 쓴다(`Backend/node_server` → `node_server`)
    final base = part.path != '.' ? part.path.split('/').last.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '-') : switch (part.role) { PartRole.frontend => 'web', PartRole.backend => 'api', _ => 'app' };
    planned.add((part, uniqueId(base), command, port));
  }
  // 포트 → 그 포트를 여는 항목. 화면이 그 포트를 부르면(proxy·API 주소) 그 항목을 기다린다.
  final openedBy = <int, String>{
    for (final c in composes)
      for (final p in c.ports) p: c.id,
    for (final (_, id, _, port) in planned) ?port: id,
  };
  final processes = <ServiceConfig>[];
  for (final (part, id, command, port) in planned) {
    // 부르는 포트는 화면(프론트엔드)에서만 본다. 서버의 .env.example 에 화면 주소(로그인 뒤 돌아올 주소 등)가 있으면
    // 서버 → 화면 선이 생기고, 화면 → 서버와 겹쳐 순환이 되면 검증에서 두 항목이 다 빠졌다(#285 리뷰).
    final calls = part.role != PartRole.frontend
        ? const <String>{}
        : {
            for (final p in await _calledPorts(r, part.path))
              if (openedBy[p] case final target? when p != port && target != id && !waitFor.contains(target)) target,
          };
    processes.add(ProcessService(
      id: id,
      command: command,
      cwd: part.path,
      ports: [?port],
      dependsOn: [...waitFor, ...calls],
      ready: port != null
          ? PortReady(port: port)
          // flutter run 은 켜진 뒤에도 빌드가 남아 있다. 이 문구는 앱이 뜬 뒤에 나온다. 첫 빌드는 오래 걸려 10분을 기다린다.
          : command.first == 'flutter'
              ? const LogReady(pattern: 'Flutter run key commands', timeout: Duration(minutes: 10))
              : const NoneReady(),
    ));
  }
  return [...composes, ...processes];
}

/// 화면 폴더 [dir] 이 부르는 내 컴퓨터 서버 포트: Vite 설정의 proxy, package.json 의 "proxy"(Create React App),
/// .env.example 의 API 주소(이름에 API 가 들어간 변수). 값은 예시 파일에서만 읽는다(.env 는 읽지 않는다).
Future<Set<int>> _calledPorts(FolderReader r, String dir) async {
  final local = RegExp(r'https?://(?:localhost|127\.0\.0\.1|0\.0\.0\.0):(\d{2,5})');
  Iterable<int> ports(String text) => local.allMatches(text).map((m) => int.parse(m.group(1)!));
  final found = <int>{};
  for (final name in const ['vite.config.ts', 'vite.config.js', 'vite.config.mts', 'vite.config.mjs', 'vite.config.cjs']) {
    final text = await r.text(inPart(dir, name));
    if (text != null && text.contains('proxy')) found.addAll(ports(text));
  }
  if ((await r.json(inPart(dir, 'package.json')))?['proxy'] case final String proxy) found.addAll(ports(proxy));
  final apiVar = RegExp(r'^\s*[A-Za-z0-9_]*API[A-Za-z0-9_]*\s*=');
  for (final name in const ['.env.example', '.env.sample']) {
    for (final line in (await r.text(inPart(dir, name)))?.split('\n') ?? const <String>[]) {
      if (apiVar.hasMatch(line)) found.addAll(ports(line));
    }
  }
  return found;
}

/// 부분 하나의 (명령, 포트). 실행 방법을 모르면 null.
Future<(List<String>, int?)?> _plan(FolderReader r, ProjectPart part) async {
  String at(String name) => inPart(part.path, name);
  final file = part.evidence.path.split('/').last;
  switch (file) {
    case 'package.json':
      final scripts = (await r.json(at('package.json')))?['scripts'];
      if (scripts is! Map) return null;
      final name = scripts['dev'] is String ? 'dev' : scripts['start'] is String ? 'start' : null;
      if (name == null) return null;
      final pm = await r.exists(at('pnpm-lock.yaml')) ? 'pnpm' : await r.exists(at('yarn.lock')) ? 'yarn' : 'npm';
      final script = scripts[name] as String;
      final flag = RegExp(r'(?:--port[ =]|-p )(\d+)').firstMatch(script);
      final port = flag != null
          ? int.parse(flag.group(1)!)
          : part.stack.contains('Next.js') ? 3000 : part.stack.contains('Vite') && name == 'dev' ? 5173 : null;
      return (name == 'dev' ? [pm, 'run', 'dev'] : [pm, 'start'], port);
    case 'pubspec.yaml':
      return part.role == PartRole.app ? (['flutter', 'run'], null) : null;
    case 'pom.xml' || 'build.gradle' || 'build.gradle.kts':
      final port = part.stack.contains('Spring Boot') ? 8080 : null;
      // 래퍼는 부분 폴더에 있거나, 여러 부분을 묶는 위 폴더(프로젝트 맨 위까지)에 있다. 명령은 부분 폴더에서 실행되니 `../` 로 찾아간다
      final segs = part.path == '.' ? const <String>[] : part.path.split('/');
      for (var up = 0; up <= segs.length; up++) {
        final dir = segs.length == up ? '.' : segs.sublist(0, segs.length - up).join('/');
        final prefix = up == 0 ? './' : '../' * up;
        if (await r.exists(inPart(dir, 'gradlew'))) return (['${prefix}gradlew', 'bootRun'], port);
        if (await r.exists(inPart(dir, 'mvnw'))) return (['${prefix}mvnw', 'spring-boot:run'], port);
      }
      return null;
    default: // Python
      if (await r.exists(at('manage.py'))) return (['python', 'manage.py', 'runserver'], 8000);
      // FastAPI 는 `app = FastAPI(...)` 만 있고 서버를 켜는 줄이 없는 경우가 많다. python 으로 돌리면 바로 끝나니 uvicorn 으로 켠다.
      if (part.stack.contains('FastAPI')) {
        for (final (file, module) in const [('main.py', 'main'), ('app/main.py', 'app.main')]) {
          final text = await r.text(at(file)) ?? '';
          final variable = RegExp(r'^(\w+)\s*=\s*FastAPI\(', multiLine: true).firstMatch(text)?.group(1);
          if (variable != null && !text.contains('uvicorn.run')) return (['python', '-m', 'uvicorn', '$module:$variable'], 8000);
        }
      }
      for (final f in ['main.py', 'app.py']) {
        if (await r.exists(at(f))) return (['python', f], null);
      }
      return null;
  }
}

/// Compose 파일 폴더 기준 build 경로를 프로젝트 기준 부분 경로(`backend`, 루트는 `.`)로.
String _join(String dir, String path) {
  final segs = <String>[];
  for (final seg in '$dir/$path'.split('/')) {
    if (seg == '..' && segs.isNotEmpty) {
      segs.removeLast();
    } else if (seg.isNotEmpty && seg != '.') {
      segs.add(seg);
    }
  }
  return segs.isEmpty ? '.' : segs.join('/');
}

/// Compose `ports` 에서 내 컴퓨터 쪽 포트. 확실한 것만: `"8080:80"`·`"127.0.0.1:8080:80/tcp"`·`{published: 8080}`.
/// 컨테이너 포트만 적었거나(`"3000"`) 변수·범위면 뺀다.
List<int> _hostPorts(Object? ports) => [
      if (ports is List)
        for (final p in ports)
          if (switch (p) {
            Map() => int.tryParse(_envDefaults('${p['published']}')),
            String() when _envDefaults(p).split(':').length >= 2 => int.tryParse((_envDefaults(p).split(':')..removeLast()).last),
            _ => null,
          } case final int port when port >= 1 && port <= 65535)
            port,
    ];

/// Compose 변수 `${이름:-기본값}`·`${이름-기본값}` 은 기본값으로, 기본값이 없는 변수는 빈칸으로 바꾼다(그 포트는 모른다).
String _envDefaults(String s) => s.replaceAllMapped(RegExp(r'\$\{[A-Za-z_][A-Za-z0-9_]*(?::?-([^}]*))?\}'), (m) => m.group(1) ?? '');
