import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:popoling_runner/src/screens/device_menu.dart';

void main() {
  const pixel = (id: 'Pixel_9', name: 'Pixel 9', platform: 'android', emulator: true, off: true);

  testWidgets('목록을 읽는 동안에도 칸이 보이고, 다시 그려도 다시 읽지 않는다', (tester) async {
    final list = Completer<DeviceList?>();
    var fetches = 0;
    final model = DeviceMenuModel(applies: () async => true, fetch: () { fetches++; return list.future; }, onSelect: (_) {});
    addTearDown(model.dispose);
    model.load();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DeviceMenu(model: model))));
    await tester.pump();
    expect(find.text('기기 확인 중'), findsOneWidget);

    list.complete((targets: [pixel], selected: pixel));
    await tester.pumpAndSettle();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Row(children: [DeviceMenu(model: model, compact: true)])))); // 머리 접기
    await tester.pumpAndSettle();
    expect(find.text('Pixel 9'), findsOneWidget);
    expect(fetches, 1);
  });

  testWidgets('모바일 앱이 없으면 아무것도 그리지 않는다', (tester) async {
    final model = DeviceMenuModel(applies: () async => false, fetch: () async => null, onSelect: (_) {});
    addTearDown(model.dispose);
    model.load();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DeviceMenu(model: model))));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.smartphone), findsNothing);
  });
}
