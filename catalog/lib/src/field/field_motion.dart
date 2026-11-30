import 'field_data.dart';
import 'field_panel.dart';

/// 운동장 애니메이션의 장면 수. 1초에 [fieldFramesPerSecond] 장면을 돌린다.
const fieldFrameCount = 8;
const fieldFramesPerSecond = 8;

const _pants = 0xFF2E3345;
const _shoe = 0xFFFFFFFF;
const _speedLine = 0xB2F4E9E2;
const _star = 0xFFFFD27A;

/// 달리는 캐릭터의 다리가 모인 장면(다리 줄 y 69~71). 펼친 장면은 [spriteRun] 그대로다.
const _runLegsTogether = <PixelRect>[
  (45, 69, 4, 1, _pants),
  (45, 70, 2, 1, _pants),
  (47, 70, 2, 1, _pants),
  (44, 71, 2, 1, _shoe),
  (48, 71, 2, 1, _shoe),
];

/// [pose] 캐릭터의 [frame] 번째 장면(0 부터, [fieldFrameCount] 로 돈다). 장면 0 은 원래 그림 그대로다.
///
/// - 달리기: 다리를 펼침·모음으로 번갈아 내딛고, 모일 때 몸이 1칸 들썩이며, 속도선이 1칸씩 밀린다(제자리 달리기).
/// - 넘어짐: 머리 위 별 세 개가 차례로 깜박인다.
/// - 출발선 대기: 4·5 장면에 윗몸이 1칸 올라가 숨 쉬듯 들썩인다.
/// - 그 밖(빈 레인)은 움직이지 않는다.
List<PixelRect> fieldSprite(FieldPose pose, int frame) {
  final f = frame % fieldFrameCount;
  return switch (pose) {
    FieldPose.run => _run(f),
    FieldPose.fallen => _fallen(f),
    FieldPose.wait => _wait(f),
    FieldPose.empty => spriteEmpty,
  };
}

List<PixelRect> _run(int f) {
  if (f.isEven) return spriteRun;
  return [
    for (final (x, y, w, h, c) in spriteRun)
      if (c == _speedLine)
        (x - 1, y, w, h, c) // 속도선이 뒤로 밀린다
      else if (y < 69)
        (x, y - 1, w, h, c) // 윗몸이 들썩인다
      else if (c != _pants && c != _shoe)
        (x, y, w, h, c),
    ..._runLegsTogether,
  ];
}

List<PixelRect> _fallen(int f) {
  // 별 세 개(x 35~37, 39~41, 43~45) 중 하나씩 차례로 꺼진다.
  final hidden = f ~/ 2 % 4; // 0·1·2 는 그 별을 끄고, 3 은 모두 켠다
  return [
    for (final r in spriteFallen)
      if (r.$5 != _star || hidden == 3 || _starIndex(r.$1) != hidden) r,
  ];
}

int _starIndex(double x) => x < 38 ? 0 : (x < 42 ? 1 : 2);

List<PixelRect> _wait(int f) {
  if (f != 4 && f != 5) return spriteWait;
  return [for (final (x, y, w, h, c) in spriteWait) y < 116 ? (x, y - 1, w, h, c) : (x, y, w, h, c)];
}

/// 벤치에서 조는 캐릭터의 z 두 개: 각각 위로 얼마나 떠올랐는지(격자 단위)와 불투명도(0~1).
/// 장면마다 조금씩 떠오르며 흐려지고, 다 떠오르면 처음 자리로 돌아온다. 두 z 는 반 바퀴씩 어긋난다.
List<(double rise, double opacity)> fieldSleepZs(int frame) {
  final f = frame % fieldFrameCount;
  (double, double) at(int step) {
    final t = step / fieldFrameCount; // 0 ~ 7/8
    return (t * 4, 1 - t * 0.8);
  }

  return [at(f), at((f + fieldFrameCount ~/ 2) % fieldFrameCount)];
}
