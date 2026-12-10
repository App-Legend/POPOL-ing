import 'dart:io';

/// 알려진 DB·메시지 서버 포트. HTTP 요청을 보내면 그쪽 로그에 오류가 남아 확인하지 않는다. 1883·8883 은 MQTT(mosquitto).
const _dbPorts = {3306, 5432, 6379, 27017, 1883, 8883};

/// 포트마다 연달아 받은 "HTTP 가 아닌 답" 횟수. 서버가 뜨는 도중 연결이 끊긴 한 번은 [HttpException] 이라, 한 번으로 웹 화면이 아니라고 끝내지 않는다.
final _notHttp = <int, int>{};
const _notHttpLimit = 3;

/// localhost:[port] 의 첫 주소(/)가 웹 화면인지. 답을 못 받았으면 null(아직 뜨는 중일 수 있어 다시 확인).
/// 상태 코드도 보는 까닭: Spring Boot 같은 API 서버는 404 오류를 HTML 로 보낸다.
Future<bool?> servesWebPage(int port) async {
  if (_dbPorts.contains(port)) return false;
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final isPage = await () async {
      final request = await client.getUrl(Uri.parse('http://localhost:$port/'));
      request.headers.set(HttpHeaders.acceptHeader, 'text/html');
      final response = await request.close();
      return response.statusCode ~/ 100 == 2 && response.headers.contentType?.mimeType == 'text/html';
    }().timeout(const Duration(seconds: 10));
    _notHttp.remove(port);
    return isPage;
  } on HttpException {
    // 연달아 HTTP 가 아닌 답이 오면(MQTT·DB 등) 웹 화면이 아니니 다시 묻지 않는다. 한두 번은 뜨는 도중일 수 있어 다시 확인한다.
    return (_notHttp[port] = (_notHttp[port] ?? 0) + 1) >= _notHttpLimit ? false : null;
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}
