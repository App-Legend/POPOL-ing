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

  final composes = [
    for (final file in await findComposeFiles(r, parts)) ComposeService(id: uniqueId('db'), file: './$file', ready: const ComposeHealthyReady()),
  ];
  final waitFor = [for (final c in composes) c.id];
  final processes = <ServiceConfig>[];
  for (final part in parts) {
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
      ready: port == null ? const NoneReady() : PortReady(port: port),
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
      return part.stack.contains('Flutter') ? (['flutter', 'run'], null) : null;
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
