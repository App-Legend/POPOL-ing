import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_catalog/src/field/field_data.dart';
import 'package:popoling_catalog/src/field/field_motion.dart';
import 'package:popoling_catalog/src/field/field_panel.dart';

void main() {
  test('장면 0 은 원래 그림 그대로', () {
    expect(fieldSprite(FieldPose.run, 0), spriteRun);
    expect(fieldSprite(FieldPose.fallen, 6), spriteFallen); // 별이 모두 켜진 장면
    expect(fieldSprite(FieldPose.wait, 0), spriteWait);
  });

  test('달리기: 홀수 장면은 다리를 모으고 윗몸이 1칸 올라가며 속도선이 밀린다', () {
    final a = fieldSprite(FieldPose.run, 0);
    final b = fieldSprite(FieldPose.run, 1);
    expect(b, isNot(a));
    double top(List<PixelRect> s) => s.map((r) => r.$2).reduce((p, q) => p < q ? p : q);
    expect(top(b), top(a) - 1);
    final legsA = a.where((r) => r.$2 >= 69 && r.$5 != 0xB2F4E9E2).toSet();
    final legsB = b.where((r) => r.$2 >= 69 && r.$5 != 0xB2F4E9E2).toSet();
    expect(legsB, isNot(legsA));
    expect(fieldSprite(FieldPose.run, 2), a, reason: '짝수 장면은 다시 펼친 다리');
  });

  test('넘어짐: 별 하나씩 차례로 꺼진다', () {
    int stars(int frame) => fieldSprite(FieldPose.fallen, frame).where((r) => r.$5 == 0xFFFFD27A).length;
    final all = stars(6);
    expect(stars(0), lessThan(all));
    expect(stars(2), lessThan(all));
    expect(stars(4), lessThan(all));
    expect(fieldSprite(FieldPose.fallen, 0), isNot(fieldSprite(FieldPose.fallen, 2)), reason: '꺼지는 별이 바뀐다');
  });

  test('대기: 4·5 장면에만 윗몸이 들썩인다', () {
    expect(fieldSprite(FieldPose.wait, 3), spriteWait);
    expect(fieldSprite(FieldPose.wait, 4), isNot(spriteWait));
    expect(fieldSprite(FieldPose.wait, 6), spriteWait);
  });

  test('빈 레인은 움직이지 않는다', () {
    for (var f = 0; f < fieldFrameCount; f++) {
      expect(fieldSprite(FieldPose.empty, f), spriteEmpty);
    }
  });

  test('벤치 z 는 떠오르며 흐려지고, 두 z 는 반 바퀴 어긋난다', () {
    final z0 = fieldSleepZs(0);
    final z3 = fieldSleepZs(3);
    expect(z3[0].$1, greaterThan(z0[0].$1));
    expect(z3[0].$2, lessThan(z0[0].$2));
    expect(z0[1], fieldSleepZs(4)[0]);
  });
}
