import 'package:popoling_core/models.dart';

import 'folder_reader.dart';

/// 읽을 워크플로 파일 수의 상한(설계 2026-12-10 §9의 3번).
const maxWorkflowFiles = 30;

/// 워크플로 파일 하나의 크기 상한(200KB).
const maxWorkflowBytes = 200 * 1024;

const _workflowDir = '.github/workflows';

/// GitHub Actions 워크플로를 읽어 CI/CD 목록을 만든다(FR-23 CI/CD).
///
/// - `.github/workflows/` 의 `*.yml`·`*.yaml` 만 읽는다. 다른 CI 도구는 보지 않는다.
/// - 부분과는 `working-directory`·`paths` 가 부분 폴더와 같을 때만 잇는다. 짐작하지 않는다.
/// - 배포 대상은 정해 둔 단서([_clues])가 있을 때만 적는다.
/// - `${{ ... }}`(시크릿·변수)가 든 값과 배포 주소는 근거에 넣지 않는다.
Future<List<Pipeline>> findPipelines(FolderReader r, List<ProjectPart> parts) async {
  final files = [
    for (final f in await r.childFiles(_workflowDir))
      if (f.toLowerCase().endsWith('.yml') || f.toLowerCase().endsWith('.yaml')) f,
  ].take(maxWorkflowFiles);
  final out = <Pipeline>[];
  for (final name in files) {
    final path = '$_workflowDir/$name';
    final text = await r.text(path);
    if (text == null || text.length > maxWorkflowBytes) continue;
    final doc = await r.yaml(path);
    if (doc is! Map) continue; // 깨진 파일은 그 파일만 건너뛴다
    out.add(_pipeline(path, name, text, doc, parts));
  }
  return out;
}

Pipeline _pipeline(String path, String fileName, String text, Map doc, List<ProjectPart> parts) {
  final lines = text.split('\n');
  // 단서가 모두 든 첫 줄(주석 줄은 건너뜀)의 번호를 붙인다
  Evidence at(List<String> needles, String detail) {
    final i = lines.indexWhere((l) => !l.trimLeft().startsWith('#') && needles.every(l.contains));
    return Evidence(path: path, detail: i < 0 ? detail : '${i + 1}줄 $detail');
  }

  final title = switch (doc['name']) {
    final String n when n.trim().isNotEmpty && !n.contains(r'${{') => n.trim(),
    _ => fileName,
  };
  // YAML 1.1 처럼 `on` 을 참(true)으로 읽는 경우도 받는다
  final on = doc.containsKey('on') ? doc['on'] : doc[true];
  final triggers = _triggers(on);

  final jobs = [for (final j in (doc['jobs'] is Map ? (doc['jobs'] as Map).values : const [])) if (j is Map) j];
  final steps = [
    for (final j in jobs)
      for (final s in (j['steps'] is List ? j['steps'] as List : const [])) if (s is Map) s,
  ];

  // 이은 폴더: working-directory 를 먼저, 없으면 paths 필터
  final dirs = <String, Evidence>{};
  void addDir(Object? v, String label, [String? raw]) {
    if (v is! String || v.contains(r'${{')) return;
    final d = _norm(v);
    if (d.isEmpty) return;
    dirs.putIfAbsent(d, () => at([label == 'paths' ? raw ?? v : 'working-directory', if (label != 'paths') v.trim()], '$label: $d'));
  }

  addDir(_dig(doc, ['defaults', 'run', 'working-directory']), 'working-directory');
  for (final j in jobs) {
    addDir(_dig(j, ['defaults', 'run', 'working-directory']), 'working-directory');
  }
  for (final s in steps) {
    addDir(s['working-directory'], 'working-directory');
  }
  if (dirs.isEmpty && on is Map) {
    for (final event in const ['push', 'pull_request', 'pull_request_target']) {
      final filter = on[event];
      if (filter is! Map || filter['paths'] is! List) continue;
      for (final p in filter['paths'] as List) {
        if (p is! String || p.startsWith('!')) continue;
        addDir(_beforeGlob(p), 'paths', p);
      }
    }
  }
  // 폴더가 부분 폴더와 같거나 그 안이면 잇는다. 프로젝트 맨 위(`.`) 부분은 `.` 일 때만
  bool inside(String d, String part) => part == '.' ? d == '.' : d == part || d.startsWith('$part/');
  final evidence = <Evidence>[];
  final partPaths = <String>[];
  for (final part in parts) {
    final hits = [for (final MapEntry(:key, :value) in dirs.entries) if (inside(key, part.path)) value];
    if (hits.isEmpty) continue;
    partPaths.add(part.path);
    for (final e in hits) {
      if (!evidence.contains(e)) evidence.add(e);
    }
  }

  // 배포 대상
  final found = <String, List<Evidence>>{};
  for (final s in steps) {
    final uses = s['uses'] is String ? (s['uses'] as String).toLowerCase() : null;
    final run = s['run'] is String ? s['run'] as String : null;
    for (final c in _clues) {
      final hit = c.match(uses, run, s);
      if (hit == null) continue;
      final e = at([hit], hit);
      final list = found.putIfAbsent(c.target(hit), () => []);
      if (!list.any((o) => o.detail == e.detail)) list.add(e);
    }
  }
  // 같은 워크플로에 EC2 단서와 SSH 단서가 같이 있으면 SSH 로 EC2 에 올리는 것으로 본다
  if (found.containsKey(_ec2) && found.containsKey(_ssh)) {
    found[_ec2ssh] = [...found.remove(_ec2)!, ...found.remove(_ssh)!];
  }
  // 더 자세한 AWS 대상(AWS EC2 …)이 있으면 그냥 `AWS`(자격 증명 설정 등)는 거기에 합친다
  final awsDetail = found.keys.where((k) => k.startsWith('AWS ')).firstOrNull;
  if (awsDetail != null && found.containsKey('AWS')) found[awsDetail]!.insertAll(0, found.remove('AWS')!);
  final targets = [for (final MapEntry(:key, :value) in found.entries) FoundThing(name: key, evidence: value)];

  // 종류: 배포 환경이나 배포 단서가 있으면 배포. 이름만 있으면 짐작이라고 적는다
  var deploy = targets.isNotEmpty;
  for (final j in jobs) {
    final env = j['environment'];
    final envName = env is Map ? env['name'] : env;
    if (env == null) continue;
    deploy = true;
    evidence.add(envName is String && !envName.contains(r'${{') ? at(['environment:'], 'environment: $envName') : at(['environment:'], 'environment'));
    break;
  }
  if (!deploy) {
    final names = [title, for (final j in jobs) if (j['name'] is String) j['name'] as String, ...((doc['jobs'] is Map) ? (doc['jobs'] as Map).keys.whereType<String>() : const <String>[])];
    final named = names.any((n) => RegExp(r'deploy|release|배포', caseSensitive: false).hasMatch(n));
    if (named && (triggers.contains(_manual) || triggers.contains(_push))) {
      deploy = true;
      evidence.add(Evidence(path: path, detail: '이름으로 짐작'));
    }
  }

  return Pipeline(
    name: title,
    file: path,
    kind: deploy ? PipelineKind.deploy : PipelineKind.ci,
    triggers: triggers,
    partPaths: partPaths,
    targets: targets,
    evidence: evidence,
  );
}

const _manual = '수동 실행';
const _push = 'push 때';

/// `on:` 을 사람 말로. 글자(`on: push`)·목록(`on: [push, pull_request]`)·맵 세 모양을 받는다.
List<String> _triggers(Object? on) {
  final events = switch (on) {
    final String s => [s],
    final List l => [for (final x in l) if (x is String) x],
    final Map m => [for (final k in m.keys) if (k is String) k],
    _ => const <String>[],
  };
  const words = {
    'pull_request': 'PR 때',
    'pull_request_target': 'PR 때',
    'push': _push,
    'workflow_dispatch': _manual,
    'schedule': '정해진 시간마다',
    'release': '릴리스 때',
    'workflow_run': '다른 워크플로 뒤',
    'workflow_call': '다른 워크플로가 부를 때',
  };
  return {for (final e in events) ?words[e]}.toList();
}

Object? _dig(Object? node, List<String> keys) {
  var cur = node;
  for (final k in keys) {
    if (cur is! Map) return null;
    cur = cur[k];
  }
  return cur;
}

/// `./backend/server/` → `backend/server`. 프로젝트 폴더 자체면 `.`
String _norm(String p) {
  var s = p.trim().replaceAll('\\', '/');
  while (s.startsWith('./')) {
    s = s.substring(2);
  }
  s = s.replaceAll(RegExp(r'/+$'), '');
  return s.isEmpty ? '.' : s;
}

/// `backend/server/**` → `backend/server`. 첫 와일드카드 앞의 폴더까지만.
String _beforeGlob(String p) {
  final i = p.indexOf(RegExp(r'[*?\[{]'));
  final head = i < 0 ? p : p.substring(0, i);
  final slash = head.lastIndexOf('/');
  if (i < 0) return head; // 파일·폴더 하나
  return slash < 0 ? '' : head.substring(0, slash);
}

const _ec2 = 'AWS EC2';
const _ssh = 'SSH 서버';
const _ec2ssh = 'AWS EC2 (SSH)';

/// 배포 대상 단서 하나. [match] 는 찾은 단서 글자(근거로 보여 줄 것)를, 없으면 null.
class _Clue {
  const _Clue(this.match, this.target);
  final String? Function(String? uses, String? run, Map step) match;
  final String Function(String hit) target;
}

String? _usesStarts(String? uses, List<String> prefixes) {
  if (uses == null) return null;
  for (final p in prefixes) {
    if (uses.startsWith(p)) return uses.split('@').first;
  }
  return null;
}

String? _runMatch(String? run, RegExp re) => run == null ? null : re.firstMatch(run)?.group(0)?.trim();

final _clues = <_Clue>[
  _Clue(
    (uses, run, _) => _usesStarts(uses, ['aws-actions/']) ?? _runMatch(run, RegExp(r'\baws\s+(ec2|s3|ecs|ecr|lambda|elasticbeanstalk|deploy)\b')),
    (hit) => hit.contains('ec2') ? _ec2 : 'AWS',
  ),
  _Clue(
    (uses, run, _) => _usesStarts(uses, ['appleboy/ssh-action', 'appleboy/scp-action']) ?? _runMatch(run, RegExp(r'(?<![\w-])(ssh|scp|rsync)\s+-\w+')),
    (_) => _ssh,
  ),
  _Clue(
    (uses, run, _) => _usesStarts(uses, ['amondnet/vercel-action']) ?? _runMatch(run, RegExp(r'\bvercel\s+(deploy|--prod)\b')),
    (_) => 'Vercel',
  ),
  _Clue(
    (uses, run, _) => _usesStarts(uses, ['firebaseextended/action-hosting-deploy']) ?? _runMatch(run, RegExp(r'\bfirebase\s+deploy\b')),
    (_) => 'Firebase',
  ),
  _Clue(
    (uses, run, _) => _usesStarts(uses, ['nwtgck/actions-netlify']) ?? _runMatch(run, RegExp(r'\bnetlify\s+deploy\b')),
    (_) => 'Netlify',
  ),
  _Clue(
    (uses, run, _) => _usesStarts(uses, ['google-github-actions/deploy-']) ?? _runMatch(run, RegExp(r'\bgcloud\s+(run|app|functions)\s+deploy\b')),
    (_) => 'Google Cloud',
  ),
  _Clue(
    (uses, run, _) => uses != null && uses.startsWith('azure/') && uses.contains('deploy') ? uses.split('@').first : null,
    (_) => 'Azure',
  ),
  _Clue(
    (uses, run, _) => _runMatch(run, RegExp(r'\b(flyctl|fly)\s+deploy\b')),
    (_) => 'Fly.io',
  ),
  _Clue(
    (uses, run, step) {
      final pushed = _dig(step, ['with', 'push']);
      if (uses != null && uses.startsWith('docker/build-push-action') && (pushed == true || pushed == 'true')) return uses.split('@').first;
      return _runMatch(run, RegExp(r'\bdocker\s+push\b'));
    },
    (_) => '컨테이너 레지스트리',
  ),
];
