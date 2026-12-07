import 'package:flutter/foundation.dart';

import 'fix_runner.dart';

/// 도는 중이거나 끝난 [설치하기]·[버전 바꾸기](#258).
///
/// 대시보드는 고른 탭만 그려서 다른 탭에 가면 환경 점검 화면이 사라진다. 진행 상태를 화면에 두면 돌아왔을 때
/// 설치가 도는데도 [설치하기]가 다시 눌려 같은 설치가 두 번 돈다. 그래서 화면 밖에 두고 앱에서 하나를 나눠 쓴다.
/// 설치는 이 컴퓨터 전체에 적용되므로 도구 이름으로만 구분한다(프로젝트와 상관없다).
class RunningFixes extends ChangeNotifier {
  final _running = <String, String>{};
  final _finished = <String, ({FixRunResult result, bool install})>{};

  /// 도는 중인 도구 이름 → 버튼 자리에 보여 줄 말.
  Map<String, String> get running => Map.unmodifiable(_running);

  /// 마지막으로 끝난 결과. 없거나 다시 도는 중이면 null.
  ({FixRunResult result, bool install})? finished(String tool) => _finished[tool];

  /// [commands] 를 [runner] 로 실행하고 끝날 때까지 진행 상태를 남긴다. 예외는 실패 결과가 된다.
  Future<FixRunResult> run(String tool, {required bool install, required List<List<String>> commands, required FixRunner runner}) async {
    _running[tool] = install ? '설치하는 중…' : '바꾸는 중…';
    _finished.remove(tool);
    notifyListeners();
    FixRunResult result;
    try {
      result = await runner(commands);
    } catch (e) {
      result = FixRunResult.failed(commands.first, '$e');
    }
    _running.remove(tool);
    _finished[tool] = (result: result, install: install);
    notifyListeners();
    return result;
  }
}
