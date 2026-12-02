import 'dart:io';

/// 폴더가 Git 저장소면 `.git/config` 의 `origin` 원격 주소를 https 저장소 주소로 돌려준다(없으면 null).
///
/// 등록할 때 저장소 링크 기본값으로 쓴다(FR-15, AT-15). 읽기만 한다.
/// `git@github.com:u/r.git` 같은 SSH 주소도 `https://github.com/u/r` 로 바꾼다.
/// `.git` 이 파일(worktree·서브모듈)이면 건너뛴다.
Future<String?> gitRemoteUrl(String folderPath) async {
  final config = File('$folderPath${Platform.pathSeparator}.git${Platform.pathSeparator}config');
  String text;
  try {
    if (!await config.exists()) return null;
    text = await config.readAsString();
  } on FileSystemException {
    return null;
  }

  // [remote "origin"] 블록의 url 을 찾는다. 없으면 다른 [remote …] 의 url(서브모듈 url 은 제외).
  String? origin;
  String? any;
  String? section;
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('[')) {
      section = line;
      continue;
    }
    if (section == null || !section.startsWith('[remote')) continue;
    if (!line.startsWith('url')) continue;
    final eq = line.indexOf('=');
    if (eq < 0) continue;
    final url = line.substring(eq + 1).trim();
    if (url.isEmpty) continue;
    any ??= url;
    if (section.contains('"origin"')) origin ??= url;
  }
  final url = origin ?? any;
  return url == null ? null : _toHttps(url);
}

/// SSH·git 주소를 https 로 바꾼다. 사용자정보(토큰 포함)·포트를 떼고 끝의 `.git` 도 뗀다.
/// 모르는 형식(호스트를 못 읽으면)은 null.
String? _toHttps(String url) {
  Uri? uri;
  if (url.contains('://')) {
    uri = Uri.tryParse(url);
  } else {
    // scp 형식 user@host:path. 콜론이 host 와 path 를 가른다(스킴 없음).
    final scp = RegExp(r'^(?:[^@/]+@)?([^:/]+):(.+)$').firstMatch(url);
    if (scp != null) uri = Uri(scheme: 'https', host: scp.group(1), path: '/${scp.group(2)}');
  }
  if (uri == null || uri.host.isEmpty) return null; // 사용자정보·포트는 uri.host 를 쓰면 저절로 빠진다
  var path = uri.path;
  if (path.endsWith('.git')) path = path.substring(0, path.length - 4);
  return 'https://${uri.host}$path';
}
