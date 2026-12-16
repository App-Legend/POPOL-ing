import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_ai/src/address_text.dart';

void main() {
  group('stripHost', () {
    test('호스트·쿼리·조각을 빼고 경로만 남긴다', () {
      expect(stripHost('GET http://localhost:8080/actuator/health'), 'GET /actuator/health');
      expect(stripHost('GET http://localhost:8080/health?token=abc#x'), 'GET /health');
      expect(stripHost('GET https://api.example.com'), 'GET /');
    });

    test('포트 검사는 포트 번호만 남긴다', () {
      expect(stripHost('localhost:3306'), '포트 3306');
      expect(stripHost('db.internal:5432'), '포트 5432');
    });

    test('모르는 모양의 주소는 원문 대신 주소 생략으로 보낸다', () {
      expect(stripHost('GET localhost:8080/health?sig=abc'), 'GET (주소 생략)', reason: 'http:// 를 빠뜨린 주소');
      expect(stripHost('GET http:/host/x?sig=1'), 'GET (주소 생략)');
      expect(stripHost('GET http://host/a b?sig=1'), '(주소 생략)', reason: '공백이 든 주소');
      expect(stripHost('host/x?sig=1'), '(주소 생략)');
    });

    test('경로만 있는 주소는 쿼리를 빼고 그대로 쓴다', () {
      expect(stripHost('GET /health?sig=abc'), 'GET /health');
    });
  });
}
