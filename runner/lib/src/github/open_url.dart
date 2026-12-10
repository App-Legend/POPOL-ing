import 'dart:io';

/// https 주소와 이 컴퓨터의 http 주소만 연다. 다른 형식(file:, 명령)은 열지 않는다.
bool canOpen(Uri url) => url.isScheme('https') || (url.isScheme('http') && const {'localhost', '127.0.0.1', '::1'}.contains(url.host));

/// 기본 브라우저로 [canOpen] 인 주소를 연다. 셸을 거치지 않고 인자 배열로 넘긴다.
Future<void> openInBrowser(Uri url) async {
  if (!canOpen(url)) return;
  if (Platform.isMacOS) {
    await Process.run('open', [url.toString()]);
  } else if (Platform.isWindows) {
    await Process.run('rundll32', ['url.dll,FileProtocolHandler', url.toString()]);
  }
}

/// 파일을 OS 기본 프로그램으로 연다. 셸을 거치지 않고 인자 배열로 넘긴다. 열지 못하면 예외를 던져 화면이 안내하게 한다.
Future<void> openFileWithDefaultApp(String path) async {
  if (!await File(path).exists()) throw FileSystemException('파일이 없어요', path);
  final ProcessResult r;
  if (Platform.isMacOS) {
    r = await Process.run('open', [path]);
  } else if (Platform.isWindows) {
    r = await Process.run('rundll32', ['url.dll,FileProtocolHandler', path]);
  } else {
    throw UnsupportedError('이 OS에서는 파일 열기를 지원하지 않아요');
  }
  if (r.exitCode != 0) throw ProcessException(Platform.isMacOS ? 'open' : 'rundll32', [path], '${r.stderr}', r.exitCode);
}

/// 폴더를 OS 파일 관리자(Finder·탐색기)로 연다. 셸을 거치지 않고 인자 배열로 넘긴다. 열지 못하면 예외를 던져 화면이 안내하게 한다.
Future<void> openFolderInFileManager(String path) async {
  if (!await Directory(path).exists()) throw FileSystemException('폴더가 없어요', path);
  if (Platform.isMacOS) {
    final r = await Process.run('open', [path]);
    if (r.exitCode != 0) throw ProcessException('open', [path], '${r.stderr}', r.exitCode);
  } else if (Platform.isWindows) {
    await Process.run('explorer', [path]); // 탐색기는 잘 열려도 종료 코드가 1 이라 코드를 보지 않는다
  } else {
    throw UnsupportedError('이 OS에서는 폴더 열기를 지원하지 않아요');
  }
}

