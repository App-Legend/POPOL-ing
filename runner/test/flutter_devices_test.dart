import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_runner/src/process/flutter_devices.dart';

const _desktop = '{"name":"Chrome","id":"chrome","targetPlatform":"web-javascript","emulator":false}';
const _phone = '{"name":"Pixel 8","id":"R3CN","targetPlatform":"android-arm64","emulator":false}';
const _emulator = '{"name":"sdk gphone64","id":"emulator-5554","targetPlatform":"android-arm64","emulator":true}';
const _emulators = '''
Id                  • Name          • Manufacturer • Platform

apple_ios_simulator • iOS Simulator • Apple        • ios
Pixel_9             • Pixel 9       • Google       • android
''';

/// [devices] 는 `flutter devices` 를 부를 때마다 앞에서부터 하나씩 쓴다. 마지막 것은 계속 쓴다.
(FlutterDevices, List<String>) fake(List<List<String>> devices) {
  final calls = <String>[];
  var i = 0;
  return (
    FlutterDevices(
      poll: Duration.zero,
      run: (c) async {
        calls.add(c.join(' '));
        final out = switch (c) {
          ['flutter', 'devices', ...] => '[${devices[i < devices.length - 1 ? i++ : i].join(',')}]',
          ['flutter', 'emulators'] => _emulators,
          ['adb', ...] => '1\n',
          _ => '',
        };
        return ProcessResult(0, 0, out, '');
      },
    ),
    calls
  );
}

void main() {
  test('휴대폰, 켜진 에뮬레이터, 꺼진 에뮬레이터 순서', () async {
    final (d, _) = fake([[_desktop, _emulator, _phone]]);
    expect((await d.targets()).map((t) => t.id), ['R3CN', 'emulator-5554', 'apple_ios_simulator']);
  });

  test('다시 실행하면 지난번 기기, 없어졌으면 다시 묻는다', () async {
    final (d, _) = fake([[], [_emulator], []]);
    final pixel = (await d.targets()).last;
    expect(FlutterDevices.again(pixel, await d.targets())?.id, 'emulator-5554'); // 그때 켠 에뮬레이터
    expect(FlutterDevices.again(pixel, await d.targets())?.id, 'Pixel_9'); // 꺼졌으면 다시 켠다
    final phone = (id: 'R3CN', name: 'Pixel 8', platform: 'android', emulator: false, off: false);
    expect(FlutterDevices.again(phone, await d.targets()), isNull);
  });

  test('꺼진 에뮬레이터는 켠 뒤 나타난 기기 ID', () async {
    final (d, calls) = fake([[], [], [_emulator]]);
    final pixel = (await d.targets()).last;
    expect(await d.ready(pixel, cancelled: () => false), 'emulator-5554');
    expect(calls, contains('flutter emulators --launch Pixel_9'));
  });

  test('모바일 전용 flutter run 에만 적용', () {
    final dir = Directory.systemTemp.createTempSync('popoling_mobile_');
    addTearDown(() => dir.deleteSync(recursive: true));
    Directory('${dir.path}/android').createSync();
    expect(FlutterDevices.applies(['flutter', 'run'], dir.path), isTrue);
    expect(FlutterDevices.applies(['flutter', 'run', '-d', 'chrome'], dir.path), isFalse);
    expect(FlutterDevices.applies(['npm', 'run'], dir.path), isFalse);
    Directory('${dir.path}/web').createSync();
    expect(FlutterDevices.applies(['flutter', 'run'], dir.path), isTrue, reason: 'web/ 이 있어도 목록에 브라우저를 더해 고르게 한다');
  });

  test('이 컴퓨터·브라우저는 그 폴더가 있는 앱에만 목록에 더한다', () async {
    const mac = '{"name":"macOS","id":"macos","targetPlatform":"darwin","emulator":false}';
    const server = '{"name":"Web Server","id":"web-server","targetPlatform":"web-javascript","emulator":false}';
    final (d, _) = fake([[mac, _desktop, server, _phone]]);
    expect((await d.targets()).where((t) => !t.off).map((t) => t.id), ['R3CN']);
    expect((await d.targets(desktop: true, web: true)).where((t) => !t.off).map((t) => t.id), ['R3CN', 'macos', 'chrome']);
  });
}
