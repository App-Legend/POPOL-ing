import 'dart:ui' as ui;

import 'package:flutter/services.dart';

// 운동장 그림(낮 경기장, #216): 크기·자리·그림 파일.
// 그림은 `tool/field_art/build.py` 로 만든다. 장면 수·한 장 폭·레인 수를 바꾸면 거기도 같이 바꾼다.
// 좌표는 그림 1칸 단위(배경 106×296)이고, 화면에서는 패널 크기에 맞춰 늘린다([fieldLayout]).

const fieldArtWidth = 106.0;

/// 운동장 레인 수. 넘치면 마지막 레인이 "외 n개" 묶음이다.
const fieldLaneCount = 6;

/// 트랙: 위에서부터 1레인.
const fieldLaneTop = 44.0;
const fieldLaneHeight = 28.0;
const fieldTrackBottom = fieldLaneTop + fieldLaneHeight * fieldLaneCount;

/// 잔디가 시작하는 y(트랙 아래 흰 줄 다음).
const fieldGrassTop = fieldTrackBottom + 3;

/// 배경 그림 높이. 그림이 가장 작을 때의 높이이고, 패널이 길면 잔디를 늘려 더 길게 그린다.
const fieldArtHeight = fieldGrassTop + 81;

/// 잔디를 늘릴 때 나누는 y. 위(출발 대기 자리까지)는 위에 두고, 아래(벤치·코치)는 바닥에 붙이고, 사이를 잔디 조각으로 채운다.
const fieldGrassSplit = fieldGrassTop + 32;

/// 늘린 사이를 채우는 잔디 조각([fieldGrassAsset])의 높이.
const fieldGrassTileHeight = 24;

/// 패널 칸 [size] 에 그림을 놓는 법. 폭에 맞춰 키우고, 세로가 남으면 그림을 그만큼 길게 그린다([height] 가 늘어남, 잔디).
/// 세로가 모자라면 높이에 맞춰 줄여 가운데([left])에 두고, 양옆은 배경 맨 가장자리 줄을 늘려 채운다.
/// 그래서 어느 창에서도 빈칸이 보이지 않는다.
({double scale, double left, double height}) fieldLayout(ui.Size size) {
  if (size.isEmpty) return (scale: 0, left: 0, height: fieldArtHeight);
  final byWidth = size.width / fieldArtWidth;
  if (size.height >= fieldArtHeight * byWidth) return (scale: byWidth, left: 0, height: size.height / byWidth);
  final scale = size.height / fieldArtHeight;
  return (scale: scale, left: (size.width - fieldArtWidth * scale) / 2, height: fieldArtHeight);
}

/// 선수 그림(높이 28)을 [lane] 레인에 세울 때의 맨 위 y. 발이 레인 바닥 2칸 위에 닿는다.
double fieldFeetTop(int lane) => fieldLaneTop + lane * fieldLaneHeight + fieldLaneHeight - 29;

const _dir = 'packages/popoling_catalog/assets/field';

/// 배경: 하늘·관중석·전광판 틀·트랙·잔디·벤치. 허들·그림자는 없다(선수 자리는 앱이 정한다).
const fieldBackgroundAsset = '$_dir/bg.png';

/// 잔디 조각(106×[fieldGrassTileHeight]). 줄무늬가 배경과 같은 자리라 위아래로 이어 붙인다.
const fieldGrassAsset = '$_dir/grass.png';

/// 동작 그림 한 벌: 같은 크기 장면을 가로로 이어 붙였고, [periodMs] 에 한 바퀴 돈다.
class FieldSheet {
  const FieldSheet(this.name, {required this.frameWidth, required this.frames, required this.periodMs, this.frameHeight = 28});

  final String name;
  final int frameWidth;
  final int frameHeight;
  final int frames;
  final int periodMs;

  String get asset => '$_dir/$name.png';
}

/// 선수 팀 색(셔츠·머리띠).
enum FieldTeam { coral, teal, gold, violet }

const fieldRunSheets = {
  FieldTeam.coral: FieldSheet('run_coral', frameWidth: 24, frames: 6, periodMs: 660),
  FieldTeam.teal: FieldSheet('run_teal', frameWidth: 24, frames: 6, periodMs: 660),
  FieldTeam.gold: FieldSheet('run_gold', frameWidth: 24, frames: 6, periodMs: 660),
  FieldTeam.violet: FieldSheet('run_violet', frameWidth: 24, frames: 6, periodMs: 660),
};

/// 넘어짐(실패): 엉덩방아를 찧고 앉아 있고, 머리 위로 별이 돈다.
const fieldDazedSheet = FieldSheet('dazed', frameWidth: 30, frames: 4, periodMs: 900);

/// 출발 대기: 잔디에서 제자리 뛰기. 많아야 둘(코랄·청록)을 세운다.
const fieldIdleSheets = [
  FieldSheet('idle_coral', frameWidth: 24, frames: 2, periodMs: 900),
  FieldSheet('idle_teal', frameWidth: 24, frames: 2, periodMs: 900),
];

/// 벤치에서 조는 중(오래됨): 고개를 떨구고 Z 가 떠오른다.
const fieldSleepSheet = FieldSheet('sleep', frameWidth: 28, frames: 3, periodMs: 2100);

/// 코치: 클립보드를 들고 있다가 호루라기를 분다.
const fieldCoachSheet = FieldSheet('coach', frameWidth: 28, frames: 2, periodMs: 2400);

/// 관중석(y 16~35): 손을 드는 관중이 바뀐다.
const fieldCrowdSheet = FieldSheet('crowd', frameWidth: 106, frameHeight: 20, frames: 2, periodMs: 1100);

/// 속도선: 32×28 한 칸을 가로로 이어 붙여 [periodMs] 에 한 칸씩 왼쪽으로 흘린다.
const fieldSpeedSheet = FieldSheet('speed', frameWidth: 32, frames: 1, periodMs: 350);

final fieldSheets = [
  for (final team in FieldTeam.values) fieldRunSheets[team]!,
  fieldDazedSheet,
  ...fieldIdleSheets,
  fieldSleepSheet,
  fieldCoachSheet,
  fieldCrowdSheet,
  fieldSpeedSheet,
];

/// 프로젝트([key])마다 늘 같은 팀 색. 목록 순서가 바뀌어도 선수 색이 바뀌지 않게 이름으로 정한다.
FieldTeam fieldTeamOf(String key) {
  var hash = 0;
  for (final unit in key.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return FieldTeam.values[hash % FieldTeam.values.length];
}

/// 선수 발밑 그림자: 가운데 [cx], 맨 위 [y] 에서 두 줄(윗줄 w+1 칸, 아랫줄은 양쪽 2칸씩 짧다).
List<ui.Rect> fieldShadowRects(double cx, double y, int w) {
  final half = w ~/ 2;
  return [
    ui.Rect.fromLTWH(cx - half, y, half * 2 + 1.0, 1),
    ui.Rect.fromLTWH(cx - half + 2, y + 1, half * 2 - 3.0, 1),
  ];
}

/// 그림자 색: 트랙 위는 진한 파랑, 잔디 위는 진한 초록.
ui.Color fieldShadowColor(double y) => y < fieldTrackBottom ? const ui.Color(0xFF30489E) : const ui.Color(0xFF257164);

/// 불러 둔 운동장 그림. 다 쓰면 [dispose].
class FieldArt {
  FieldArt._(this.background, this.grass, this._sheets);

  final ui.Image background;
  final ui.Image grass;
  final Map<String, ui.Image> _sheets;

  ui.Image sheet(FieldSheet s) => _sheets[s.name]!;

  /// [bundle] 에서 배경과 동작 그림을 모두 읽는다. 하나라도 못 읽으면 실패한다.
  static Future<FieldArt> load(AssetBundle bundle) async {
    Future<ui.Image> image(String asset) async {
      final data = await bundle.load(asset);
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    }

    final background = await image(fieldBackgroundAsset);
    final grass = await image(fieldGrassAsset);
    final sheets = <String, ui.Image>{};
    for (final s in fieldSheets) {
      sheets[s.name] = await image(s.asset);
    }
    return FieldArt._(background, grass, sheets);
  }

  void dispose() {
    background.dispose();
    grass.dispose();
    for (final img in _sheets.values) {
      img.dispose();
    }
  }
}
