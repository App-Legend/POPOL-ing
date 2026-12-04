import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_project/src/discovery/widgets/candidate_list.dart';

void main() {
  const a = DiscoveredProject(folderPath: '/Users/me/Desktop/hur', name: 'HUR', markers: ['.git']);
  const b = DiscoveredProject(folderPath: '/Users/me/dev/blog', name: 'blog', markers: ['package.json']);
  const shop = DiscoveredProject(folderPath: '/Users/me/dev/shop', name: 'shop', registeredId: 'shop');

  late StreamController<DiscoveredProject> found;
  late List<List<DiscoveredProject>> registered;
  setUp(() {
    found = StreamController();
    registered = [];
  });

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1280, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: CandidateList(found: found.stream, home: '/Users/me', onRegister: registered.add))),
    ));
  }

  testWidgets('후보가 이름·경로(~ 로 줄임)와 함께 보이고 이미 등록됨은 고를 수 없다', (t) async {
    await pump(t);
    found..add(a)..add(b)..add(shop);
    await t.pump();
    expect(find.text('이 PC에서 프로젝트로 보이는 폴더 3건'), findsOneWidget);
    expect(find.text('찾는 중… 3건'), findsOneWidget);
    expect(find.text('~/Desktop/hur'), findsOneWidget);
    expect(find.text('이미 등록됨'), findsOneWidget);
    final boxes = t.widgetList<Checkbox>(find.byType(Checkbox)).toList();
    expect(boxes.last.onChanged, isNull);
    await found.close();
    await t.pump();
    expect(find.text('찾는 중… 3건'), findsNothing);
  });

  testWidgets('[멈추기] 를 누르면 그 뒤 후보는 더해지지 않는다', (t) async {
    await pump(t);
    found.add(a);
    await t.pump();
    await t.tap(find.text('멈추기'));
    await t.pump();
    found.add(b);
    await t.pump();
    expect(find.text('HUR'), findsOneWidget);
    expect(find.text('blog'), findsNothing);
    expect(find.text('멈추기'), findsNothing);
  });

  testWidgets('두 개를 골라 [선택한 2개 등록] 하면 그 둘을 넘긴다', (t) async {
    await pump(t);
    found..add(a)..add(b);
    await t.pump();
    final regButton = find.widgetWithText(FilledButton, '선택한 0개 등록');
    expect(t.widget<FilledButton>(regButton).onPressed, isNull);
    await t.tap(find.byType(Checkbox).at(0));
    await t.tap(find.byType(Checkbox).at(1));
    await t.pump();
    await t.tap(find.text('선택한 2개 등록'));
    expect(registered.single.map((d) => d.name), ['HUR', 'blog']);
  });
}
