import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui/add_check_dialog.dart';

const _api = ProcessService(id: 'api', command: ['x'], ports: [8080]);
const _db = ComposeService(id: 'db', file: './compose.yaml', ports: [3306]);
const _health = 'http://localhost:8080/actuator/health';
const _apiSuggestion = CheckSuggestion(name: 'api 헬스', options: [CheckConfig(name: 'api 헬스', url: _health)]);
const _dbSuggestion = CheckSuggestion(name: 'db 포트', options: [CheckConfig(name: 'db 포트', port: 3306)]);
const _ok = ProbeResult(target: '', ok: true, statusCode: 200);

/// 제안과 확인을 테스트가 원할 때 답한다.
class _Slow implements CheckSuggester {
  final suggestions = <String, Completer<CheckSuggestion>>{};
  final probes = <Completer<ProbeResult?>>[];

  @override
  Future<CheckSuggestion> suggest(Project project, ServiceConfig service) => (suggestions[service.id] = Completer()).future;

  @override
  Future<ProbeResult?> tryOnce(CheckConfig check) {
    probes.add(Completer());
    return probes.last.future;
  }
}

void main() {
  late List<CheckConfig?> saved;
  setUp(() => saved = []);

  Future<void> open(WidgetTester tester, CheckSuggester? suggester, {String? fillName, Set<String> taken = const {}}) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => saved.add(await showAddCheckDialog(
              context,
              fillName: fillName,
              takenNames: taken,
              project: Project(id: 'shop', name: 'shop', folderPath: '/shop', registeredAt: DateTime(2026)),
              services: const [_api, _db],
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

  /// 실행 항목 목록에서 [id] 를 고른다. 늦게 답하는 가짜도 쓰니 pumpAndSettle 은 쓰지 않는다.
  Future<void> pick(WidgetTester tester, String id) async {
    await tester.tap(find.byKey(const ValueKey('check-service')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text(id).last);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  String field(WidgetTester tester, String key) => tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;
  FakeCheckSuggester fake({ProbeResult? probe = _ok}) => FakeCheckSuggester(suggestions: {'api': _apiSuggestion, 'db': _dbSuggestion}, probe: probe);

  testWidgets('입력칸의 예시 글자는 입력한 값보다 확실히 옅다', (tester) async {
    await open(tester, fake());
    for (final key in const ['check-name', 'check-url']) {
      final hint = tester.widget<TextField>(find.byKey(ValueKey(key))).decoration!.hintStyle!;
      expect(hint.color, const Color(0xFF8A909C), reason: key);
    }
  });

  testWidgets('처음에는 빈 칸이 모두 보이고, 항목을 고르면 채워서 그대로 저장한다', (tester) async {
    await open(tester, fake());
    expect(field(tester, 'check-name'), '');
    expect(field(tester, 'check-url'), '');
    expect(find.text('자동으로 채웠어요'), findsNothing);
    await pick(tester, 'api');
    expect(field(tester, 'check-name'), 'api 헬스');
    expect(field(tester, 'check-url'), _health);
    expect(find.text('자동으로 채웠어요'), findsNWidgets(2));
    expect(find.text('응답했어요 (200)'), findsOneWidget);
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(saved.single!.toMap(), {'name': 'api 헬스', 'url': _health});
  });

  testWidgets('DB 는 포트만 칸에 채운다', (tester) async {
    await open(tester, fake(probe: const ProbeResult(target: '', ok: true)));
    await pick(tester, 'db');
    expect(field(tester, 'check-port'), '3306');
    expect(find.text('연결됐어요'), findsOneWidget);
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(saved.single!.toMap(), {'name': 'db 포트', 'port': 3306});
  });

  testWidgets('값을 고치면 표시와 지난 확인 결과를 지우고, 이름만 고치면 결과는 둔다', (tester) async {
    await open(tester, fake());
    await pick(tester, 'api');
    await tester.enterText(find.byKey(const ValueKey('check-name')), '결제');
    await tester.pump();
    expect(find.text('응답했어요 (200)'), findsOneWidget);
    expect(find.text('자동으로 채웠어요'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('check-url')), 'http://localhost:8080/ping');
    await tester.pump();
    expect(find.text('응답했어요 (200)'), findsNothing);
    expect(find.text('자동으로 채웠어요'), findsNothing);
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(saved.single!.toMap(), {'name': '결제', 'url': 'http://localhost:8080/ping'});
  });

  testWidgets('같은 이름이 있으면 번호를 붙이고, 설정 필요 검사를 채울 때는 이름을 그대로 둔다', (tester) async {
    await open(tester, fake(), taken: {'api 헬스'});
    await pick(tester, 'api');
    expect(field(tester, 'check-name'), 'api 헬스 2');
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();

    await open(tester, fake(), fillName: '관리자 페이지', taken: {'관리자 페이지'});
    await pick(tester, 'api');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(saved.last!.name, '관리자 페이지');
  });

  testWidgets('채울 값이 없으면 이름만 채우고 이유를 알린다', (tester) async {
    await open(tester, FakeCheckSuggester(suggestions: {'api': const CheckSuggestion(name: 'api 헬스', note: '포트를 몰라서 채우지 못했어요.')}));
    await pick(tester, 'api');
    expect(field(tester, 'check-name'), 'api 헬스');
    expect(field(tester, 'check-url'), '');
    expect(find.text('포트를 몰라서 채우지 못했어요.'), findsOneWidget);
  });

  testWidgets('후보가 여럿이면 고른 값으로 바뀐다', (tester) async {
    await open(
      tester,
      FakeCheckSuggester(suggestions: {
        'api': const CheckSuggestion(name: 'api 헬스', options: [
          CheckConfig(name: 'api 헬스', url: 'http://localhost:8080/health'),
          CheckConfig(name: 'api 헬스', url: 'http://localhost:8080/healthz'),
        ]),
      }),
    );
    await pick(tester, 'api');
    await tester.tap(find.byKey(const ValueKey('check-options')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('http://localhost:8080/healthz').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(saved.single!.url, 'http://localhost:8080/healthz');
  });

  testWidgets('안 되는 이유를 나눠 알린다', (tester) async {
    await open(tester, fake(probe: const ProbeResult(target: '', ok: false, statusCode: 404)));
    await pick(tester, 'api');
    expect(find.text('404 응답이에요. 경로가 다른 것 같아요'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();

    await open(tester, fake(probe: const ProbeResult(target: '', ok: false)));
    await pick(tester, 'api');
    expect(find.text('연결이 안 돼요. 서비스가 꺼져 있는 것 같아요'), findsOneWidget);
  });

  testWidgets('늦게 온 제안과 확인 결과는 버린다', (tester) async {
    final slow = _Slow();
    await open(tester, slow);
    await pick(tester, 'api');
    expect(find.text('찾는 중…'), findsOneWidget);
    await pick(tester, 'db');
    slow.suggestions['db']!.complete(_dbSuggestion);
    await tester.pump();
    slow.suggestions['api']!.complete(_apiSuggestion);
    await tester.pump();
    expect(field(tester, 'check-name'), 'db 포트');
    expect(field(tester, 'check-port'), '3306');
    expect(find.text('확인 중…'), findsOneWidget);

    await pick(tester, 'api');
    slow.probes.first.complete(const ProbeResult(target: '', ok: false)); // db 의 늦은 결과
    await tester.pump();
    expect(find.textContaining('연결이 안 돼요'), findsNothing);
    // 찾는 중에 직접 적으면 늦은 제안이 덮어쓰지 않는다.
    await tester.enterText(find.byKey(const ValueKey('check-name')), '내 이름');
    await tester.pump();
    slow.suggestions['api']!.complete(_apiSuggestion);
    await tester.pump();
    expect(field(tester, 'check-name'), '내 이름');

    // 확인 중에 창을 닫아도 오류가 없다.
    await pick(tester, 'db');
    slow.suggestions['db']!.complete(_dbSuggestion);
    await tester.pump();
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    slow.probes.last.complete(_ok);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('제안 기능이 없으면 예전처럼 칸만 보인다', (tester) async {
    await open(tester, null);
    expect(find.byKey(const ValueKey('check-service')), findsNothing);
    expect(find.byKey(const ValueKey('check-url')), findsOneWidget);
  });
}
