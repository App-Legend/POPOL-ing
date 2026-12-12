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

/// 포폴링이 아직 실행하지 못하는 종류의 표시(게임 엔진·아두이노·C·C++·C#·PHP·Ruby·Rust).
const _comingSoonFiles = {'ProjectVersion.txt', 'project.godot', 'platformio.ini', 'CMakeLists.txt', 'composer.json', 'Gemfile', 'Cargo.toml'};
const _comingSoonExts = {'uproject', 'ino', 'gd', 'sln', 'csproj', 'cs', 'c', 'cpp', 'cc', 'php', 'rb', 'rs'};

/// 실행 방법을 찾거나 추천하는 언어(Node·Python·Go·Java·Flutter·Docker)의 표시.
const _supportedFiles = {
  'package.json', 'pubspec.yaml', 'requirements.txt', 'pyproject.toml', 'setup.py', 'manage.py', 'go.mod', 'pom.xml', 'build.gradle', //
  'build.gradle.kts', 'docker-compose.yml', 'docker-compose.yaml', 'compose.yml', 'compose.yaml',
};
const _supportedExts = {'py', 'go', 'java', 'kt', 'js', 'mjs', 'ts', 'dart'};

/// 포폴링이 아직 실행하지 못하는 종류의 프로젝트인지. 맨 위부터 두 단계 아래까지(분석과 같은 깊이) [_comingSoonFiles] 같은 표시를 찾고,
/// 지원하는 언어의 표시가 하나라도 있으면 아니라고 본다(실행 방법을 못 찾았을 뿐 설정 탭에서 적을 수 있다).
/// Unity 의 Library·obj 처럼 만들어진 폴더는 건너뛴다.
bool isComingSoonProject(String folder) {
  var soon = false;
  bool supported(Directory d, int depth) {
    final List<FileSystemEntity> entries;
    try {
      entries = d.listSync(followLinks: false);
    } on FileSystemException {
      return false;
    }
    for (final e in entries) {
      final n = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final ext = n.contains('.') ? n.split('.').last.toLowerCase() : '';
      if (e is File) {
        if (_supportedFiles.contains(n) || _supportedExts.contains(ext)) return true;
        if (_comingSoonFiles.contains(n) || _comingSoonExts.contains(ext)) soon = true;
      } else if (e is Directory && depth < 2 && !_skip(n) && !const {'Library', 'Temp', 'obj', 'bin', 'build'}.contains(n) && supported(e, depth + 1)) {
        return true;
      }
    }
    return false;
  }

  return !supported(Directory(folder), 0) && soon;
}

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
