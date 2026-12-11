import 'dart:io';

/// 이 파일이 있으면 빌드하거나 실행해야 하는 프로젝트라 HTML 을 바로 열지 않는다.
/// popoling.yaml 은 넣지 않는다: 설정 탭에서 소개만 저장해도 생긴다.
const _projectFiles = {
  'package.json', 'pubspec.yaml', 'requirements.txt', 'pyproject.toml', 'setup.py', 'manage.py', 'go.mod', 'pom.xml', 'build.gradle', //
  'build.gradle.kts', 'Cargo.toml', 'Gemfile', 'composer.json', 'Dockerfile', //
  'docker-compose.yml', 'docker-compose.yaml', 'compose.yml', 'compose.yaml',
};

/// 서버 쪽 코드 확장자. 정적 웹페이지에도 흔한 .js·.css 는 넣지 않는다.
const _serverCode = {'py', 'java', 'kt', 'go', 'rb', 'php', 'jsp', 'cs', 'rs', 'dart', 'ts'};

/// 정적 페이지 안에 있어도 프로젝트로 보지 않는 폴더(받은 라이브러리·기록).
bool _skip(String dir) => dir.startsWith('.') || dir == 'node_modules' || dir == 'vendor';

/// [folder] 나 그 위 폴더에 `.git`(폴더, 또는 worktree 의 파일)이 있는지. 프로젝트가 저장소의 하위 폴더일 수도 있어 위로 올라가며 본다.
bool hasGitDir(String folder) {
  for (var d = Directory(folder).absolute;; d = d.parent) {
    if (FileSystemEntity.typeSync('${d.path}/.git', followLinks: false) != FileSystemEntityType.notFound) return true;
    if (d.parent.path == d.path) return false;
  }
}

/// 코드 없이 HTML 만 있는 폴더(정적 웹페이지)면 브라우저로 열 HTML 경로. index.html 이 먼저, 없으면 이름순 첫 HTML.
/// HTML 이 맨 위에 없거나, 맨 위부터 두 단계 아래까지 프로젝트 파일·서버 코드가 있으면 null(분석이 찾는 깊이와 같다). 읽을 수 없는 폴더도 null.
String? htmlPageOf(String folder) {
  String name(FileSystemEntity f) => f.uri.pathSegments.where((s) => s.isNotEmpty).last;
  bool hasCode(Directory d, int depth) {
    final List<FileSystemEntity> entries;
    try {
      entries = d.listSync(followLinks: false);
    } on FileSystemException {
      return false;
    }
    for (final e in entries) {
      final n = name(e);
      if (e is File && (_projectFiles.contains(n) || _serverCode.contains(n.split('.').last.toLowerCase()) && n.contains('.'))) return true;
      if (e is Directory && depth < 2 && !_skip(n) && hasCode(e, depth + 1)) return true;
    }
    return false;
  }

  final List<File> files;
  try {
    files = Directory(folder).listSync().whereType<File>().toList();
  } on FileSystemException {
    return null;
  }
  final html = [for (final f in files) if (RegExp(r'\.html?$', caseSensitive: false).hasMatch(name(f))) f]..sort((a, b) => name(a).compareTo(name(b)));
  if (html.isEmpty || hasCode(Directory(folder), 0)) return null;
  return (html.where((f) => name(f).toLowerCase() == 'index.html').firstOrNull ?? html.first).path;
}
