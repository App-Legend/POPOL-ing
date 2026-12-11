/// 구조 탭(FR-24)의 그림 계산. 등록 분석 결과(`ProjectAnalysis`)와 `popoling.yaml` 만으로 상자와 화살표를 정한다.
///
/// 새로 분석하거나 AI 를 부르지 않는다. 화살표·라벨·묶음은 근거가 확실할 때만 붙인다(틀린 선보다 없는 선이 낫다).
library;

import 'package:popoling_core/models.dart';

/// 줄 배치. 왼쪽에서 오른쪽으로 사용자 → 프론트엔드 → 백엔드 → DB·외부 연결.
enum ArchColumn { entry, client, server, data }

enum ArchKind {
  user,
  part,
  database,
  external,

  /// 배포 대상(FR-23 CI/CD). 예: `AWS EC2 (SSH)`
  deploy,
}

/// 어디서 도는지. 화면에서 점선 묶음으로 감싼다.
enum ArchPlace {
  /// 사용자 상자. 묶음 밖.
  none,

  /// 내 컴퓨터에서 직접 띄우는 것(또는 어디서 도는지 근거가 없는 것)
  local,

  /// Docker Compose 로 띄우는 것
  docker,

  /// 외부 서비스
  cloud,
}

/// 기술 이름 → `assets/tech/<값>.png`. Simple Icons(CC0)에서 만들었다. 없는 기술은 글자 배지.
const techLogos = {
  'Spring Boot': 'springboot',
  'NestJS': 'nestjs',
  'Next.js': 'nextdotjs',
  'Express': 'express',
  'Django': 'django',
  'FastAPI': 'fastapi',
  'Flask': 'flask',
  'React': 'react',
  'Vue': 'vuedotjs',
  'Flutter': 'flutter',
  'Node.js': 'nodedotjs',
  'Python': 'python',
  'Java': 'openjdk',
  'Dart': 'dart',
  'Vite': 'vite',
  'MySQL': 'mysql',
  'MariaDB': 'mariadb',
  'PostgreSQL': 'postgresql',
  'MongoDB': 'mongodb',
  'Redis': 'redis',
  'SQLite': 'sqlite',
  'Firebase': 'firebase',
  'Supabase': 'supabase',
  'Google Cloud': 'googlecloud',
};

/// 상자 하나.
class ArchBox {
  const ArchBox({
    required this.id,
    required this.kind,
    required this.column,
    required this.title,
    this.place = ArchPlace.local,
    this.path,
    this.stack = const [],
    this.logo,
    this.evidence = const [],
    this.serviceIds = const [],
    this.ports = const [],
    this.badges = const [],
  });

  /// `user`·`part:<폴더>`·`db:<이름>`·`ext:<이름>`·`deploy:<이름>`
  final String id;
  final ArchKind kind;
  final ArchColumn column;
  final String title;
  final ArchPlace place;

  /// 부분 상자의 폴더(프로젝트 기준). 그 밖은 null.
  final String? path;
  final List<String> stack;

  /// [techLogos] 의 값. 없으면 글자 배지.
  final String? logo;

  /// 어느 파일에서 찾았는지. 상자를 누르면 보여 준다.
  final List<Evidence> evidence;

  /// 이 상자와 이어진 실행 항목 id. 상태 라벨을 붙인다.
  final List<String> serviceIds;
  final List<int> ports;

  /// 이 부분 폴더를 다루는 워크플로의 종류. `CI`·`배포` 순.
  final List<String> badges;
}

const ciBadge = 'CI';
const deployBadge = '배포';

/// 화살표를 그은 근거.
enum ArrowWhy {
  /// 사용자가 화면을 연다
  entry,

  /// `popoling.yaml` 의 `dependsOn`. 부분 → 부분만(시작 순서라 DB·외부 연결로는 긋지 않는다).
  dependsOn,

  /// DB·외부 연결의 근거 파일이 그 부분 폴더 안에 있다
  evidence,

  /// 배포 워크플로가 이 부분 폴더를 다루고(working-directory·paths) 배포 대상 단서가 있다. 점선으로 그린다.
  deploy,
}

/// [from] 이 [to] 를 쓴다. [label] 은 연결 방식(예: `HTTP`·`JDBC`). 근거로 알 수 없으면 null.
class ArchArrow {
  const ArchArrow(this.from, this.to, this.why, [this.label]);
  final String from;
  final String to;
  final ArrowWhy why;
  final String? label;
}

class ArchDiagram {
  const ArchDiagram({this.boxes = const [], this.arrows = const []});
  final List<ArchBox> boxes;
  final List<ArchArrow> arrows;

  /// 분석에서 찾은 상자가 없다(사용자 상자만 있거나 아무것도 없음).
  bool get isEmpty => boxes.every((b) => b.kind == ArchKind.user);
}

/// Compose 파일 이름: 표준 이름과 이름 변형(`docker-compose.dev.yml`). 등록 분석(FR-23)이 읽는 파일과 같다.
/// DB 를 정의할 뿐 쓰는 곳은 아니라 화살표 근거로 쓰지 않는다.
final _composeFile = RegExp(r'^(?:docker-)?compose(?:\.[^/]+)?\.ya?ml$');

/// 웹 요청(HTTP)을 받는 서버 프레임워크. 화면 → 이 백엔드는 `HTTP`.
const _webServers = {'Spring Boot', 'Express', 'NestJS', 'FastAPI', 'Django', 'Flask', 'Next.js'};

/// 브라우저에서 도는 화면. 사용자 → 이 화면은 `HTTP`.
const _webClients = {'React', 'Vue', 'Next.js', 'Vite'};

/// 의존성 이름에 들어 있으면 그 ORM 이름을 라벨로.
const _orms = {
  'jpa': 'JPA',
  'prisma': 'Prisma',
  'typeorm': 'TypeORM',
  'sequelize': 'Sequelize',
  'sqlalchemy': 'SQLAlchemy',
  'mongoose': 'Mongoose',
};

const _sqlDatabases = {'MySQL', 'MariaDB', 'PostgreSQL', 'SQLite'};
const _javaBuildFiles = {'build.gradle', 'build.gradle.kts', 'pom.xml'};

ArchDiagram buildArchitecture(ProjectAnalysis analysis, ProjectConfig? config) {
  final parts = [
    for (final p in analysis.parts) (path: _norm(p.path), part: p),
  ];
  // 실행 항목은 로그 탭 '실행 흐름'과 같은 popoling.yaml 의 항목이다. 아직 확인 전이라 없으면 등록 분석의 초안(포트·상태는 붙이지 않는다).
  final configured = config?.services ?? const <ServiceConfig>[];
  final isDraft = configured.isEmpty;
  final services = isDraft ? analysis.services : configured;

  // 실행 항목 → 상자 id. 분석이 알아본 폴더·DB 상자에 못 붙으면 항목 이름으로 상자를 따로 둔다(`svc:`).
  final serviceBox = <String, String>{};
  for (final s in services) {
    serviceBox[s.id] = _boxOfService(s, parts, analysis.databases) ?? 'svc:${s.id}';
  }
  final composeBoxes = {
    for (final s in services)
      if (s is ComposeService && serviceBox[s.id] != null) serviceBox[s.id]!,
  };

  List<String> idsFor(String boxId) => isDraft ? const [] : [for (final s in services) if (serviceBox[s.id] == boxId) s.id];
  List<int> portsFor(String boxId) => {
        for (final s in services)
          if (!isDraft && serviceBox[s.id] == boxId) ...switch (s) {
            ProcessService(:final ports) => ports,
            ComposeService(:final ports) => ports,
            RemoteService() => const <int>[],
          },
      }.toList();

  List<Pipeline> pipelinesOf(String path) => [for (final x in analysis.pipelines) if (x.partPaths.map(_norm).contains(path)) x];

  // 배포 대상 → 상자 id. 외부 연결로도 찾은 같은 대상(이름이 같거나 `AWS` 와 `AWS EC2 (SSH)`)이면 그 상자 하나에 근거를 모은다.
  final targetBox = <String, String>{};
  final extraEvidence = <String, List<Evidence>>{};
  for (final x in analysis.pipelines) {
    for (final t in x.targets) {
      final ext = analysis.externals.where((e) => t.name == e.name || t.name.startsWith('${e.name} ')).firstOrNull;
      final id = ext == null ? 'deploy:${t.name}' : 'ext:${ext.name}';
      targetBox[t.name] = id;
      final list = extraEvidence.putIfAbsent(id, () => []);
      for (final e in t.evidence) {
        if (!list.any((o) => o.path == e.path && o.detail == e.detail)) list.add(e);
      }
    }
  }

  final partBoxes = [
    for (final (:path, :part) in parts)
      ArchBox(
        id: 'part:$path',
        kind: ArchKind.part,
        column: switch (part.role) {
          PartRole.frontend || PartRole.app => ArchColumn.client,
          PartRole.backend || PartRole.other => ArchColumn.server,
        },
        title: path == '.' ? '프로젝트 폴더' : path,
        place: composeBoxes.contains('part:$path') ? ArchPlace.docker : ArchPlace.local,
        path: path,
        stack: part.stack,
        logo: _logoOfStack(part.stack),
        evidence: [part.evidence],
        serviceIds: idsFor('part:$path'),
        ports: portsFor('part:$path'),
        badges: [
          if (pipelinesOf(path).any((x) => x.kind == PipelineKind.ci)) ciBadge,
          if (pipelinesOf(path).any((x) => x.kind == PipelineKind.deploy)) deployBadge,
        ],
      ),
  ];
  // 분석이 못 알아본 실행 항목: 역할을 짐작하지 않고 이름만으로 상자를 둔다(틀린 역할보다 없는 역할이 낫다)
  final serviceBoxes = [
    for (final s in services)
      if (serviceBox[s.id]!.startsWith('svc:'))
        ArchBox(
          id: serviceBox[s.id]!,
          kind: s is RemoteService ? ArchKind.external : ArchKind.part,
          column: s is RemoteService ? ArchColumn.data : ArchColumn.server,
          title: s.id,
          place: switch (s) {
            ComposeService() => ArchPlace.docker,
            RemoteService() => ArchPlace.cloud,
            ProcessService() => ArchPlace.local,
          },
          path: s is ProcessService && _norm(s.cwd) != '.' && !_norm(s.cwd).startsWith('/') && !RegExp(r'^[A-Za-z]:').hasMatch(_norm(s.cwd)) ? _norm(s.cwd) : null,
          evidence: [Evidence(path: isDraft ? '등록 분석 초안' : 'popoling.yaml', detail: '실행 항목 ${s.id}')],
          serviceIds: idsFor(serviceBox[s.id]!),
          ports: portsFor(serviceBox[s.id]!),
        ),
  ];
  final clients = partBoxes.where((b) => b.column == ArchColumn.client).toList();

  final boxes = <ArchBox>[
    if (clients.isNotEmpty)
      ArchBox(
        id: 'user',
        kind: ArchKind.user,
        column: ArchColumn.entry,
        title: '사용자',
        place: ArchPlace.none,
      ),
    ...partBoxes,
    ...serviceBoxes,
    for (final db in analysis.databases)
      ArchBox(
        id: 'db:${db.name}',
        kind: ArchKind.database,
        column: ArchColumn.data,
        title: db.name,
        place: composeBoxes.contains('db:${db.name}') || db.evidence.any((e) => _isCompose(e.path)) ? ArchPlace.docker : ArchPlace.local,
        logo: techLogos[db.name],
        evidence: db.evidence,
        serviceIds: idsFor('db:${db.name}'),
        ports: portsFor('db:${db.name}'),
      ),
    for (final ext in analysis.externals)
      ArchBox(
        id: 'ext:${ext.name}',
        kind: ArchKind.external,
        column: ArchColumn.data,
        title: ext.name,
        place: ArchPlace.cloud,
        logo: techLogos[ext.name],
        evidence: [...ext.evidence, ...?extraEvidence['ext:${ext.name}']],
      ),
    for (final MapEntry(key: name, value: id) in targetBox.entries)
      if (id.startsWith('deploy:'))
        ArchBox(
          id: id,
          kind: ArchKind.deploy,
          column: ArchColumn.data,
          title: name,
          place: ArchPlace.cloud,
          logo: techLogos[name],
          evidence: extraEvidence[id]!,
        ),
  ];
  final byId = {for (final b in boxes) b.id: b};

  final arrows = <ArchArrow>[];
  final seen = <String>{};
  void add(String from, String to, ArrowWhy why) {
    if (from == to || !seen.add('$from>$to')) return;
    arrows.add(ArchArrow(from, to, why, why == ArrowWhy.deploy ? deployBadge : _label(byId[from]!, byId[to]!, analysis)));
  }

  // 0. 사용자 → 화면
  for (final c in clients) {
    add('user', c.id, ArrowWhy.entry);
  }

  // 1. dependsOn: 부분 → 부분만. dependsOn 은 쓰는 관계가 아니라 시작 순서다.
  //    규칙 분석(FR-23)은 내 컴퓨터에서 띄우는 항목을 모두 Compose 항목 뒤에 세워서, DB 로 그으면 화면 → DB 같은 틀린 선이 생긴다.
  //    부분 → DB·외부 연결은 아래 근거 파일로만 긋는다.
  bool isPart(String? id) => id != null && byId[id]?.kind == ArchKind.part;
  for (final s in services) {
    final from = serviceBox[s.id];
    if (!isPart(from)) continue;
    for (final d in s.dependsOn) {
      if (serviceBox[d] case final to? when isPart(to)) add(from!, to, ArrowWhy.dependsOn);
    }
  }

  // 2. 근거 파일이 부분 폴더 안에 있으면 부분 → DB·외부 연결. AI 가 댄 근거는 추정이라 쓰지 않는다.
  void byEvidence(String prefix, List<FoundThing> things) {
    for (final t in things) {
      for (final e in t.evidence) {
        final file = _norm(e.path);
        if (_isCompose(file) || _isAi(e)) continue;
        if (_deepestPart(file, parts) case final p?) add('part:$p', '$prefix:${t.name}', ArrowWhy.evidence);
      }
    }
  }

  byEvidence('db', analysis.databases);
  byEvidence('ext', analysis.externals);

  // 3. 배포: 배포 워크플로가 이은 부분 → 배포 대상. 부분에 이어지지 않으면 상자만 둔다.
  for (final x in analysis.pipelines) {
    if (x.kind != PipelineKind.deploy) continue;
    for (final p in x.partPaths.map(_norm)) {
      if (byId['part:$p'] == null) continue;
      for (final t in x.targets) {
        add('part:$p', targetBox[t.name]!, ArrowWhy.deploy);
      }
    }
  }

  return ArchDiagram(boxes: boxes, arrows: arrows);
}

/// 연결 방식. 근거로 알 수 없으면 null.
String? _label(ArchBox from, ArchBox to, ProjectAnalysis analysis) {
  if (from.kind == ArchKind.user) return to.stack.any(_webClients.contains) ? 'HTTP' : null;
  if (from.kind != ArchKind.part) return null;
  if (to.kind == ArchKind.part) {
    return from.column == ArchColumn.client && to.stack.any(_webServers.contains) ? 'HTTP' : null;
  }
  // 그 부분 폴더 안에서 찾은 근거만 본다
  final inside = [
    for (final e in to.evidence)
      if (!_isCompose(e.path) && !_isAi(e) && _inPart(_norm(e.path), from.path!)) e,
  ];
  if (inside.isEmpty) return null;
  if (to.kind == ArchKind.external) return inside.any((e) => !e.path.contains('.env')) ? 'SDK' : null;
  for (final e in inside) {
    final d = e.detail?.toLowerCase() ?? '';
    for (final MapEntry(key: k, value: name) in _orms.entries) {
      if (d.contains(k)) return name;
    }
  }
  if (!_sqlDatabases.contains(to.title)) return null;
  return inside.any((e) => _javaBuildFiles.contains(e.path.split('/').last)) ? 'JDBC' : 'SQL';
}

/// 프레임워크 → 화면 라이브러리 → 언어 → 도구 순([techLogos] 순서)으로 첫 로고.
String? _logoOfStack(List<String> stack) {
  for (final name in techLogos.keys) {
    if (stack.contains(name)) return techLogos[name];
  }
  return null;
}

/// 실행 항목이 이어질 상자. 확실하지 않으면 null.
String? _boxOfService(ServiceConfig s, List<({String path, ProjectPart part})> parts, List<FoundThing> databases) {
  switch (s) {
    case ProcessService(:final cwd):
      final dir = _norm(cwd);
      return parts.any((p) => p.path == dir) ? 'part:$dir' : null;
    case ComposeService(:final id, :final services):
      final names = {id, ...services}.map((n) => n.toLowerCase()).toSet();
      // 같은 Compose 파일의 DB 근거. AI 가 댄 근거(단서 `AI`)는 서비스·이미지를 담지 않아 쓰지 않는다.
      final composeDbs = [
        for (final db in databases)
          for (final e in db.evidence)
            if (e.detail != null && !_isAi(e) && _isCompose(e.path) && _norm(e.path) == _norm(s.file)) (db: db.name, detail: composeDbDetail(e.detail!)),
      ];
      // 근거에 적힌 서비스 이름과 같으면 그 DB(예: db: mysql:8 → db). 이름이 DB 종류와 상관없어도 잇는다.
      for (final c in composeDbs) {
        if (c.detail.service case final svc? when names.contains(svc.toLowerCase())) return 'db:${c.db}';
      }
      // 부분 폴더 이름과 같은 Compose 서비스(예: backend)
      for (final p in parts) {
        if (p.path != '.' && names.contains(p.path.split('/').last.toLowerCase())) return 'part:${p.path}';
      }
      // 예전에 저장한 분석은 근거에 이미지뿐이다: 서비스 이름에 DB 이미지 이름이 들어 있으면(예: mysql, my-postgres)
      for (final c in composeDbs) {
        if (c.detail.service != null) continue;
        final base = c.detail.image.split(':').first.split('/').last.toLowerCase();
        if (base.isNotEmpty && names.any((n) => n.contains(base))) return 'db:${c.db}';
      }
      return null;
    case RemoteService():
      return null;
  }
}

/// AI-01([AI로 더 파악하기])이 더한 근거. 단서가 `AI` 다. 파일을 보고 추정한 것이라 확실한 근거가 아니다(FR-24: 화살표는 근거가 확실할 때만).
bool _isAi(Evidence e) => e.detail == 'AI';

/// Compose 로 찾은 DB 근거의 단서(`db: mysql:8`)를 서비스 이름과 이미지로 나눈다.
/// 예전에 저장한 분석은 이미지뿐(`mysql:8`)이라 [service] 가 null 이다. 이미지 이름에는 `: `(쌍점 뒤 빈칸)가 없다.
({String? service, String image}) composeDbDetail(String detail) {
  final i = detail.indexOf(': ');
  return i < 0 ? (service: null, image: detail) : (service: detail.substring(0, i), image: detail.substring(i + 2));
}

bool _isCompose(String path) => _composeFile.hasMatch(_norm(path).split('/').last.toLowerCase());

bool _inPart(String file, String part) => part == '.' || file == part || file.startsWith('$part/');

/// [file] 을 품는 가장 깊은 부분 폴더. 루트 부분(`.`)은 모든 파일을 품는다.
String? _deepestPart(String file, List<({String path, ProjectPart part})> parts) {
  String? best;
  for (final p in parts) {
    if (!_inPart(file, p.path)) continue;
    if (best == null || best == '.' || p.path.length > best.length) best = p.path;
  }
  return best;
}

/// `./frontend/`·`frontend\` → `frontend`, 빈 값 → `.`
String _norm(String path) {
  var p = path.replaceAll('\\', '/');
  while (p.startsWith('./')) {
    p = p.substring(2);
  }
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p.isEmpty ? '.' : p;
}
