import 'dart:io';

/// 폴더 경로를 비교하기 위한 모양으로 맞춘다(#250).
///
/// Windows 는 `\`·`/` 를 같이 쓰고 대소문자를 구분하지 않으므로, 글자 그대로 비교하면
/// 같은 폴더를 경로 모양만 바꿔 여러 번 등록한다. 디스크의 실제 경로로 맞추면
/// 대소문자·구분자·끝 구분자가 달라도 같은 폴더로 알아볼 수 있다.
///
/// OS 마다 대소문자 규칙을 따로 두지 않는 이유: 대소문자를 구분하는 파일 시스템에서는
/// 다른 이름의 폴더가 존재하지 않아 실제 경로를 물을 수 없고, 아래 글자 비교로 떨어진다.
String folderKey(String path) {
  final normalized = _normalize(path);
  try {
    // 심볼릭 링크를 풀면 macOS 의 /tmp 같은 경로가 /private/tmp 로 바뀌어 확실히 같은 폴더가 된다
    return _normalize(Directory(path).resolveSymbolicLinksSync());
  } on Object {
    return normalized; // 지워졌거나 읽을 수 없는 폴더는 글자 비교만 한다
  }
}

/// 끝 구분자를 빼고 구분자를 `/` 로 통일한다. Windows 에서만 `\` 를 구분자로 본다.
String _normalize(String path) {
  final slashes = Platform.isWindows ? path.replaceAll(r'\', '/') : path;
  return slashes.replaceAll(RegExp(r'/+$'), '');
}
