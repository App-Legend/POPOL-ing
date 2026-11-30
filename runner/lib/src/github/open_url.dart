import 'dart:io';

/// 기본 브라우저로 https 주소를 연다. 셸을 거치지 않고 인자 배열로 넘긴다.
Future<void> openInBrowser(Uri url) async {
  if (!url.isScheme('https')) return; // 다른 형식(file:, 명령)은 열지 않는다
  if (Platform.isMacOS) {
    await Process.run('open', [url.toString()]);
  } else if (Platform.isWindows) {
    await Process.run('rundll32', ['url.dll,FileProtocolHandler', url.toString()]);
  }
}
