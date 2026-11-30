import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_project/src/discovery/git_exclude.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('popoling_exclude'));
  tearDown(() => dir.delete(recursive: true));

  File exclude() => File('${dir.path}/.git/info/exclude');

  test('.git 이 없으면 아무것도 안 한다', () async {
    await addGitExclude(dir.path, 'popoling.yaml');
    expect(Directory('${dir.path}/.git').existsSync(), isFalse);
  });

  test('.git 이 파일(worktree·서브모듈)이면 아무것도 안 한다', () async {
    await File('${dir.path}/.git').writeAsString('gitdir: /elsewhere');
    await addGitExclude(dir.path, 'popoling.yaml');
    expect(await File('${dir.path}/.git').readAsString(), 'gitdir: /elsewhere');
  });

  test('info/ 가 없으면 만들고 한 줄을 쓴다', () async {
    await Directory('${dir.path}/.git').create();
    await addGitExclude(dir.path, 'popoling.yaml');
    expect(await exclude().readAsString(), 'popoling.yaml\n');
  });

  test('기존 줄은 남기고, 줄바꿈이 없으면 맞춰 붙이고, 두 번 불러도 한 줄', () async {
    await exclude().create(recursive: true);
    await exclude().writeAsString('# git ls-files\n*.log');
    await addGitExclude(dir.path, 'popoling.yaml');
    await addGitExclude(dir.path, 'popoling.yaml');
    expect(await exclude().readAsString(), '# git ls-files\n*.log\npopoling.yaml\n');
  });
}
