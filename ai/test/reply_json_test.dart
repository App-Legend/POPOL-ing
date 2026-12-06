import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_ai/src/reply_json.dart';
import 'package:popoling_ai/src/time_text.dart';

void main() {
  group('replyJson (#193)', () {
    test('답 앞뒤에 다른 글이나 코드 블록이 있어도 { 부터 마지막 } 까지 읽는다', () {
      expect(replyJson('{"a":1}'), {'a': 1});
      expect(replyJson('결과예요.\n```json\n{"a":{"b":[1,2]}}\n```\n끝'), {
        'a': {'b': [1, 2]},
      });
    });

    test('JSON 이 아니거나 중괄호가 없으면 null', () {
      expect(replyJson('답을 만들지 못했어요'), isNull);
      expect(replyJson('{"a":'), isNull);
      expect(replyJson('} 거꾸로 {'), isNull);
      expect(replyJson('{not json}'), isNull);
    });
  });

  test('시각 글자: 두 자리와 월/일 시:분', () {
    expect(two(7), '07');
    expect(two(12), '12');
    expect(mdHm(DateTime(2026, 12, 6, 9, 5)), '12/6 09:05');
  });
}
