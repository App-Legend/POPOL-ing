import 'package:popoling_core/models.dart';

/// 실행할 명령 목록을 사람이 읽을 수 있는 문자열로 요약한다.
///
/// 사용자가 처음 열 때 '어떤 명령이 실행될지' 확인받기 위해 쓴다(받은 설정 파일 실행 전 확인).
String summarizeCommands(List<ServiceConfig> services) {
  if (services.isEmpty) return '실행할 항목이 없어요.';
  final lines = <String>[];
  for (final s in services) {
    lines.add('${s.id}: ${_oneLine(s)}');
  }
  return lines.join('\n');
}

/// 명령 확인 창용 상세 요약. 작업 폴더, .env 파일을 항목별로 보여준다(FR-13, #93).
String summarizeCommandsDetailed(List<ServiceConfig> services) {
  if (services.isEmpty) return '실행할 항목이 없어요.';
  final lines = <String>[];
  for (final s in services) {
    lines.add('[ ${s.id} ]');
    lines.add('  명령: ${_commandLine(s)}');
    if (s is ProcessService) {
      if (s.cwd != '.') lines.add('  작업 폴더: ${s.cwd}');
      if (s.envFile != null) lines.add('  비밀값 파일: ${s.envFile}');
      if (s.env.isNotEmpty) lines.add('  환경변수: ${s.env.keys.join(", ")}');
    }
    lines.add('');
  }
  return lines.join('\n').trimRight();
}

String _commandLine(ServiceConfig s) => switch (s) {
      ProcessService() => shownCommand(s.command),
      ComposeService() => 'docker compose -f ${s.file}${_serviceList(s)}',
      RemoteService() => _remote,
    };

String _oneLine(ServiceConfig s) => switch (s) {
      ProcessService() => _processOneLine(s),
      ComposeService() => 'Docker Compose 시작${_serviceList(s)} (${s.file})',
      RemoteService() => _remote,
    };

const _remote = '원격 연결 확인';

/// Compose 항목이 고른 서비스. 예: ` (db, api)`. 고르지 않았으면(파일 전체) 빈 글자.
String _serviceList(ComposeService s) => s.services.isNotEmpty ? ' (${s.services.join(", ")})' : '';

String _processOneLine(ProcessService s) {
  final cwdNote = s.cwd == '.' ? '' : ' (작업 폴더: ${s.cwd})';
  final envNote = s.env.isEmpty ? '' : ' (환경변수: ${s.env.keys.join(", ")})';
  // 실행할 명령만 보여주고, 작업 폴더는 괄호로만 알려준다(실행 명령과 혼동 방지).
  return '${_commandLine(s)}$cwdNote$envNote';
}
