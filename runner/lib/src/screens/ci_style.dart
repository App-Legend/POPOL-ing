import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

/// CI 결과의 글자와 색. 색만으로 구분하지 않게 늘 글자와 함께 쓴다.
const ciStates = {
  CiState.passed: ('통과', C.ok),
  CiState.failed: ('실패', C.bad),
  CiState.running: ('도는 중', C.warn),
  CiState.none: ('CI 없음', C.idle),
};

/// `3분 12초`, 1분 미만은 `42초`.
String ciDuration(Duration d) => d.inMinutes == 0 ? '${d.inSeconds}초' : '${d.inMinutes}분 ${d.inSeconds % 60}초';
