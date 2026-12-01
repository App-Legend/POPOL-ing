import 'package:popoling_core/models.dart';

import 'folder_reader.dart';
import 'found_collector.dart';
import 'parts_rule.dart';

/// Compose 파일 이름. Docker 가 고르는 순서다(한 폴더에 여럿이면 앞의 것만 읽는다).
const composeFiles = ['compose.yaml', 'compose.yml', 'docker-compose.yaml', 'docker-compose.yml'];

/// 종류를 모르는 DB 를 쓸 때 이름.
const unknownDatabase = 'DB 사용(종류 모름)';

const _images = {'mysql': 'MySQL', 'mariadb': 'MariaDB', 'postgres': 'PostgreSQL', 'mongo': 'MongoDB', 'redis': 'Redis'};

const _drivers = {
  'MySQL': ['mysql2', 'mysql-connector', 'mysqlclient', 'pymysql'],
  'PostgreSQL': ['pg', 'postgresql', 'psycopg2', 'psycopg'],
  'MongoDB': ['mongoose', 'mongodb', 'pymongo'],
  'Redis': ['redis', 'ioredis'],
  'SQLite': ['sqlite3', 'sqlite'],
};

/// DB 를 쓴다는 것만 알려 주는 라이브러리(ORM).
const _orms = ['prisma', 'typeorm', 'sequelize', 'spring-boot-starter-data-jpa', 'sqlalchemy'];

/// 이 폴더와 부분 폴더의 Compose 파일 상대 경로들. 폴더마다 Docker 가 읽는 첫 파일 하나.
Future<List<String>> findComposeFiles(FolderReader r, List<ProjectPart> parts) async {
  final found = <String>[];
  for (final dir in {'.', ...parts.map((p) => p.path)}) {
    for (final f in composeFiles) {
      if (await r.exists(inPart(dir, f))) {
        found.add(inPart(dir, f));
        break;
      }
    }
  }
  return found;
}

/// Compose 이미지와 의존성으로 DB 를 찾는다. 같은 DB 는 하나로 합친다.
Future<List<FoundThing>> findDatabases(FolderReader r, List<ProjectPart> parts) async {
  final found = FoundCollector();
  for (final file in await findComposeFiles(r, parts)) {
    final doc = await r.yaml(file);
    if (doc is! Map || doc['services'] is! Map) continue;
    for (final service in (doc['services'] as Map).values) {
      if (service is! Map || service['image'] is! String) continue;
      final image = service['image'] as String;
      final base = image.split(':').first.split('/').last;
      if (_images[base] case final String name) found.add(name, Evidence(path: file, detail: image));
    }
  }
  final orms = <Evidence>[];
  for (final part in parts) {
    final deps = await partDependencies(r, part.path);
    for (final MapEntry(key: name, value: drivers) in _drivers.entries) {
      for (final d in drivers) {
        if (deps.has(d)) found.add(name, Evidence(path: part.evidence.path, detail: deps.found(d)));
      }
    }
    for (final o in _orms) {
      if (deps.has(o)) orms.add(Evidence(path: part.evidence.path, detail: deps.found(o)));
    }
  }
  // ORM 만 있으면 종류를 모르고, 종류를 알면 그 근거로 붙인다
  for (final e in orms) {
    found.add(found.isEmpty ? unknownDatabase : found.names.first, e);
  }
  return found.toList();
}
