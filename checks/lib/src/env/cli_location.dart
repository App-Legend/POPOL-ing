/// 명령 파일이 PATH 의 어디에 있는지 찾는다(환경 점검 탭 "설치 위치" 칸). 실행하지 않고 파일이 있는지만 본다.
///
/// OS별 차이는 이 파일에만 둔다: Windows 는 `;` 로 나눈 PATH 와 PATHEXT(`.exe`·`.cmd` 등),
/// macOS 는 `:` 로 나눈 PATH 에서 이름 그대로 찾는다.
library;

import 'dart:io';

/// [cli] 의 위치를 찾는다. 못 찾으면 null.
String? locateCli(
  String cli, {
  required String path,
  required bool windows,
  String pathExt = '.COM;.EXE;.BAT;.CMD',
  required bool Function(String file) exists,
}) {
  final sep = windows ? ';' : ':';
  final slash = windows ? r'\' : '/';
  final exts = windows
      ? pathExt.split(';').map((e) => e.toLowerCase()).where((e) => const {'.com', '.exe', '.bat', '.cmd'}.contains(e)).toList()
      : const [''];
  for (final dir in path.split(sep).where((d) => d.isNotEmpty)) {
    final base = dir.endsWith(slash) ? dir : '$dir$slash';
    for (final ext in exts) {
      final file = '$base$cli$ext';
      if (exists(file)) return file;
    }
  }
  return null;
}

/// 이 컴퓨터(앱이 받은 PATH)에서 [cli] 의 위치.
String? locateCliForPlatform(String cli) {
  final env = Platform.environment;
  return locateCli(
    cli,
    path: env['PATH'] ?? env['Path'] ?? '',
    windows: Platform.isWindows,
    pathExt: env['PATHEXT'] ?? '.COM;.EXE;.BAT;.CMD',
    exists: (f) => File(f).existsSync(),
  );
}
