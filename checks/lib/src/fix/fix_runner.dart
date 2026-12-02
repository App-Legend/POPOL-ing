/// 도구 설치·버전 바꾸기 명령 실행(#88, FR-07). 12/1 A 답(#88)으로 core 계약 없이 C 가 여기서 직접 실행한다.
///
/// 명령은 인자 배열로, 셸 해석 없이 실행한다. 실행 파일은 환경 점검과 같은 규칙(`resolveCliForPlatform`)으로 찾는다.
/// 관리자 권한은 nvm-windows·설치 프로그램·macOS 가 스스로 OS 창으로 묻는다. 앱은 비밀번호를 받지 않는다.
library;

import 'dart:async';

import '../env/system_env_checker.dart';
import '../port_owner/port_owner_lookup.dart' show runProcess;

/// 고치기 명령을 실행하는 함수. 화면 테스트에서 바꿔 끼운다.
typedef FixRunner = Future<FixRunResult> Function(List<List<String>> commands);

class FixRunResult {
  const FixRunResult.ok() : ok = true, failed = null, output = '';
  const FixRunResult.failed(List<String> this.failed, this.output) : ok = false;

  final bool ok;

  /// 실패한 명령. 성공이면 null.
  final List<String>? failed;

  /// 실패한 명령 출력의 마지막 줄들(최대 8줄).
  final String output;
}

const _outputLines = 8;

/// [commands] 를 차례로 실행한다. 하나라도 실패하면 그 뒤는 실행하지 않는다.
/// 설치는 오래 걸릴 수 있어 명령마다 [timeout](기본 10분)까지 기다린다.
Future<FixRunResult> runFixCommands(
  List<List<String>> commands, {
  RunProcess run = runProcess,
  ResolveCli resolve = resolveCliForPlatform,
  Duration timeout = const Duration(minutes: 10),
}) async {
  for (final command in commands) {
    final List<String>? exe;
    try {
      exe = resolve(command.first, command.sublist(1));
    } on FormatException catch (e) {
      return FixRunResult.failed(command, e.message);
    }
    if (exe == null) return FixRunResult.failed(command, '${command.first} 명령을 찾을 수 없어요.');
    try {
      final r = await run(exe.first, exe.sublist(1)).timeout(timeout);
      if (r.exitCode != 0) {
        final lines = '${r.stdout}\n${r.stderr}'.trim().split('\n').where((l) => l.trim().isNotEmpty).toList();
        return FixRunResult.failed(command, lines.skip(lines.length > _outputLines ? lines.length - _outputLines : 0).join('\n'));
      }
    } on TimeoutException {
      return FixRunResult.failed(command, '${timeout.inMinutes}분 안에 끝나지 않았어요.');
    } on Exception catch (e) {
      return FixRunResult.failed(command, '실행하지 못했어요: $e');
    }
  }
  return const FixRunResult.ok();
}
