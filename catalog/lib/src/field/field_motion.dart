import 'field_art.dart';

/// 운동장 시계: 1초에 이만큼 넘어간다. 동작마다 장면 수·빠르기가 달라서 시계는 촘촘하게 두고 장면은 시각으로 고른다.
const fieldTicksPerSecond = 30;

int _ms(int tick) => tick * 1000 ~/ fieldTicksPerSecond;

/// [sheet] 의 [tick] 때 장면 번호(0 부터). [offset] 장면만큼 어긋나게 둔다(겹쳐 달리는 선수).
/// 시계가 멈춰 있으면(애니메이션 줄이기·접음) 늘 장면 0 이다.
int fieldFrame(FieldSheet sheet, int tick, {int offset = 0}) => (_ms(tick) * sheet.frames ~/ sheet.periodMs + offset) % sheet.frames;

/// 속도선이 왼쪽으로 흘러간 칸 수(0 ~ 한 칸 폭 - 1).
double fieldSpeedShift(int tick) {
  final w = fieldSpeedSheet.frameWidth;
  return (_ms(tick) * w ~/ fieldSpeedSheet.periodMs % w).toDouble();
}
