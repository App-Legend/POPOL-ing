import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/fix/fix_version.dart';

/// 설치할 버전 고르기(#88, FR-07): popoling.yaml 의 버전 조건에서 설치할 버전을 정한다.
void main() {
  test('조건이 없으면 node 22, java 21, python 3.12, 그 밖은 버전 없이', () {
    expect(pickVersion('node', null), '22');
    expect(pickVersion('java', null), '21');
    expect(pickVersion('python', null), '3.12');
    expect(pickVersion('go', null), '');
  });

  test('아래 경계의 주 버전을 고른다', () {
    expect(pickVersion('node', '>=20'), '20');
    expect(pickVersion('node', '20'), '20');
    expect(pickVersion('node', '=20'), '20');
    expect(pickVersion('java', '>=17'), '17');
    expect(pickVersion('node', '>=18 <21'), '18');
  });

  test('> 는 다음 주 버전', () {
    expect(pickVersion('node', '>20'), '21');
  });

  test('node 는 딱 정한 버전을 그대로, 다른 도구는 주 버전만', () {
    expect(pickVersion('node', '20.11.1'), '20.11.1');
    expect(pickVersion('java', '17'), '17');
  });

  test('python 은 두 자리, 한 자리면 정하지 못함', () {
    expect(pickVersion('python', '>=3.12'), '3.12');
    expect(pickVersion('python', '>=3'), isNull);
  });

  test('아래 경계가 없거나 고른 버전이 조건에 안 맞으면 정하지 못함(null)', () {
    expect(pickVersion('node', '<20'), isNull);
    expect(pickVersion('node', '>=20 <20'), isNull);
    expect(pickVersion('node', '>=20.5'), isNull, reason: '20 은 20.5 이상이 아니다');
    expect(pickVersion('node', '최신'), isNull);
  });

  test('go·git·docker 는 버전을 고르지 않는다(최신 설치)', () {
    expect(pickVersion('go', '>=1.22'), '');
    expect(pickVersion('git', null), '');
  });
}
