import 'package:material_ui/material_ui.dart';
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

/// 그래프·머리 칩의 CI 배지 색(목업 6-1). 통과 초록, 실패 빨강, 도는 중 파랑. CI 가 없으면 배지를 그리지 않는다.
const ciBadgeColors = {
  CiState.passed: Color(0xFF3DBE6B),
  CiState.failed: Color(0xFFF0524F),
  CiState.running: Color(0xFF5B8CFF),
};

const _ciBadgeGlyphs = {CiState.passed: '✓', CiState.failed: '✕', CiState.running: '•••'};

/// 동그란 CI 배지: 색과 함께 `✓`·`✕`·`•••` 모양으로도 구분한다. CI 가 없으면 아무것도 그리지 않는다.
class CiBadge extends StatelessWidget {
  const CiBadge(this.state, {super.key, this.size = 20});

  final CiState state;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = ciBadgeColors[state];
    if (color == null) return const SizedBox.shrink();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: Text(_ciBadgeGlyphs[state]!, style: TextStyle(color: Colors.white, fontSize: size * .55, fontWeight: FontWeight.w700, height: 1)),
    );
  }
}
