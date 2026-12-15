import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui/add_check_dialog.dart';
import 'package:popoling_core/ui/widgets.dart';
import 'package:popoling_core/ui/detected_checks_dialog.dart';

const _services = <ServiceConfig>[
  ProcessService(id: 'api', command: ['x'], ports: [8080]),
  ProcessService(id: 'web', command: ['x'], ports: [5174]),
  ProcessService(id: 'worker', command: ['x'], ports: [9000]),
  ComposeService(id: 'db', file: './compose.yaml'),
];

CheckSuggestion _url(String name, List<String> urls, {String? note}) =>
    CheckSuggestion(name: name, note: note, options: [for (final u in urls) CheckConfig(name: name, url: u)]);

final _suggestions = {
  'api': _url('api 헬스', ['http://localhost:8080/health', 'http://localhost:8080/healthz']),
  'web': _url('web 헬스', ['http://localhost:5174/']),
  'worker': _url('worker 헬스', ['http://localhost:9000/'], note: '못 찾음'),
  'db': const CheckSuggestion(name: 'db 포트', portOnly: true),
};

class _SlowProbe extends FakeCheckSuggester {
  _SlowProbe() : super(suggestions: _suggestions);
  final probes = <Completer<ProbeResult?>>[];

  @override
  Future<ProbeResult?> tryOnce(CheckConfig check) {
    probes.add(Completer());
    return probes.last.future;
  }
}

void main() {
  late List<List<CheckConfig>?> saved;
  setUp(() => saved = []);

  Future<void> open(WidgetTester tester, CheckSuggester suggester, {List<CheckConfig> existing = const []}) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => saved.add(await showDetectedChecksDialog(
              context,
              project: Project(id: 'shop', name: 'shop', folderPath: '/shop', registeredAt: DateTime(2026)),
              services: _services,
              existing: existing,
              suggester: suggester,
            )),
            child: const Text('열기'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
  }

  testWidgets('처음에는 아무것도 고르지 않고, 누른 것만 돌려준다', (tester) async {
    await open(tester, FakeCheckSuggester(suggestions: _suggestions, probe: const ProbeResult(target: '', ok: false, statusCode: 404)));
    expect(find.text('0개 추가'), findsOneWidget);
    expect(find.text('404 응답'), findsNWidgets(4));
    expect(find.text('포트를 몰라 뺀 항목: db'), findsOneWidget);

    await tester.tap(find.text('api 헬스').first);
    await tester.tap(find.text('web 헬스'));
    await tester.tap(find.text('worker 헬스'));
    await tester.tap(find.text('web 헬스')); // 다시 누르면 선택이 풀린다
    await tester.pumpAndSettle();
    await tester.tap(find.text('2개 추가'));
    await tester.pumpAndSettle();
    expect([for (final c in saved.single!) c.toMap()], [
      {'name': 'api 헬스', 'url': 'http://localhost:8080/health'},
      {'name': 'worker 헬스', 'url': 'http://localhost:9000/'},
    ]);
  });

  testWidgets('고른 줄은 색이 아니라 체크 칸으로도 구분된다', (tester) async {
    await open(tester, FakeCheckSuggester(suggestions: _suggestions, probe: const ProbeResult(target: '', ok: false, statusCode: 404)));
    expect(find.byIcon(Icons.check_box_outline_blank), findsNWidgets(4), reason: '아직 아무것도 안 골랐다');
    expect(find.byIcon(Icons.check_box), findsNothing);

    await tester.tap(find.text('api 헬스').first);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_box), findsOneWidget);
    expect(find.byIcon(Icons.check_box_outline_blank), findsNWidgets(3));
    expect(find.descendant(of: find.byKey(const ValueKey('detected-api 헬스-0')), matching: find.byIcon(Icons.check_box)), findsOneWidget, reason: '누른 줄이 체크됐다');

    await tester.tap(find.text('api 헬스').first); // 다시 누르면 빈 칸으로 돌아온다
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_box), findsNothing);
    expect(find.byIcon(Icons.check_box_outline_blank), findsNWidgets(4));
  });

  testWidgets('이미 등록된 줄에는 체크 칸이 없고, 이름은 다른 줄과 같은 자리에 선다', (tester) async {
    await open(tester, FakeCheckSuggester(suggestions: _suggestions), existing: const [
      CheckConfig(name: '상점 첫 화면', url: 'http://localhost:5174'),
    ]);
    expect(find.text('등록됨'), findsOneWidget);
    expect(find.byIcon(Icons.check_box_outline_blank), findsNWidgets(3), reason: '등록된 web 말고 api·worker·db 만 고를 수 있다');
    await tester.tap(find.text('web 헬스'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_box), findsNothing, reason: '등록된 줄은 눌러도 안 골라진다');
    expect(tester.getTopLeft(find.text('web 헬스')).dx, tester.getTopLeft(find.text('api 헬스').first).dx);
  });

  testWidgets('확인하는 중에 골라도 체크 칸이 바로 바뀐다', (tester) async {
    final suggester = _SlowProbe();
    await open(tester, suggester);
    await tester.tap(find.text('worker 헬스'));
    await tester.pump();
    expect(find.byIcon(Icons.check_box), findsOneWidget);
    for (final probe in suggester.probes) {
      probe.complete(null);
    }
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_box), findsOneWidget, reason: '늦은 답이 와도 고른 채로 있다');
  });

  testWidgets('이미 있는 곳은 등록됨으로 두고, 이름이 겹치면 번호를 붙인다', (tester) async {
    await open(tester, FakeCheckSuggester(suggestions: _suggestions), existing: const [
      CheckConfig(name: '상점 첫 화면', url: 'http://localhost:5174'),
      CheckConfig(name: 'api 헬스', url: 'http://localhost:1/other'),
    ]);
    expect(find.text('등록됨'), findsOneWidget);
    await tester.tap(find.text('web 헬스')); // 등록된 줄은 눌러도 안 골라진다
    await tester.tap(find.text('api 헬스 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1개 추가'));
    await tester.pumpAndSettle();
    expect(saved.single!.single.name, 'api 헬스 2');
  });

  testWidgets('확인이 늦어도 고르고 닫을 수 있고, 늦은 답에 오류가 없다', (tester) async {
    final slow = _SlowProbe();
    await open(tester, slow);
    expect(find.text('확인 중…'), findsNWidgets(4));
    slow.probes.first.complete(const ProbeResult(target: '', ok: true, statusCode: 200));
    await tester.pump();
    await tester.pump(); // 답을 받은 다음 화면을 한 번 더 그린다
    expect(find.text('응답함'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    slow.probes.last.complete(null);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(saved.single, isNull);
  });

  testWidgets('[직접 입력]으로 연 입력 창은 목록 창과 너비가 같다', (tester) async {
    await open(tester, FakeCheckSuggester(suggestions: _suggestions));
    expect(tester.getSize(find.byType(DialogBody)).width, checkDialogWidth);
    await tester.tap(find.text('직접 입력'));
    await tester.pumpAndSettle();
    expect(saved.single, isEmpty);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Dialog(child: AddCheckForm()))));
    expect(tester.getSize(find.byType(DialogBody)).width, checkDialogWidth);
  });

  testWidgets('감지한 것이 없으면 알리고 추가할 수 없다', (tester) async {
    await open(tester, FakeCheckSuggester());
    expect(find.text('감지한 검사가 없어요'), findsOneWidget);
    await tester.tap(find.text('0개 추가'));
    await tester.pumpAndSettle();
    expect(saved, isEmpty);
  });
}
