@TestOn('!windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/shell_path.dart';

/// [body] 를 실행하는 가짜 셸 스크립트를 만든다.
String fakeShell(String body) {
  final dir = Directory.systemTemp.createTempSync('popoling_shell_');
  addTearDown(() => dir.deleteSync(recursive: true));
  final file = File('${dir.path}/fake-shell')..writeAsStringSync('#!/bin/sh\n$body\n');
  Process.runSync('chmod', ['+x', file.path]);
  return file.path;
}

void main() {
  test('로그인 셸의 PATH 를 앞에 두고, 지금 PATH 와 Homebrew 경로를 뒤에 붙인다', () async {
    final shell = fakeShell(r'printf "noise from .zshrc\n__POPOLING_PATH__/nvm/bin:/usr/bin__POPOLING_PATH__\n"');
    final path = await loginShellPath(environment: {'SHELL': shell, 'PATH': '/usr/bin:/bin'});
    expect(path.split(':'), ['/nvm/bin', '/usr/bin', '/bin', '/opt/homebrew/bin', '/usr/local/bin']);
  });

  test('셸이 제한 시간 안에 답하지 않으면 지금 PATH 와 Homebrew 경로만 쓴다', () async {
    final shell = fakeShell('sleep 10');
    final path = await loginShellPath(
        environment: {'SHELL': shell, 'PATH': '/usr/bin:/bin'}, timeout: const Duration(milliseconds: 300));
    expect(path.split(':'), ['/usr/bin', '/bin', '/opt/homebrew/bin', '/usr/local/bin']);
  });

  test('셸이 실패해도 예외 없이 기본 경로를 쓴다', () async {
    final path = await loginShellPath(environment: {'SHELL': '/no/such/shell', 'PATH': '/bin'});
    expect(path.split(':'), ['/bin', '/opt/homebrew/bin', '/usr/local/bin']);
  });

  test('이 컴퓨터의 진짜 로그인 셸에서도 PATH 를 받아온다', () async {
    final path = await loginShellPath();
    expect(path.split(':'), contains('/usr/bin'));
  });

  test('한 번 구한 PATH 를 다시 쓴다', () async {
    final first = await loginShellPathOnce();
    expect(first, isNotNull);
    expect(await loginShellPathOnce(), same(first));
  });
}
