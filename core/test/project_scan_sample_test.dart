import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/testing.dart';

/// 진짜 구현의 준비물(ProjectScanSample)이 가짜 결과(at33Report)와 같은 폴더를 쓰는지 확인한다.
void main() {
  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('scan_sample'));
  tearDown(() => temp.delete(recursive: true));

  test('비밀값 줄 위치가 가짜 결과와 같다', () async {
    await ProjectScanSample.write(temp);
    final report = FakeProjectScan.at33Report('x');
    for (final s in report.secretLines) {
      final lines = await File('${temp.path}/${s.path}').readAsLines();
      expect(lines[s.line - 1], contains('password'), reason: '$s');
    }
  });

  test('보낼 파일 내용이 가짜 결과와 같고, 빠질 파일도 실제로 있다', () async {
    await ProjectScanSample.write(temp);
    for (final f in FakeProjectScan.at33Report('x').filesToSend) {
      expect(await File('${temp.path}/${f.path}').readAsString(), f.text, reason: f.path);
    }
    for (final path in ProjectScanSample.excludedPaths) {
      expect(File('${temp.path}/$path').existsSync(), isTrue, reason: path);
    }
    expect(File('${temp.path}/.gitignore').existsSync(), isTrue);
  });

  test('gitignore: false 면 .gitignore 만 없다', () async {
    await ProjectScanSample.write(temp, gitignore: false);
    expect(File('${temp.path}/.gitignore').existsSync(), isFalse);
    expect(File('${temp.path}/.env').existsSync(), isTrue);
  });
}
