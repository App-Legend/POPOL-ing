import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:popoling_ai/ai.dart';
import 'package:popoling_ai/src/api_key_status.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';

const fullKey = 'AQ.test-key-abcdefghij3F2A';
const hostKey = ValueKey('host');

Finder btn(String label) => find.ancestor(of: find.text(label), matching: find.byType(Btn));
Finder get refresh => find.byTooltip('연결 다시 확인');

Future<void> open(WidgetTester tester, ApiKeyStore keys, {ApiKeyCheck? check, bool alignEnd = false, double width = 900, VoidCallback? onChanged}) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          key: hostKey,
          width: width,
          child: ApiKeyStatus(keys: keys, client: FakeLlmClient(modelName: 'gemini-flash-latest'), checkKey: check, alignEnd: alignEnd, onChanged: onChanged),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  group('휴지통(키 지우기)', () {
    testWidgets('키가 없으면 휴지통이 없다', (tester) async {
      await open(tester, MemoryApiKeyStore());
      expect(find.byTooltip('키 지우기'), findsNothing);
    });

    testWidgets('휴지통을 눌러도 [취소]면 키가 그대로다', (tester) async {
      final keys = MemoryApiKeyStore(fullKey);
      await open(tester, keys);
      await tester.tap(find.byTooltip('키 지우기'));
      await tester.pumpAndSettle();
      expect(find.text('저장된 API 키를 지울까요?'), findsOneWidget);
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(await keys.read(), fullKey);
    });

    testWidgets('확인하면 키를 지우고 [API 키 필요]로 바뀌며 알린다', (tester) async {
      final keys = MemoryApiKeyStore(fullKey);
      var changed = 0;
      await open(tester, keys, onChanged: () => changed++);
      await tester.tap(find.byTooltip('키 지우기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('키 지우기'));
      await tester.pumpAndSettle();
      expect(await keys.read(), isNull);
      expect(find.text('API 키 필요'), findsOneWidget);
      expect(find.byTooltip('키 지우기'), findsNothing);
      expect(find.text('API 키를 지웠어요. AI 분석을 하려면 다시 넣어 주세요.'), findsOneWidget);
      expect(changed, 1);
    });
  });

  group('#302 키 상태 새로고침', () {
    testWidgets('키가 있으면 [연결 다시 확인]이 보이고, 누르면 저장된 키로 연결을 확인해 연결됨으로 바뀐다', (tester) async {
      final checked = <String>[];
      await open(tester, MemoryApiKeyStore(fullKey), check: (k) async => checked.add(k));
      expect(find.text('API 키 입력됨'), findsOneWidget);
      expect(refresh, findsOneWidget);

      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(checked, [fullKey]);
      expect(find.text('API 키 연결됨'), findsOneWidget);
      expect(find.text('API 키 입력됨'), findsNothing);
      expect(find.text('키 ••••••••3F2A'), findsOneWidget, reason: '모델·가린 키 줄은 그대로');
      expect(find.textContaining(fullKey), findsNothing, reason: '키 원문은 화면에 없다');
    });

    testWidgets('연결 확인 중에는 글자로 알리고 버튼을 잠근다', (tester) async {
      final gate = Completer<void>();
      await open(tester, MemoryApiKeyStore(fullKey), check: (_) => gate.future);
      await tester.tap(refresh);
      await tester.pump();
      expect(find.text('연결 확인 중'), findsOneWidget);
      expect(tester.widget<IconButton>(find.ancestor(of: refresh, matching: find.byType(IconButton)).first).onPressed, isNull);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('API 키 연결됨'), findsOneWidget);
    });

    testWidgets('연결되지 않으면 오류 안내 제목을 글자로 보여 준다(색만으로 알리지 않는다)', (tester) async {
      await open(tester, MemoryApiKeyStore(fullKey), check: (_) async => throw LlmException(LlmFailure.invalidKey));
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(find.text('API 키 연결 안 됨'), findsOneWidget);
      expect(find.text(llmErrorText(LlmFailure.invalidKey).title), findsOneWidget);
      expect(btn('키 바꾸기'), findsOneWidget, reason: '바로 키를 고칠 수 있다');
    });

    testWidgets('Google 에 닿지 않는 것도 같은 방식으로 알린다', (tester) async {
      await open(tester, MemoryApiKeyStore(fullKey), check: (_) async => throw LlmException(LlmFailure.network));
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(find.text('API 키 연결 안 됨'), findsOneWidget);
      expect(find.text(llmErrorText(LlmFailure.network).title), findsOneWidget);
    });

    testWidgets('키를 다시 확인한 뒤 다시 누르면 처음부터 확인한다(이전 실패 문구가 남지 않는다)', (tester) async {
      var fail = true;
      await open(tester, MemoryApiKeyStore(fullKey), check: (_) async {
        if (fail) throw LlmException(LlmFailure.invalidKey);
      });
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(find.text('API 키 연결 안 됨'), findsOneWidget);
      fail = false;
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(find.text('API 키 연결됨'), findsOneWidget);
      expect(find.text(llmErrorText(LlmFailure.invalidKey).title), findsNothing);
    });

    testWidgets('연결 확인 함수가 없으면 저장소에서 키만 다시 읽는다', (tester) async {
      final keys = MemoryApiKeyStore();
      await open(tester, keys);
      expect(find.text('API 키 필요'), findsOneWidget);
      await keys.write(fullKey);
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(find.text('API 키 입력됨'), findsOneWidget, reason: '밖에서 키가 들어갔어도 새로고침하면 보인다');
    });

    testWidgets('키가 없으면 새로고침해도 연결을 확인하지 않는다', (tester) async {
      var calls = 0;
      await open(tester, MemoryApiKeyStore(), check: (_) async => calls++);
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(calls, 0);
      expect(find.text('API 키 필요'), findsOneWidget);
    });
  });

  group('#302 [키 바꾸기] 오른쪽 고정', () {
    testWidgets('alignEnd 이면 넓은 자리에서도 맨 오른쪽 끝에 붙는다', (tester) async {
      await open(tester, MemoryApiKeyStore(fullKey), alignEnd: true);
      final host = tester.getRect(find.byKey(hostKey));
      expect(tester.getRect(btn('키 바꾸기')).right, closeTo(host.right, 1));
    });

    testWidgets('alignEnd 이면 좁아서 줄이 바뀌어도 [키 바꾸기]는 오른쪽 끝에 있다', (tester) async {
      await open(tester, MemoryApiKeyStore(fullKey), alignEnd: true, width: 330);
      final host = tester.getRect(find.byKey(hostKey));
      expect(tester.takeException(), isNull);
      expect(tester.getRect(btn('키 바꾸기')).right, closeTo(host.right, 1));
    });

    testWidgets('기본은 지금처럼 왼쪽부터 놓는다(앱 설정 화면)', (tester) async {
      await open(tester, MemoryApiKeyStore(fullKey));
      final host = tester.getRect(find.byKey(hostKey));
      expect(tester.getRect(find.text('API 키 입력됨')).left, closeTo(host.left + 12, 14), reason: '칩이 왼쪽 끝에서 시작');
      expect(tester.getRect(btn('키 바꾸기')).right, lessThan(host.right - 100));
    });
  });
}
