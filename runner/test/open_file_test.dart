import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_runner/src/github/open_url.dart';

void main() {
  test('없는 파일은 열지 않고 예외를 던진다(화면이 실패를 안내하도록)', () async {
    final missing = '${Directory.systemTemp.path}${Platform.pathSeparator}popoling-no-such-file.yaml';
    await expectLater(openFileWithDefaultApp(missing), throwsA(isA<FileSystemException>()));
  });
}
