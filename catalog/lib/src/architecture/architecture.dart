/// 구조 탭(FR-24)의 그림 계산. 등록 분석 결과(`ProjectAnalysis`)와 `popoling.yaml` 만으로 상자와 화살표를 정한다.
///
/// 새로 분석하거나 AI 를 부르지 않는다. 화살표는 근거가 확실할 때만 긋는다(틀린 선보다 없는 선이 낫다).
library;

import 'package:popoling_core/models.dart';

/// 세 줄 배치. 왼쪽에서 오른쪽으로 프론트엔드 → 백엔드 → DB·외부 연결.
enum ArchColumn { client, server, data }

enum ArchKind { part, database, external }

/// 상자 하나.
class ArchBox {
  const ArchBox({
    required this.id,
    required this.kind,
    required this.column,
    required this.title,
    this.path,
    this.stack = const [],
    this.evidence = const [],
    this.serviceIds = const [],
    this.ports = const [],
  });

  /// `part:<폴더>`·`db:<이름>`·`ext:<이름>`
  final String id;
  final ArchKind kind;
  final ArchColumn column;
  final String title;

  /// 부분 상자의 폴더(프로젝트 기준). DB·외부 연결은 null.
  final String? path;
  final List<String> stack;

  /// 어느 파일에서 찾았는지. 상자를 누르면 보여 준다.
  final List<Evidence> evidence;

  /// 이 상자와 이어진 실행 항목 id. 상태 라벨을 붙인다.
  final List<String> serviceIds;
  final List<int> ports;
}

/// 화살표를 그은 근거.
enum ArrowWhy {
  /// `popoling.yaml` 의 `dependsOn`
  dependsOn,

  /// DB·외부 연결의 근거 파일이 그 부분 폴더 안에 있다
  evidence,
}

/// [from] 이 [to] 를 쓴다.
class ArchArrow {
  const ArchArrow(this.from, this.to, this.why);
  final String from;
  final String to;
  final ArrowWhy why;
}

class ArchDiagram {
  const ArchDiagram({this.boxes = const [], this.arrows = const []});
  final List<ArchBox> boxes;
  final List<ArchArrow> arrows;

  bool get isEmpty => boxes.isEmpty;
}

/// Compose 파일 이름. DB 를 정의할 뿐 쓰는 곳은 아니라 화살표 근거로 쓰지 않는다.
const _composeFiles = {'compose.yaml', 'compose.yml', 'docker-compose.yaml', 'docker-compose.yml'};

ArchDiagram buildArchitecture(ProjectAnalysis analysis, ProjectConfig? config) {
  final parts = [
    for (final p in analysis.parts)
      (path: _norm(p.path), part: p),
  ];
  final services = config?.services ?? const <ServiceConfig>[];

  // 실행 항목 → 상자 id
  final serviceBox = <String, String>{};
  for (final s in services) {
    if (_boxOfService(s, parts, analysis.databases) case final id?) serviceBox[s.id] = id;
  }

  List<String> idsFor(String boxId) => [for (final s in services) if (serviceBox[s.id] == boxId) s.id];
  List<int> portsFor(String boxId) => {
        for (final s in services)
          if (serviceBox[s.id] == boxId) ...switch (s) {
            ProcessService(:final ports) => ports,
            ComposeService(:final ports) => ports,
            RemoteService() => const <int>[],
          },
      }.toList();

  final boxes = <ArchBox>[
    for (final (:path, :part) in parts)
      ArchBox(
        id: 'part:$path',
        kind: ArchKind.part,
        column: switch (part.role) {
          PartRole.frontend || PartRole.app => ArchColumn.client,
          PartRole.backend || PartRole.other => ArchColumn.server,
        },
        title: path == '.' ? '프로젝트 폴더' : path,
        path: path,
        stack: part.stack,
        evidence: [part.evidence],
        serviceIds: idsFor('part:$path'),
        ports: portsFor('part:$path'),
      ),
    for (final db in analysis.databases)
      ArchBox(
        id: 'db:${db.name}',
        kind: ArchKind.database,
        column: ArchColumn.data,
        title: db.name,
        evidence: db.evidence,
        serviceIds: idsFor('db:${db.name}'),
        ports: portsFor('db:${db.name}'),
      ),
    for (final ext in analysis.externals)
      ArchBox(id: 'ext:${ext.name}', kind: ArchKind.external, column: ArchColumn.data, title: ext.name, evidence: ext.evidence),
  ];

  final arrows = <ArchArrow>[];
  final seen = <String>{};
  void add(String from, String to, ArrowWhy why) {
    if (from == to || !seen.add('$from>$to')) return;
    arrows.add(ArchArrow(from, to, why));
  }

  // 1. dependsOn
  for (final s in services) {
    final from = serviceBox[s.id];
    if (from == null) continue;
    for (final d in s.dependsOn) {
      if (serviceBox[d] case final to?) add(from, to, ArrowWhy.dependsOn);
    }
  }

  // 2. 근거 파일이 부분 폴더 안에 있으면 부분 → DB·외부 연결
  void byEvidence(String prefix, List<FoundThing> things) {
    for (final t in things) {
      for (final e in t.evidence) {
        final file = _norm(e.path);
        if (_composeFiles.contains(file.split('/').last)) continue;
        if (_deepestPart(file, parts) case final p?) add('part:$p', '$prefix:${t.name}', ArrowWhy.evidence);
      }
    }
  }

  byEvidence('db', analysis.databases);
  byEvidence('ext', analysis.externals);

  return ArchDiagram(boxes: boxes, arrows: arrows);
}

/// 실행 항목이 이어질 상자. 확실하지 않으면 null.
String? _boxOfService(ServiceConfig s, List<({String path, ProjectPart part})> parts, List<FoundThing> databases) {
  switch (s) {
    case ProcessService(:final cwd):
      final dir = _norm(cwd);
      return parts.any((p) => p.path == dir) ? 'part:$dir' : null;
    case ComposeService(:final id, :final services):
      final names = {id, ...services}.map((n) => n.toLowerCase());
      // 부분 폴더 이름과 같은 Compose 서비스(예: backend)
      for (final p in parts) {
        if (p.path != '.' && names.contains(p.path.split('/').last.toLowerCase())) return 'part:${p.path}';
      }
      // 서비스 이름에 DB 이미지 이름이 들어 있는 경우(예: mysql, my-postgres)
      for (final db in databases) {
        for (final e in db.evidence) {
          final image = e.detail;
          if (image == null || !_composeFiles.contains(_norm(e.path).split('/').last)) continue;
          if (_norm(e.path) != _norm(s.file)) continue;
          final base = image.split(':').first.split('/').last.toLowerCase();
          if (base.isNotEmpty && names.any((n) => n.contains(base))) return 'db:${db.name}';
        }
      }
      return null;
    case RemoteService():
      return null;
  }
}

/// [file] 을 품는 가장 깊은 부분 폴더. 루트 부분(`.`)은 모든 파일을 품는다.
String? _deepestPart(String file, List<({String path, ProjectPart part})> parts) {
  String? best;
  for (final p in parts) {
    final inside = p.path == '.' || file == p.path || file.startsWith('${p.path}/');
    if (!inside) continue;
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
