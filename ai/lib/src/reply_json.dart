import 'dart:convert';

/// AI 답에서 JSON 객체를 꺼낸다. 첫 `{` 부터 마지막 `}` 까지 읽어, 앞뒤 설명이나 코드 블록(```json)을 무시한다.
/// 없거나 JSON 객체가 아니면 null.
///
/// AI-01·02·03·04 가 같이 쓴다(#193). 답 모양이 바뀌면(예: 다른 감싸기) 여기 한 곳만 고친다.
Map<String, Object?>? replyJson(String reply) {
  final start = reply.indexOf('{');
  final end = reply.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    final json = jsonDecode(reply.substring(start, end + 1));
    return json is Map<String, Object?> ? json : null;
  } on FormatException {
    return null;
  }
}
