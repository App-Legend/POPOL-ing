import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/fix/fix_runner.dart';

/// 고치기 명령 실행(#88): 인자 배열로 차례로 실행하고, 하나라도 실패하면 멈춘다.
void main() {
  List<String>? resolve(String cli, List<String> args) => cli == 'missing' ? null : ['/bin/$cli', ...args];

  test('차례로 실행하고 모두 성공하면 ok', () async {
    final ran = <List<String>>[];
    final r = await runFixCommands([
      ['nvm', 'install', '20'],
      ['nvm', 'use', '20'],
    ], run: (exe, args) async {
      ran.add([exe, ...args]);
      return ProcessResult(0, 0, 'done', '');
    }, resolve: resolve);
    expect(r.ok, isTrue);
    expect(ran, [
      ['/bin/nvm', 'install', '20'],
      ['/bin/nvm', 'use', '20'],
    ]);
  });

  test('실패하면 그 뒤 명령은 실행하지 않고 실패한 명령과 출력 끝을 돌려준다', () async {
    final ran = <String>[];
    final r = await runFixCommands([
      ['nvm', 'install', '20'],
      ['nvm', 'use', '20'],
    ], run: (exe, args) async {
      ran.add(args.first);
      return ProcessResult(0, 1, [for (var i = 1; i <= 12; i++) 'line $i'].join('\n'), 'boom');
    }, resolve: resolve);
    expect(r.ok, isFalse);
    expect(ran, ['install']);
    expect(r.failed, ['nvm', 'install', '20']);
    expect(r.output.split('\n'), hasLength(8));
    expect(r.output, endsWith('boom'));
  });

  test('명령을 찾지 못하면 실패', () async {
    final r = await runFixCommands([
      ['missing', 'x'],
    ], run: (exe, args) async => ProcessResult(0, 0, '', ''), resolve: resolve);
    expect(r.ok, isFalse);
    expect(r.output, contains('찾을 수 없어요'));
  });

  test('시간을 넘기면 실패', () async {
    final r = await runFixCommands([
      ['brew', 'install', 'go'],
    ], run: (exe, args) => Completer<ProcessResult>().future, resolve: resolve, timeout: const Duration(milliseconds: 10));
    expect(r.ok, isFalse);
    expect(r.output, contains('끝나지 않았어요'));
  });
}
