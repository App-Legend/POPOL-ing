import 'package:popoling_core/models.dart';

import 'folder_reader.dart';

/// 부분(구성 요소)의 표지 파일. 앞에 있을수록 먼저 본다. Compose 파일은 부분 표지가 아니다.
const markerFiles = ['package.json', 'pubspec.yaml', 'pom.xml', 'build.gradle', 'build.gradle.kts', 'pyproject.toml', 'requirements.txt'];

/// 부분 폴더의 상대 경로 `rel` 을 붙인다. 루트(`.`)면 이름 그대로.
String inPart(String part, String name) => part == '.' ? name : '$part/$name';

/// 한 부분의 의존성. 이름 목록과, 이름을 뽑기 어려운 파일(gradle·pom·pyproject)의 원문.
class Dependencies {
  const Dependencies(this.names, this.raw);

  static const none = Dependencies({}, '');

  final Set<String> names;
  final String raw;

  /// 이름이 정확히 같거나, 원문에 들어 있으면 있다고 본다. 짧은 이름(`pg` 등)은 원문의 다른 낱말에 섞여 있을 수 있어 이름으로만 본다.
  bool has(String name) => names.contains(name) || (name.length >= 5 && raw.contains(name));

  /// `@aws-sdk/` 처럼 앞부분이 같은 이름이 있는가.
  bool hasPrefix(String prefix) => names.any((n) => n.startsWith(prefix)) || raw.contains(prefix);

  /// 근거 detail 로 쓸 실제 이름. 없으면 [name].
  String found(String name) => names.firstWhere((n) => n == name || n.startsWith(name), orElse: () => name);
}

/// 부분 하나의 의존성을 읽는다. 표지 파일이 여러 개면 모두 합친다.
Future<Dependencies> partDependencies(FolderReader r, String part) async {
  final names = <String>{};
  final raw = StringBuffer();
  final pkg = await r.json(inPart(part, 'package.json'));
  if (pkg != null) {
    for (final key in ['dependencies', 'devDependencies']) {
      if (pkg[key] case final Map m) names.addAll(m.keys.cast<String>());
    }
  }
  if (await r.yaml(inPart(part, 'pubspec.yaml')) case final Map y) {
    if (y['dependencies'] case final Map d) names.addAll(d.keys.cast<String>());
  }
  if (await r.text(inPart(part, 'requirements.txt')) case final String t) {
    for (final line in t.split('\n')) {
      final name = line.trim().split(RegExp(r'[=<>~!;\[\s]')).first.toLowerCase();
      if (name.isNotEmpty && !name.startsWith('#')) names.add(name);
    }
  }
  for (final f in ['pyproject.toml', 'build.gradle', 'build.gradle.kts', 'pom.xml']) {
    if (await r.text(inPart(part, f)) case final String t) raw.writeln(t.toLowerCase());
  }
  return Dependencies(names, raw.toString());
}

/// 소스가 아닌 폴더. 한 단계 더 내려갈 때 이 이름은 건너뛴다(예제·문서 안의 package.json 을 부분으로 보지 않게).
const _nonSourceDirs = {'docs', 'doc', 'example', 'examples', 'sample', 'samples', 'test', 'tests', 'scripts'};

/// 프로젝트 루트와 바로 아래 폴더 중 표지 파일이 있는 곳을 부분으로 본다. 경로순(루트 `.` 가 먼저).
/// 표지 파일이 없는 폴더(`Frontend`, `apps`)는 그 바로 아래까지 한 번 더 본다. 부분인 폴더 안은 더 내려가지 않는다.
Future<List<ProjectPart>> findParts(FolderReader r) async {
  final parts = <ProjectPart>[];
  final root = await _part(r, '.');
  if (root != null) parts.add(root);
  // Flutter 앱의 OS 폴더는 앱의 일부다. `android/build.gradle` 을 Java 서버로 보면 `./gradlew bootRun` 항목이 생긴다
  final own = root != null && root.stack.contains('Flutter') ? await flutterPlatformDirs(r, '.') : const <String>{};
  for (final dir in await r.childDirs()) {
    if (own.contains(dir)) continue;
    final part = await _part(r, dir);
    if (part != null) {
      parts.add(part);
      continue;
    }
    if (_nonSourceDirs.contains(dir.toLowerCase())) continue;
    for (final sub in await r.childDirs(dir)) {
      if (_nonSourceDirs.contains(sub.toLowerCase())) continue;
      if (await _part(r, '$dir/$sub') case final nested?) parts.add(nested);
    }
  }
  return parts;
}

Future<ProjectPart?> _part(FolderReader r, String dir) async {
  for (final marker in markerFiles) {
    final rel = inPart(dir, marker);
    if (!await r.exists(rel)) continue;
    final deps = await partDependencies(r, dir);
    final evidence = Evidence(path: rel);
    switch (marker) {
      case 'package.json':
        if (await r.json(rel) == null) continue; // 깨진 파일은 건너뛴다
        final front = [if (deps.has('react')) 'React', if (deps.has('next')) 'Next.js', if (deps.has('vue')) 'Vue', if (deps.has('vite')) 'Vite'];
        final back = [if (deps.has('express')) 'Express', if (deps.has('@nestjs/core')) 'NestJS'];
        final role = front.isNotEmpty ? PartRole.frontend : back.isNotEmpty ? PartRole.backend : PartRole.other;
        return ProjectPart(path: dir, role: role, stack: ['Node.js', ...front, ...back], evidence: evidence);
      case 'pubspec.yaml':
        final flutter = deps.names.contains('flutter');
        // OS 폴더가 없는 Flutter 폴더는 라이브러리다. 실행 항목으로 만들면 `flutter run` 이 실패한다
        final app = flutter && (await flutterPlatformDirs(r, dir)).isNotEmpty;
        return ProjectPart(path: dir, role: app ? PartRole.app : PartRole.other, stack: [flutter ? 'Flutter' : 'Dart'], evidence: evidence);
      case 'pom.xml' || 'build.gradle' || 'build.gradle.kts':
        return ProjectPart(path: dir, role: PartRole.backend, stack: ['Java', if (deps.has('spring-boot')) 'Spring Boot'], evidence: evidence);
      default: // pyproject.toml, requirements.txt
        final web = [if (deps.has('django')) 'Django', if (deps.has('fastapi')) 'FastAPI', if (deps.has('flask')) 'Flask'];
        return ProjectPart(path: dir, role: PartRole.backend, stack: ['Python', ...web], evidence: evidence);
    }
  }
  return null;
}

/// Flutter 부분에 있는 OS 폴더(`flutter create` 가 만든다).
Future<Set<String>> flutterPlatformDirs(FolderReader r, String dir) async => {
      for (final os in const ['windows', 'macos', 'linux', 'android', 'ios', 'web'])
        if (await r.exists(inPart(dir, os))) os,
    };

/// 카테고리 뱃지: Flutter 앱의 OS 폴더와 웹 프론트엔드로 정한다. 순서는 데스크톱 앱 · Windows · macOS · 모바일 · 웹.
Future<List<String>> findPlatforms(FolderReader r, List<ProjectPart> parts) async {
  final os = <String>{
    for (final p in parts)
      if (p.role == PartRole.app && p.stack.contains('Flutter')) ...await flutterPlatformDirs(r, p.path),
  };
  return [
    if (os.contains('windows') || os.contains('macos') || os.contains('linux')) '데스크톱 앱',
    if (os.contains('windows')) 'Windows',
    if (os.contains('macos')) 'macOS',
    if (os.contains('android') || os.contains('ios')) '모바일',
    if (os.contains('web') || parts.any((p) => p.role == PartRole.frontend)) '웹',
  ];
}

/// 한 줄 설명: 루트 `package.json` 의 description, 없으면 README 첫 문단(제목 줄 빼고, 120자까지).
Future<String?> findSummary(FolderReader r) async {
  if ((await r.json('package.json'))?['description'] case final String d when d.trim().isNotEmpty) return d.trim();
  for (final name in ['README.md', 'readme.md', 'README']) {
    final t = await r.text(name);
    if (t == null) continue;
    final paragraph = <String>[];
    for (final line in t.split('\n').map((l) => l.trim())) {
      if (line.isEmpty) {
        if (paragraph.isNotEmpty) break;
        continue;
      }
      if (line.startsWith('#') || line.startsWith('![') || line.startsWith('[![') || line.startsWith('<')) continue; // 제목·그림·HTML 줄
      paragraph.add(line);
    }
    if (paragraph.isEmpty) continue;
    final s = paragraph.join(' ');
    return s.runes.length > 120 ? String.fromCharCodes(s.runes.take(120)) : s;
  }
  return null;
}
