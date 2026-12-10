import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_project/src/discovery/git_remote.dart';

void main() {
  late Directory folder;

  setUp(() async => folder = await Directory.systemTemp.createTemp('popoling_remote'));
  tearDown(() async => folder.delete(recursive: true));

  Future<String?> withConfig(String body) async {
    await Directory('${folder.path}/.git').create();
    await File('${folder.path}/.git/config').writeAsString(body);
    return gitRemoteUrl(folder.path);
  }

  test('.git 이 없으면 null', () async {
    expect(await gitRemoteUrl(folder.path), isNull);
  });

  test('SSH 주소를 https 로 바꾸고 .git 을 뗀다', () async {
    expect(await withConfig('[remote "origin"]\n\turl = git@github.com:example/shop.git\n'),
        'https://github.com/example/shop');
  });

  test('https 주소는 .git 만 뗀다', () async {
    expect(await withConfig('[remote "origin"]\n\turl = https://github.com/example/shop.git\n'),
        'https://github.com/example/shop');
  });

  test('https 주소에 든 사용자정보(토큰)를 뗀다', () async {
    expect(await withConfig('[remote "origin"]\n\turl = https://ghp_secret@github.com/example/shop.git\n'),
        'https://github.com/example/shop');
  });

  test('ssh:// 주소의 포트를 경로에 넣지 않는다', () async {
    expect(await withConfig('[remote "origin"]\n\turl = ssh://git@git.example.com:2222/example/shop.git\n'),
        'https://git.example.com/example/shop');
  });

  test('remote 가 없으면 서브모듈 url 은 집지 않는다', () async {
    expect(await withConfig('[submodule "lib"]\n\turl = https://github.com/u/lib.git\n'), isNull);
  });

  test('origin 이 있으면 다른 remote 보다 origin 을 쓴다', () async {
    expect(
        await withConfig('[remote "upstream"]\n\turl = https://github.com/u/up\n'
            '[remote "origin"]\n\turl = https://github.com/u/mine\n'),
        'https://github.com/u/mine');
  });

  test('remote 가 없으면 null', () async {
    expect(await withConfig('[core]\n\tbare = false\n'), isNull);
  });
}
