import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/system_http_probe.dart';
import 'package:popoling_core/testing.dart';

void main() {
  late HttpServer server;
  late String base;
  late int freePort;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final response = request.response;
      switch (request.uri.path) {
        case '/ok':
          response.statusCode = 200;
          response.write('hello');
        case '/error':
          response.statusCode = 500;
        case '/moved':
          response.statusCode = 302;
          response.headers.set('location', '/error');
        case '/slow':
          await Future<void>.delayed(const Duration(seconds: 2));
      }
      await response.close();
    });
    base = 'http://127.0.0.1:${server.port}';
    final spare = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    freePort = spare.port;
    await spare.close();
  });
  tearDown(() => server.close(force: true));

  final probe = SystemHttpProbe();

  group('SystemHttpProbe', () {
    httpProbeContract(() async => HttpProbeFixture(
          probe: probe,
          okUrl: '$base/ok',
          errorUrl: '$base/error',
          downUrl: 'http://127.0.0.1:$freePort/health',
        ));
  });

  test('리다이렉트는 따라가지 않고 3xx 를 응답으로 본다', () async {
    final result = await probe.get('$base/moved');
    expect((result.ok, result.statusCode), (true, 302));
  });

  test('기대 코드가 다르면 이유에 기대·받은 코드를 적는다', () async {
    final result = await probe.get('$base/error');
    expect(result.failureReason, '기대 200~399, 받은 500');
  });

  test('대기 시간 안에 답이 없으면 응답 없음', () async {
    final result = await probe.get('$base/slow', timeout: const Duration(milliseconds: 300));
    expect((result.ok, result.statusCode, result.failureReason), (false, null, '응답 없음 (0.3초 안에 답이 없음)'));
  });

  test('연결이 거부되면 연결 거부', () async {
    final result = await probe.get('http://127.0.0.1:$freePort/');
    expect(result.failureReason, '연결 거부');
  });

  test('없는 주소는 주소를 찾을 수 없음', () async {
    final result = await probe.get('http://no-such-host.invalid/');
    expect(result.failureReason, '주소를 찾을 수 없음');
  });

  group('주소 안 비밀값 가리기', () {
    test('결과에는 가린 주소를 남기고, 요청은 원래 주소로 보낸다', () async {
      final url = 'http://admin:pa55word@127.0.0.1:${server.port}/ok?token=abc123&page=2';
      final result = await probe.get(url);
      expect(result.ok, isTrue, reason: '원래 주소로 요청해야 200 이 온다');
      expect(result.target, 'GET http://••••••@127.0.0.1:${server.port}/ok?token=••••••&page=2');
      expect(result.target, isNot(contains('pa55word')));
      expect(result.target, isNot(contains('abc123')));
    });

    test('주소 형식이 잘못돼도 가린다', () async {
      final result = await probe.get('ftp://admin:pa55word@example.com/');
      expect(result.target, 'GET ftp://••••••@example.com/');
    });

    test('maskUrlSecrets', () {
      expect(maskUrlSecrets('https://ghp_abcdef123456@github.com/a'), 'https://••••••@github.com/a');
      expect(maskUrlSecrets('https://api.example.com/health?api_key=k1&x=1'), 'https://api.example.com/health?api_key=••••••&x=1');
      expect(maskUrlSecrets('https://a.dev/h?X-Amz-Signature=s1;Password=p'), 'https://a.dev/h?X-Amz-Signature=••••••;Password=••••••');
      expect(maskUrlSecrets('https://a.dev/cb#access_token=t1'), 'https://a.dev/cb#access_token=••••••');
      expect(maskUrlSecrets('http://localhost:8080/actuator/health'), 'http://localhost:8080/actuator/health');
      expect(maskUrlSecrets('http://localhost:5173/?page=2&sort=name'), 'http://localhost:5173/?page=2&sort=name');
      expect(maskUrlSecrets('http://a.dev/?token='), 'http://a.dev/?token=', reason: '빈 값은 가릴 것이 없다');
    });
  });
}
