import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_runner/src/screens/github_connect.dart';

void main() {
  Future<void> settings(WidgetTester t, FakeGitHubCi ci) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: GitHubSettings(ci: ci, copy: (_) async {}, openUrl: (_) async {})),
    ));
    await t.pumpAndSettle();
  }

  group('앱 설정의 GitHub 연동', () {
    testWidgets('연동 전에는 안내와 [GitHub 연동하기]', (t) async {
      await settings(t, FakeGitHubCi());
      expect(find.text('연동하지 않았어요'), findsOneWidget);
      expect(find.text('GitHub 연동하기'), findsOneWidget);
    });

    testWidgets('연동하면 계정 이름과 [연동 해제], 해제하면 다시 연동 전', (t) async {
      final ci = FakeGitHubCi();
      await settings(t, ci);
      await t.tap(find.text('GitHub 연동하기'));
      await t.pumpAndSettle();
      await t.tap(find.text('코드 복사하고 브라우저 열기'));
      await t.pumpAndSettle();
      expect(find.text('demo-user 계정으로 연동했어요'), findsOneWidget);
      await t.tap(find.text('연동 해제'));
      await t.pumpAndSettle();
      expect(await ci.account(), isNull);
      expect(find.text('GitHub 연동하기'), findsOneWidget);
    });

    testWidgets('OAuth 앱이 없으면 준비 중 문구', (t) async {
      await settings(t, FakeGitHubCi(canLogin: false));
      expect(find.text('GitHub 연동은 준비 중이에요'), findsOneWidget);
      expect(find.text('GitHub 연동하기'), findsNothing);
    });
  });

  group('처음 열 때 연동 안내', () {
    late bool shown;
    setUp(() => shown = false);

    Future<void> gate(WidgetTester t, FakeGitHubCi ci) async {
      final key = GlobalKey<NavigatorState>();
      await t.pumpWidget(MaterialApp(
        navigatorKey: key,
        builder: (_, child) => GitHubIntroGate(
          ci: ci,
          navigatorKey: key,
          shown: () async => shown,
          markShown: () async => shown = true,
          copy: (_) async {},
          openUrl: (_) async {},
          child: child!,
        ),
        home: const Scaffold(body: Text('home')),
      ));
      await t.pumpAndSettle();
    }

    testWidgets('처음이면 안내를 띄우고, [나중에] 뒤에는 다시 띄우지 않는다', (t) async {
      await gate(t, FakeGitHubCi());
      expect(find.text('GitHub를 연동하면 PR의 CI 결과를 Git 탭에서 바로 볼 수 있어요'), findsOneWidget);
      await t.tap(find.text('나중에'));
      await t.pumpAndSettle();
      expect(find.text('나중에'), findsNothing);
      expect(shown, isTrue);
    });

    testWidgets('이미 본 적 있으면 띄우지 않는다', (t) async {
      shown = true;
      await gate(t, FakeGitHubCi());
      expect(find.text('나중에'), findsNothing);
    });

    testWidgets('이미 연동했거나 OAuth 앱이 없으면 띄우지 않는다', (t) async {
      await gate(t, FakeGitHubCi(user: 'u'));
      expect(find.text('나중에'), findsNothing);
      await gate(t, FakeGitHubCi(canLogin: false));
      expect(find.text('나중에'), findsNothing);
    });

    testWidgets('[GitHub 연동하기]를 누르면 연동 창을 열고 연동된다', (t) async {
      final ci = FakeGitHubCi();
      await gate(t, ci);
      await t.tap(find.text('GitHub 연동하기'));
      await t.pumpAndSettle();
      await t.tap(find.text('코드 복사하고 브라우저 열기'));
      await t.pumpAndSettle();
      expect(await ci.account(), 'demo-user');
    });
  });
}
