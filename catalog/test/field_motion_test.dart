import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_catalog/src/field/field_art.dart';
import 'package:popoling_catalog/src/field/field_motion.dart';

void main() {
  /// [ms] 가 지난 뒤 처음 오는 시계 칸.
  int tickAt(int ms) => (ms * fieldTicksPerSecond + 999) ~/ 1000;

  test('달리기는 0.66초에 6장면을 돌고 처음으로 돌아온다', () {
    final run = fieldRunSheets[FieldTeam.coral]!;
    expect(fieldFrame(run, 0), 0);
    expect(fieldFrame(run, tickAt(120)), 1);
    expect(fieldFrame(run, tickAt(560)), 5);
    expect(fieldFrame(run, tickAt(670)), 0, reason: '한 바퀴 돌면 처음 장면');
  });

  test('동작마다 장면 수와 빠르기가 다르다', () {
    expect([for (var ms = 0; ms < 900; ms += 230) fieldFrame(fieldDazedSheet, tickAt(ms))], [0, 1, 2, 3], reason: '엉덩방아 별: 0.9초에 4장면');
    expect(fieldFrame(fieldSleepSheet, tickAt(700)), 1, reason: '조는 중: 2.1초에 3장면');
    expect(fieldFrame(fieldCoachSheet, tickAt(1200)), 1, reason: '코치 호루라기: 2.4초에 2장면');
    expect(fieldFrame(fieldCrowdSheet, tickAt(560)), 1, reason: '관중: 1.1초에 2장면');
  });

  test('겹쳐 달리는 선수는 장면을 어긋나게 둔다', () {
    final run = fieldRunSheets[FieldTeam.gold]!;
    expect(fieldFrame(run, 0, offset: 2), 2);
    expect(fieldFrame(run, tickAt(560), offset: 2), 1, reason: '5 + 2 를 6 으로 돈다');
  });

  test('속도선은 뒤(왼쪽)로 흐르고 32칸마다 되풀이된다', () {
    expect(fieldSpeedShift(0), 0);
    final a = fieldSpeedShift(tickAt(100));
    expect(a, greaterThan(0));
    expect(a, lessThan(32));
    expect(fieldSpeedShift(tickAt(350)), lessThan(a), reason: '0.35초에 한 칸(32)을 돌아 다시 작아진다');
  });

  test('선수 팀 색은 프로젝트마다 늘 같고, 네 팀이 다 쓰인다', () {
    expect(fieldTeamOf('shop-clone'), fieldTeamOf('shop-clone'));
    final teams = {for (var i = 0; i < 40; i++) fieldTeamOf('project-$i')};
    expect(teams, FieldTeam.values.toSet());
  });

  test('그림자는 두 줄: 윗줄 w+1 칸, 아랫줄은 양쪽 2칸씩 짧다', () {
    final [top, bottom] = fieldShadowRects(38, 99, 9);
    expect(top, const ui.Rect.fromLTWH(34, 99, 9, 1));
    expect(bottom, const ui.Rect.fromLTWH(36, 100, 5, 1));
  });

  test('그림자 색: 트랙 위는 진한 파랑, 잔디 위는 진한 초록', () {
    expect(fieldShadowColor(70), const ui.Color(0xFF30489E));
    expect(fieldShadowColor(190), const ui.Color(0xFF257164));
  });

  test('그림 파일 크기가 장면 수·한 장 폭과 맞는다(tool/field_art/build.py 로 다시 뽑았을 때)', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    Future<ui.Image> image(String asset) async {
      final data = await rootBundle.load(asset);
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      return (await codec.getNextFrame()).image;
    }

    for (final sheet in fieldSheets) {
      final img = await image(sheet.asset);
      expect((img.width, img.height), (sheet.frameWidth * sheet.frames, sheet.frameHeight), reason: sheet.asset);
    }
    final bg = await image(fieldBackgroundAsset);
    expect((bg.width, bg.height), (fieldArtWidth.toInt(), fieldArtHeight.toInt()));
  });
}
