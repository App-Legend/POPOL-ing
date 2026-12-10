/// 실행 명령을 확인 창에 보여 줄 글자로(FR-13 남이 만든 설정 확인, #103 바뀐 명령 확인).
///
/// 인자 하나에 공백·특수 문자가 있으면 따옴표로 감싸고, 줄바꿈·탭은 `\n`·`\t` 글자로 보여 준다.
/// 남이 만든 설정에서 인자 속 줄바꿈이 다른 명령 줄처럼 보이지 않게 하려는 것이다. 실행에는 쓰지 않는다(실행은 인자 배열 그대로).
String shownCommand(List<String> command) => command.map(shownArgument).join(' ');

/// [shownCommand] 의 인자 하나.
String shownArgument(String arg) {
  if (arg.isEmpty) return '""';
  if (arg.contains(RegExp(r'[ "&;<>|()\\\n\r\t]'))) {
    final shown = arg.replaceAll('"', r'\"').replaceAll('\n', r'\n').replaceAll('\r', r'\r').replaceAll('\t', r'\t');
    return '"$shown"';
  }
  return arg;
}
