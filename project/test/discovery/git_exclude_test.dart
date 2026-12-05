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

  test('.git 파일이 가리키는 곳이 Git 폴더가 아니면 아무것도 안 한다', () async {
    await File('${dir.path}/.git').writeAsString('gitdir: /elsewhere');
    await addGitExclude(dir.path, 'popoling.yaml');
    expect(await File('${dir.path}/.git').readAsString(), 'gitdir: /elsewhere');

    final fake = await Directory('${dir.path}/not-git').create(); // HEAD 가 없다
    await File('${dir.path}/.git').writeAsString('gitdir: ${fake.path}\n');
    await addGitExclude(dir.path, 'popoling.yaml');
    expect(File('${fake.path}/info/exclude').existsSync(), isFalse);
  });

  test('worktree 는 원래 저장소의 exclude 에 쓴다(상대 경로 commondir)', () async {
    final origin = await Directory('${dir.path}/origin/.git').create(recursive: true);
    await File('${origin.path}/HEAD').writeAsString('ref: refs/heads/main\n');
    final wt = await Directory('${origin.path}/worktrees/dev').create(recursive: true);
    await File('${wt.path}/HEAD').writeAsString('ref: refs/heads/dev\n');
    await File('${wt.path}/commondir').writeAsString('../..\n');
    final folder = await Directory('${dir.path}/dev').create();
    await File('${folder.path}/.git').writeAsString('gitdir: ${wt.path}\n');
    await addGitExclude(folder.path, 'popoling.yaml');
    await addGitExclude(folder.path, 'popoling.yaml');
    expect(await File('${origin.path}/info/exclude').readAsString(), 'popoling.yaml\n');
    expect(File('${wt.path}/info/exclude').existsSync(), isFalse);
  });

  test('서브모듈(commondir 없음)은 그 Git 폴더의 exclude 에 쓴다', () async {
    final module = await Directory('${dir.path}/modules/sub').create(recursive: true);
    await File('${module.path}/HEAD').writeAsString('ref: refs/heads/main\n');
    final folder = await Directory('${dir.path}/sub').create();
    await File('${folder.path}/.git').writeAsString('gitdir: ../modules/sub\n');
    await addGitExclude(folder.path, 'popoling.yaml');
    expect(await File('${module.path}/info/exclude').readAsString(), 'popoling.yaml\n');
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
