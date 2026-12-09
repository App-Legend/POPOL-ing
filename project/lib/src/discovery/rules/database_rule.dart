import 'package:popoling_core/models.dart';

import 'folder_reader.dart';
import 'found_collector.dart';
import 'parts_rule.dart';

/// Compose 파일 이름. Docker 가 고르는 순서다(한 폴더에 여럿이면 앞의 것만 읽는다).
const composeFiles = ['compose.yaml', 'compose.yml', 'docker-compose.yaml', 'docker-compose.yml'];

/// 종류를 모르는 DB 를 쓸 때 이름.
const unknownDatabase = 'DB 사용(종류 모름)';

/// Compose 이미지 이름(마지막 조각, 태그 뺌) → DB. 이름이 정확히 같을 때만 본다.
/// "이름에 들어 있으면"으로 넓히면 관리 화면·모니터링 도구(mongo-express, redis-commander, postgres-exporter)까지 DB 로 잡힌다.
const _images = {
  'mysql': 'MySQL',
  'mysql-server': 'MySQL',
  'mariadb': 'MariaDB',
  'postgres': 'PostgreSQL',
  'postgresql': 'PostgreSQL', // bitnami/postgresql
  'postgis': 'PostgreSQL',
  'pgvector': 'PostgreSQL',
  'timescaledb': 'PostgreSQL',
  'mongo': 'MongoDB',
  'mongodb': 'MongoDB', // bitnami/mongodb
  'mongodb-community-server': 'MongoDB',
  'redis': 'Redis',
  'redis-stack': 'Redis',
  'redis-stack-server': 'Redis',
};

/// `localhost:5000/bitnami/postgresql:16`·`postgres@sha256:…` → `postgresql`·`postgres`. 레지스트리 주소의 `:포트`에서 자르지 않게 마지막 조각부터 본다.
String _imageName(String image) => image.split('/').last.split('@').first.split(':').first.toLowerCase();

const _drivers = {
  'MySQL': ['mysql2', 'mysql-connector', 'mysqlclient', 'pymysql'],
  'PostgreSQL': ['pg', 'postgresql', 'psycopg2', 'psycopg'],
  'MongoDB': ['mongoose', 'mongodb', 'pymongo'],
  'Redis': ['redis', 'ioredis'],
  'SQLite': ['sqlite3', 'sqlite'],
};

/// DB 를 쓴다는 것만 알려 주는 라이브러리(ORM).
const _orms = ['prisma', 'typeorm', 'sequelize', 'spring-boot-starter-data-jpa', 'sqlalchemy'];

/// Compose 파일 이름 변형(`docker-compose.dev.yml`, `compose.local.yaml`). 표준 이름([composeFiles])이 없는 폴더에서만 읽는다.
final _composeVariant = RegExp(r'^(?:docker-)?compose\.(.+)\.ya?ml$');

/// Compose 파일을 찾으러 들어가지 않는 하위 폴더. 예제·테스트용 Compose 를 실행 항목으로 만들지 않게.
const _composeSkipDirs = {'example', 'examples', 'sample', 'samples', 'test', 'tests', 'fixtures', 'doc', 'docs'};

/// 배포용 이름 변형. 내 컴퓨터에서 개발할 때 띄우는 파일이 아니라 고르지 않는다.
const _deployKinds = {'prod', 'production', 'staging', 'stage', 'release', 'deploy'};

/// 이 폴더·부분 폴더의 Compose 파일 상대 경로들. 둘 다 없을 때만 하위 폴더 두 단계까지(예: `docker/`, `deploy/local/`) 찾는다.
/// 루트에 있는데 `deploy/` 같은 하위 폴더 것까지 읽으면, 모든 Compose 를 같은 `-p popoling-<프로젝트ID>` 로 띄워서
/// 두 파일의 같은 서비스(`db`)가 엉킨다(#285 리뷰). 폴더마다 하나:
/// - 표준 이름이 있으면 Docker 가 읽는 첫 파일([composeFiles] 순서).
/// - 없으면 이름 변형 중 `dev`·`local` 이 들어간 것 먼저, 그다음 이름순 첫 파일. 배포용 변형([_deployKinds])은 고르지 않는다.
/// - `override` 파일은 기본 파일에 덧붙이는 조각이라 혼자 읽지 않는다.
Future<List<String>> findComposeFiles(FolderReader r, List<ProjectPart> parts) async {
  final near = [
    for (final dir in <String>{'.', ...parts.map((p) => p.path)}) ?await _composeFileIn(r, dir),
  ];
  if (near.isNotEmpty) return near;
  final dirs = <String>{};
  Future<void> walk(String dir, int depth) async {
    if (depth == 0) return;
    for (final name in await r.childDirs(dir)) {
      if (_composeSkipDirs.contains(name.toLowerCase())) continue;
      final child = inPart(dir, name);
      dirs.add(child);
      await walk(child, depth - 1);
    }
  }

  await walk('.', 2);
  return [
    for (final dir in dirs) ?await _composeFileIn(r, dir),
  ];
}

/// `prod`·`deploy.prod`·`production-eu` 처럼 배포용 낱말이 들어간 변형인가.
bool _isDeploy(String kind) => kind.split(RegExp(r'[.\-_]')).any(_deployKinds.contains);

Future<String?> _composeFileIn(FolderReader r, String dir) async {
  final byLower = {for (final n in await r.childFiles(dir)) n.toLowerCase(): n};
  for (final f in composeFiles) {
    if (byLower[f] case final name?) return inPart(dir, name);
  }
  final variants = [
    for (final MapEntry(key: lower, value: name) in byLower.entries)
      if (_composeVariant.firstMatch(lower) case final m? when m.group(1) != 'override' && !_isDeploy(m.group(1)!)) (name: name, kind: m.group(1)!),
  ]..sort((a, b) => a.name.compareTo(b.name));
  if (variants.isEmpty) return null;
  final preferred = variants.where((v) => v.kind.contains('dev') || v.kind.contains('local'));
  return inPart(dir, (preferred.isNotEmpty ? preferred : variants).first.name);
}

/// Compose 이미지와 의존성으로 DB 를 찾는다. 같은 DB 는 하나로 합친다.
///
/// Compose 근거의 단서는 `서비스 이름: 이미지`(예: `db: mysql:8`)다. 구조 탭(FR-24)이 서비스 이름으로
/// Compose 항목을 DB 상자에 잇는다. 서비스 이름이 `db` 처럼 DB 종류와 상관없어도 상태·포트가 붙게.
Future<List<FoundThing>> findDatabases(FolderReader r, List<ProjectPart> parts) async {
  final found = FoundCollector();
  for (final file in await findComposeFiles(r, parts)) {
    final doc = await r.yaml(file);
    if (doc is! Map || doc['services'] is! Map) continue;
    for (final MapEntry(key: serviceName, value: service) in (doc['services'] as Map).entries) {
      if (service is! Map || service['image'] is! String) continue;
      final image = service['image'] as String;
      if (_images[_imageName(image)] case final String name) found.add(name, Evidence(path: file, detail: '$serviceName: $image'));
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
