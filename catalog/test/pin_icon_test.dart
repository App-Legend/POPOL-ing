import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:popoling_catalog/src/pin_icon.dart';
import 'package:popoling_core/ui.dart';

/// 핀 아이콘이 칠한 색들. 칠한 면(fill)이 있는지, 선(stroke)만 있는지 본다.
Finder get paint => find.descendant(of: find.byType(PinIcon), matching: find.byType(CustomPaint));

void main() {
  Future<void> show(WidgetTester tester, {required bool pinned, Color? background}) => tester.pumpWidget(MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: Center(child: PinIcon(pinned: pinned))),
      ));

  testWidgets('#302 고정 핀은 정해진 크기의 선 아이콘이다(글꼴 아이콘이 아니다)', (tester) async {
    await show(tester, pinned: false);
    expect(find.byType(Icon), findsNothing, reason: 'Windows 에서 글자로 그려지는 글꼴 아이콘을 쓰지 않는다');
    expect(tester.getSize(find.byType(PinIcon)), const Size(15, 15));
    expect(paint, findsWidgets);
  });

  testWidgets('#302 고정한 핀과 아닌 핀은 모양은 같고 선 굵기와 진하기로만 다르다(강조색 없음)', (tester) async {
    await show(tester, pinned: false);
    final off = tester.widget<CustomPaint>(paint.first).painter! as PinPainter;
    await show(tester, pinned: true);
    final on = tester.widget<CustomPaint>(paint.first).painter! as PinPainter;

    expect(on.color, isNot(C.primary), reason: '고정했다고 강조색(코랄)을 쓰지 않는다');
    expect(off.color, isNot(C.primary));
    expect(on.strokeWidth, greaterThan(off.strokeWidth), reason: '고정하면 선이 굵다');
    expect(on.color, isNot(off.color), reason: '고정하면 더 진하다');
  });

  testWidgets('#302 읽어 주는 이름이 상태를 말한다', (tester) async {
    await show(tester, pinned: true);
    expect(find.bySemanticsLabel('고정됨'), findsOneWidget);
    await show(tester, pinned: false);
    expect(find.bySemanticsLabel('고정 안 됨'), findsOneWidget);
  });
}
