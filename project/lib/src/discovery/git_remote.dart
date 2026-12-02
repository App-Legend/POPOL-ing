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

  // [remote "origin"] 블록의 url 을 찾는다. 없으면 아무 remote 의 url.
  String? origin;
  String? any;
  String? section;
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('[')) {
      section = line;
      continue;
    }
    if (!line.startsWith('url')) continue;
    final eq = line.indexOf('=');
    if (eq < 0) continue;
    final url = line.substring(eq + 1).trim();
    if (url.isEmpty) continue;
    any ??= url;
    if (section != null && section.contains('"origin"')) origin ??= url;
  }
  final url = origin ?? any;
  return url == null ? null : _toHttps(url);
}

/// SSH·git 주소를 https 로 바꾸고 끝의 `.git` 을 뗀다. 모르는 형식은 그대로 둔다.
String _toHttps(String url) {
  var u = url;
  final scp = RegExp(r'^(?:ssh://)?git@([^:/]+)[:/](.+)$').firstMatch(u);
  if (scp != null) {
    u = 'https://${scp.group(1)}/${scp.group(2)}';
  } else if (u.startsWith('git://')) {
    u = 'https://${u.substring('git://'.length)}';
  }
  if (u.endsWith('.git')) u = u.substring(0, u.length - 4);
  return u;
}
