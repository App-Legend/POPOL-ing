import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_ai/src/send_confirm_dialog.dart';
import 'package:popoling_core/ui.dart';

void main() {
  // 실제로 보내는 글처럼 길게: 파일 여러 개를 줄 번호와 함께 보낸다.
  final longContent = List.generate(80, (i) => '${i + 1}: const someVeryLongIdentifierName = callSomething(argumentNumberOne, argumentNumberTwo);').join('\n');

  Future<bool?> open(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    bool? result;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showDialog<bool>(
            context: context,
            builder: (_) => Dialog(
              child: SendConfirmDialog(
                requestName: 'AI 프로젝트 파악',
                content: longContent,
                redactedCount: 2,
                notes: const ['보낼 파일은 앱이 규칙으로 최대 5개까지 골라요. 비밀값처럼 보이는 줄은 ●●●로 바꿔 보내요.', '받은 실행 방법은 [실행 방법 확인]을 거쳐야 저장돼요.'],
                notSent: '.env처럼 비밀값만 담은 파일, API 키, node_modules·build 폴더, 고르지 않은 나머지 파일',
              ),
            ),
          ),
          child: const Text('열기'),
        ),
      ),
    ));
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '$size 에서 창이 넘치면 안 된다');
    await tester.tap(find.text('보내기'));
    await tester.pumpAndSettle();
    return result;
  }

  for (final size in const [Size(1280, 800), Size(960, 640), Size(960, 500), Size(480, 700)]) {
    testWidgets('창이 $size 여도 넘치지 않고 [보내기]가 화면 안에서 눌린다', (tester) async {
      expect(await open(tester, size), isTrue);
    });
  }

  testWidgets('창이 낮으면 설명·미리보기 부분만 스크롤되고 버튼은 아래에 남는다', (tester) async {
    tester.view.physicalSize = const Size(960, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<bool>(
            context: context,
            builder: (_) => Dialog(child: SendConfirmDialog(requestName: 'AI 검사', content: longContent)),
          ),
          child: const Text('열기'),
        ),
      ),
    ));
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    final body = tester.getRect(find.byKey(const Key('send-body')));
    final send = tester.getRect(find.text('보내기'));
    expect(send.top, greaterThanOrEqualTo(body.bottom), reason: '버튼은 스크롤 부분 아래에 있다');
    expect(send.bottom, lessThanOrEqualTo(500));
  });
}
