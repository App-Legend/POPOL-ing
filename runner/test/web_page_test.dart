import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_runner/src/github/open_url.dart';
import 'package:popoling_runner/src/ready/web_page.dart';

void main() {
  Future<bool?> check(int status, ContentType type) async {
    final server = await HttpServer.bind('localhost', 0);
    server.listen((r) => r.response
      ..statusCode = status
      ..headers.contentType = type
      ..close());
    addTearDown(() => server.close(force: true));
    return servesWebPage(server.port);
  }

  test('2xx HTML 만 웹 화면으로 본다', () async {
    expect(await check(200, ContentType.html), true);
    expect(await check(200, ContentType.json), false);
    expect(await check(404, ContentType.html), false, reason: 'API 서버의 오류 화면');
  });

  test('HTTP 가 아닌 답은 연달아 3번일 때만 웹 화면이 아니라고 본다(한 번은 뜨는 도중일 수 있다)', () async {
    final server = await ServerSocket.bind('localhost', 0);
    server.listen((s) => s
      ..write('not http\r\n\r\n')
      ..close());
    addTearDown(server.close);
    expect(await servesWebPage(server.port), isNull);
    expect(await servesWebPage(server.port), isNull);
    expect(await servesWebPage(server.port), false);
  });

  test('브라우저로는 https 와 이 컴퓨터의 http 만 연다', () {
    expect(canOpen(Uri.parse('http://localhost:5173')), true);
    expect(canOpen(Uri.parse('https://github.com')), true);
    expect(canOpen(Uri.parse('http://example.com')), false);
    expect(canOpen(Uri.parse('file:///etc/passwd')), false);
  });
}
