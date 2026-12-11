import 'dart:io';

/// 이 파일이 맨 위에 있으면 빌드하거나 실행해야 하는 프로젝트라 HTML 을 바로 열지 않는다.
/// popoling.yaml 은 넣지 않는다: 설정 탭에서 소개만 저장해도 생긴다.
const _projectFiles = {
  'package.json', 'pubspec.yaml', 'requirements.txt', 'pyproject.toml', 'go.mod', 'pom.xml', 'build.gradle', 'build.gradle.kts', 'Cargo.toml', //
  'docker-compose.yml', 'docker-compose.yaml', 'compose.yml', 'compose.yaml',
};

/// 코드 없이 HTML 만 있는 폴더(정적 웹페이지)면 브라우저로 열 HTML 경로. index.html 이 먼저, 없으면 이름순 첫 HTML.
/// HTML 이 없거나 프로젝트 파일이 있으면 null. 읽을 수 없는 폴더도 null.
String? htmlPageOf(String folder) {
  final List<File> files;
  try {
    files = Directory(folder).listSync().whereType<File>().toList();
  } on FileSystemException {
    return null;
  }
  String name(File f) => f.uri.pathSegments.last;
  if (files.any((f) => _projectFiles.contains(name(f)))) return null;
  final html = [for (final f in files) if (RegExp(r'\.html?$', caseSensitive: false).hasMatch(name(f))) f]..sort((a, b) => name(a).compareTo(name(b)));
  if (html.isEmpty) return null;
  return (html.where((f) => name(f).toLowerCase() == 'index.html').firstOrNull ?? html.first).path;
}
