import 'package:popoling_core/models.dart';

import 'folder_reader.dart';
import 'parts_rule.dart';

const _specFiles = ['openapi.yaml', 'openapi.yml', 'openapi.json', 'swagger.yaml', 'swagger.json'];
const _methods = ['get', 'post', 'put', 'patch', 'delete'];

/// 한 번에 보여 줄 API 최대 개수.
const maxApis = 200;

/// OpenAPI·Swagger 파일의 paths 를 API 목록으로 읽는다. 파일이 없거나 깨졌으면 빈 목록.
Future<List<ApiRoute>> findApis(FolderReader r, List<ProjectPart> parts) async {
  final routes = <String, ApiRoute>{};
  for (final part in {'.', ...parts.map((p) => p.path)}) {
    for (final dir in [part, inPart(part, 'docs'), inPart(part, 'src/main/resources')]) {
      for (final f in _specFiles) {
        final rel = inPart(dir, f);
        final doc = f.endsWith('.json') ? await r.json(rel) : await r.yaml(rel);
        if (doc is! Map || doc['paths'] is! Map) continue;
        for (final MapEntry(key: path, value: ops) in (doc['paths'] as Map).entries) {
          if (path is! String || ops is! Map) continue;
          for (final m in _methods) {
            if (ops.containsKey(m)) routes.putIfAbsent('$m $path', () => ApiRoute(method: m.toUpperCase(), path: path, evidence: Evidence(path: rel)));
          }
        }
      }
    }
  }
  final list = routes.values.toList()
    ..sort((a, b) {
      final byPath = a.path.compareTo(b.path);
      return byPath != 0 ? byPath : _methods.indexOf(a.method.toLowerCase()).compareTo(_methods.indexOf(b.method.toLowerCase()));
    });
  return list.take(maxApis).toList();
}
