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
    final ids = {
      for (final MapEntry(:key, :value) in services.entries)
        if (!skipped(key, value)) '$key': uniqueId('$key'.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '-')),
    };
    for (final MapEntry(:key, :value) in services.entries) {
      final svc = value is Map ? value : const {};
      final build = svc['build'] is Map ? (svc['build'] as Map)['context'] : svc['build'];
      // 끝나는 서비스도 Docker 안에서 도니 그 폴더를 로컬로 또 띄우지 않는다. 프로필 서비스는 기본으로 안 뜨니 로컬 명령을 막지 않는다.
      if (build is String && !(svc['profiles'] is List && (svc['profiles'] as List).isNotEmpty)) dockerDirs.add(_join(dir, build));
      if (skipped(key, value)) continue;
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
  final waitFor = [for (final c in composes) c.id];
  final processes = <ServiceConfig>[];
  for (final part in parts) {
    if (dockerDirs.contains(part.path)) continue;
    final plan = await _plan(r, part);
    if (plan == null) continue;
    final (command, port) = plan;
    final base = part.path != '.' ? part.path : switch (part.role) { PartRole.frontend => 'web', PartRole.backend => 'api', _ => 'app' };
    processes.add(ProcessService(
      id: uniqueId(base),
      command: command,
      cwd: part.path,
      ports: [?port],
      dependsOn: waitFor,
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
      if (await r.exists(at('gradlew'))) return (['./gradlew', 'bootRun'], port);
      if (await r.exists(at('mvnw'))) return (['./mvnw', 'spring-boot:run'], port);
      return null;
    default: // Python
      if (await r.exists(at('manage.py'))) return (['python', 'manage.py', 'runserver'], 8000);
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
            Map() => int.tryParse('${p['published']}'),
            String() when p.split(':').length >= 2 => int.tryParse((p.split(':')..removeLast()).last),
            _ => null,
          } case final int port when port >= 1 && port <= 65535)
            port,
    ];
