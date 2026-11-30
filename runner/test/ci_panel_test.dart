import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_runner/src/screens/ci_panel.dart';

void main() {
  late List<String> copied;
  late List<Uri> opened;

  Future<void> show(WidgetTester t, FakeGitHubCi ci) async {
    copied = [];
    opened = [];
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: CiPanel(ci: ci, folder: '/repo', copy: (s) async => copied.add(s), openUrl: (u) async => opened.add(u)),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('로그인 전에는 안내와 로그인 버튼', (t) async {
    await show(t, FakeGitHubCi());
    expect(find.text('PR의 CI 결과를 보려면 GitHub에 로그인해 주세요'), findsOneWidget);
    expect(find.text('GitHub로 로그인'), findsOneWidget);
  });

  testWidgets('canLogin 이 false 면 준비 중 문구, 버튼 없음', (t) async {
    await show(t, FakeGitHubCi(canLogin: false));
    expect(find.text('GitHub 연결은 준비 중이에요'), findsOneWidget);
    expect(find.text('GitHub로 로그인'), findsNothing);
  });

  testWidgets('PR 과 단계가 글자로 보인다', (t) async {
    await show(t, FakeGitHubCi.withSamples());
    expect(find.text('실패'), findsWidgets);
    expect(find.text('도는 중'), findsWidgets);
    expect(find.textContaining('analyze'), findsWidgets);
    expect(find.textContaining('test (runner)'), findsWidgets);
    expect(find.text('GitHub: demo-user'), findsOneWidget);
    await t.tap(find.text('GitHub에서 보기').first);
    expect(opened.single.toString(), 'https://github.com/my-team/my-team-project/pull/12');
  });

  testWidgets('볼 수 없는 이유를 한 줄로 보여 준다', (t) async {
    await show(t, FakeGitHubCi(user: 'u', reports: {'/repo': const CiUnavailable(CiUnavailableReason.rateLimited)}));
    expect(find.text('GitHub 요청 한도를 넘었어요. 잠시 뒤 [새로고침]을 눌러 주세요'), findsOneWidget);
  });

  testWidgets('GitHub 저장소가 아니면 패널을 숨긴다', (t) async {
    await show(t, FakeGitHubCi(user: 'u', reports: {'/repo': const CiUnavailable(CiUnavailableReason.notGitHub)}));
    expect(find.text('PR과 CI'), findsNothing);
  });

  testWidgets('GitHub 가 연동 요청을 거절하면 오류 이름과 함께 알려 준다', (t) async {
    await show(t, FakeGitHubCi(loginFails: LoginFailure.rejected));
    await t.tap(find.text('GitHub로 로그인'));
    await t.pumpAndSettle();
    await t.tap(find.text('코드 복사하고 브라우저 열기'));
    await t.pumpAndSettle();
    expect(find.textContaining('GitHub가 로그인 요청을 받지 않았어요'), findsOneWidget);
  });

  testWidgets('로그인 창에서 코드를 보여 주고 허용되면 PR 이 보인다', (t) async {
    final ci = FakeGitHubCi(reports: {'/repo': const CiPulls([])});
    await show(t, ci);
    await t.tap(find.text('GitHub로 로그인'));
    await t.pumpAndSettle();
    expect(find.text('WDJB-MJHT'), findsOneWidget);
    expect(find.textContaining('repo'), findsWidgets);
    await t.tap(find.text('코드 복사하고 브라우저 열기'));
    await t.pumpAndSettle();
    expect(copied, ['WDJB-MJHT']);
    expect(opened.single.toString(), 'https://github.com/login/device');
    expect(find.text('WDJB-MJHT'), findsNothing); // 창이 닫혔다
    expect(find.text('열린 PR이 없어요'), findsOneWidget);
  });

  testWidgets('거절하면 창에 이유를 보여 주고 로그인되지 않는다', (t) async {
    final ci = FakeGitHubCi(loginFails: LoginFailure.denied);
    await show(t, ci);
    await t.tap(find.text('GitHub로 로그인'));
    await t.pumpAndSettle();
    await t.tap(find.text('코드 복사하고 브라우저 열기'));
    await t.pumpAndSettle();
    expect(find.text('로그인을 허용하지 않았어요'), findsOneWidget);
    expect(await ci.account(), isNull);
  });

  testWidgets('취소하면 cancelLogin 하고 로그인 안 됨', (t) async {
    final ci = FakeGitHubCi();
    await show(t, ci);
    await t.tap(find.text('GitHub로 로그인'));
    await t.pumpAndSettle();
    await t.tap(find.text('취소'));
    await t.pumpAndSettle();
    expect(ci.cancelCalls, 1);
    expect(await ci.account(), isNull);
    expect(find.text('GitHub로 로그인'), findsOneWidget);
  });

  testWidgets('[새로고침] 은 다시 읽는다', (t) async {
    final ci = FakeGitHubCi.withSamples();
    await show(t, ci);
    final before = ci.pullCalls;
    await t.tap(find.text('새로고침'));
    await t.pumpAndSettle();
    expect(ci.pullCalls, before + 1);
  });

  testWidgets('로그아웃하면 로그인 안내로 돌아간다', (t) async {
    await show(t, FakeGitHubCi.withSamples());
    await t.tap(find.text('로그아웃'));
    await t.pumpAndSettle();
    expect(find.text('GitHub로 로그인'), findsOneWidget);
  });

  testWidgets('브라우저를 열지 못해도 로그인을 이어 간다', (t) async {
    final ci = FakeGitHubCi(reports: {'/repo': const CiPulls([])});
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CiPanel(ci: ci, folder: '/repo', copy: (_) async => throw StateError('clipboard'), openUrl: (_) async => throw const ProcessException('rundll32', [])),
      ),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('GitHub로 로그인'));
    await t.pumpAndSettle();
    await t.tap(find.text('코드 복사하고 브라우저 열기'));
    await t.pumpAndSettle();
    expect(find.text('열린 PR이 없어요'), findsOneWidget);
  });

  testWidgets('읽다가 예외가 나도 로딩에 멈추지 않는다', (t) async {
    await t.pumpWidget(MaterialApp(home: Scaffold(body: CiPanel(ci: _ThrowingCi(), folder: '/repo', copy: (_) async {}, openUrl: (_) async {}))));
    await t.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('인터넷에 연결되지 않아 CI 결과를 읽지 못했어요'), findsOneWidget);
  });
}

class _ThrowingCi extends FakeGitHubCi {
  @override
  Future<String?> account() => Future.error(StateError('keychain'));
}
