import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:popoling/copyable_lines.dart';

void main() {
  testWidgets('나뉜 글을 긁어 복사해도 줄바꿈이 남는다', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: CopyableLines(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('근거 로그'), Text('첫 줄'), Text('둘째 줄')]),
        ),
      ),
    ));
    final mouse = await tester.startGesture(tester.getTopLeft(find.text('근거 로그')), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await mouse.moveTo(tester.getBottomRight(find.text('둘째 줄')));
    await mouse.up();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);

    expect(copied, '근거 로그\n첫 줄\n둘째 줄');
  });
}
