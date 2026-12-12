import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_project/src/config_path_label.dart';

void main() {
  group('설정 위치 → 화면의 칸 이름 (#56)', () {
    test('실행 항목의 의존을 화면 라벨로 바꾼다', () {
      expect(whereInConfig('services[0].dependsOn'), '1번째 항목 · 먼저 시작할 항목');
      expect(whereInConfig('services[2].dependsOn[0]'), '3번째 항목 · 먼저 시작할 항목');
    });

    test('명령·포트 같은 항목 안의 칸도 화면 라벨로 바꾼다', () {
      expect(whereInConfig('services[0].command[2]'), '1번째 항목 · 명령');
      expect(whereInConfig('services[0].ports'), '1번째 항목 · 포트');
      expect(whereInConfig('services[1].ready.type'), '2번째 항목 · 준비 확인 · 종류');
      expect(whereInConfig('services[0].envFile'), '1번째 항목 · 비밀값 파일');
    });

    test('도구와 검사도 화면 라벨로 바꾼다', () {
      expect(whereInConfig('requires[0].cli'), '1번째 도구 · 도구 이름');
      expect(whereInConfig('checks[0].url'), '1번째 검사 · 주소');
    });

    test('모르는 키는 원래 이름을 그대로 둔다', () {
      expect(whereInConfig('services[0].servces'), '1번째 항목 · servces');
      expect(whereInConfig('servces'), 'servces');
    });
  });
}
