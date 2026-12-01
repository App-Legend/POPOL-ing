import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_runner/src/screens/command_change_dialog.dart';

void main() {
  test('바뀐 명령 확인 창은 인자 속 줄바꿈을 다른 줄처럼 보이지 않게 따옴표로 보여 준다 (#103)', () {
    const s = ProcessService(id: 'web', command: ['sh', '-c', 'echo hi\nrm -rf x'], ports: [5173]);
    expect(commandLine(s), r'sh -c "echo hi\nrm -rf x" · 포트 5173');
    expect(commandLine(s), isNot(contains('\n')));
  });
}
