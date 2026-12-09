import 'dart:io';

/// 알려진 DB 포트. HTTP 요청을 보내면 DB 로그에 경고가 남아 확인하지 않는다.
const _dbPorts = {3306, 5432, 6379, 27017};

/// localhost:[port] 의 첫 주소(/)가 웹 화면인지. 답을 못 받았으면 null(아직 뜨는 중일 수 있어 다시 확인).
/// 상태 코드도 보는 까닭: Spring Boot 같은 API 서버는 404 오류를 HTML 로 보낸다.
Future<bool?> servesWebPage(int port) async {
  if (_dbPorts.contains(port)) return false;
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    return await () async {
      final request = await client.getUrl(Uri.parse('http://localhost:$port/'));
      request.headers.set(HttpHeaders.acceptHeader, 'text/html');
      final response = await request.close();
      return response.statusCode ~/ 100 == 2 && response.headers.contentType?.mimeType == 'text/html';
    }().timeout(const Duration(seconds: 10));
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}
