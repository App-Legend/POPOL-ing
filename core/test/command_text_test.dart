import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/models.dart';

void main() {
  test('공백·줄바꿈이 든 인자는 따옴표로 감싸고 줄바꿈은 \\n 글자로 보여 준다', () {
    expect(shownCommand(['npm', 'run', 'dev']), 'npm run dev');
    expect(shownCommand(['sh', '-c', 'echo hi\nrm -rf x']), r'sh -c "echo hi\nrm -rf x"');
    expect(shownCommand(['echo', '']), 'echo ""');
    expect(shownArgument('a"b c'), r'"a\"b c"');
  });
}
