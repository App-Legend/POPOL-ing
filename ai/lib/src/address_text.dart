// 보낼 글에 검사 주소를 넣을 때 호스트·쿼리를 빼는 규칙. 실패 원인 분석(AI-02)이 쓴다.

/// 모양을 알 수 없는 주소 대신 보내는 말.
const hiddenAddress = '(주소 생략)';

/// 검사한 곳에서 호스트를 빼고 경로만 남긴다. 쿼리·조각도 뺀다(비밀값이 섞일 수 있어서).
///
/// `GET http://localhost:8080/health?token=x` → `GET /health`, `localhost:3306` → `포트 3306`.
/// 모양을 알 수 없으면 원문을 보내지 않고 [hiddenAddress] 로 바꾼다(예: `http://` 를 빠뜨린 주소).
String stripHost(String target) {
  final m = RegExp(r'^(?:([A-Z]+)\s+)?(\S+)$').firstMatch(target.trim());
  if (m == null) {
    return hiddenAddress;
  }
  final method = m[1];
  String withMethod(String s) => method == null ? s : '$method $s';
  final address = m[2]!;
  final uri = Uri.tryParse(address);
  if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.hasAuthority) {
    return withMethod(uri.path.isEmpty ? '/' : uri.path);
  }
  if (uri != null && address.startsWith('/')) {
    return withMethod(uri.path);
  }
  final port = RegExp(r'^[^/?#]+:(\d+)$').firstMatch(address);
  if (port != null) {
    return '포트 ${port[1]}';
  }
  return withMethod(hiddenAddress);
}
