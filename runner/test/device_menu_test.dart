import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:popoling_runner/src/screens/device_menu.dart';

void main() {
  testWidgets('목록을 읽는 동안에도 칸이 보이고, 다 읽으면 고른 기기 이름', (tester) async {
    final list = Completer<DeviceList?>();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DeviceMenu(applies: () async => true, load: () => list.future, onSelect: (_) {}))));
    await tester.pump();
    expect(find.text('기기 확인 중'), findsOneWidget);

    const pixel = (id: 'Pixel_9', name: 'Pixel 9', platform: 'android', emulator: true, off: true);
    list.complete((targets: [pixel], selected: pixel));
    await tester.pumpAndSettle();
    expect(find.text('Pixel 9'), findsOneWidget);
  });

  testWidgets('모바일 앱이 없으면 아무것도 그리지 않는다', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DeviceMenu(applies: () async => false, load: () async => null, onSelect: (_) {}))));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.smartphone), findsNothing);
  });
}
