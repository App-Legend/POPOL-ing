import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_runner/src/git/git_adapter.dart';

late Directory root;

String at(String name) => '${root.path}${Platform.pathSeparator}$name';

String git(String folder, List<String> args) {
  final r = Process.runSync('git', ['-c', 'user.name=t', '-c', 'user.email=t@example.com', '-c', 'commit.gpgsign=false', ...args],
      workingDirectory: folder);
  if (r.exitCode != 0) throw StateError('git $args: ${r.stderr}');
  return (r.stdout as String).trim();
}

void write(String folder, String name, String text) => File('$folder${Platform.pathSeparator}$name').writeAsStringSync(text);
String read(String folder, String name) => File('$folder${Platform.pathSeparator}$name').readAsStringSync().trim();

/// 커밋 시각을 [when] 으로 정해 만든다(브랜치 최신순을 가리는 테스트에서 같은 초가 겹치지 않게).
void commitAt(String folder, String name, String text, DateTime when) {
  write(folder, name, text);
  git(folder, ['add', '.']);
  final r = Process.runSync(
    'git',
    ['-c', 'user.name=t', '-c', 'user.email=t@example.com', '-c', 'commit.gpgsign=false', 'commit', '-qm', text],
    workingDirectory: folder,
    environment: {'GIT_COMMITTER_DATE': when.toUtc().toIso8601String(), 'GIT_AUTHOR_DATE': when.toUtc().toIso8601String()},
  );
  if (r.exitCode != 0) throw StateError('시각을 정한 커밋 실패: ${r.stderr}');
}

void commit(String folder, String name, String text) {
  write(folder, name, text);
  git(folder, ['add', '.']);
  git(folder, ['commit', '-qm', text]);
}

/// 원격에 [name] 을 바꾼 커밋을 올린다(다른 팀원).
void teammate(String text, {String name = 'a.txt'}) {
  commit(at('other'), name, text);
  git(at('other'), ['push', '-q', 'origin', 'main']);
}

void main() {
  final adapter = GitAdapter();
  late String mine;

  setUp(() {
    root = Directory.systemTemp.createTempSync('popoling_git_');
    git(root.path, ['init', '-q', '--bare', '-b', 'main', 'remote.git']);
    git(root.path, ['clone', '-q', 'remote.git', 'other']);
    git(at('other'), ['checkout', '-q', '-B', 'main']);
    commit(at('other'), 'a.txt', '1');
    git(at('other'), ['push', '-q', '-u', 'origin', 'main']);
    git(root.path, ['clone', '-q', 'remote.git', 'mine']);
    mine = at('mine');
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('저장소가 아니면 null', () async {
    final plain = Directory(at('plain'))..createSync();
    expect(await adapter.status(plain.path), isNull);
    expect(await adapter.pull(plain.path), isNull);
  });

  test('뒤처진 커밋 2개를 보여 주고, 받으면 사라진다 (AT-23)', () async {
    teammate('2');
    teammate('3');
    expect(await adapter.fetch(mine), isTrue);
    final s = (await adapter.status(mine))!;
    expect((s.branch, s.changed, s.ahead, s.behind), ('main', 0, 0, 2));

    final r = (await adapter.pull(mine))!;
    expect((r.outcome, r.message), (ItemOutcome.ok, 'origin/main에서 새 커밋 2개를 받았어요.'));
    expect((await adapter.status(mine))!.behind, 0);
    expect(read(mine, 'a.txt'), '3');
    expect((await adapter.pull(mine))!.message, 'origin/main에서 받을 새 커밋이 없어요.');
  });

  test('Git 탭에서 받으면 실행 이야기를 붙이지 않는다 (#84)', () async {
    write(mine, 'new.txt', 'mine');
    expect((await adapter.pull(mine, beforeRun: false))!.message, '커밋하지 않은 변경 1개가 있어요.');
    File('$mine${Platform.pathSeparator}new.txt').deleteSync();
    teammate('2');
    expect((await adapter.pull(mine, beforeRun: false))!.message, 'origin/main에서 새 커밋 1개를 받았어요.');
    commit(mine, 'b.txt', 'mine');
    expect((await adapter.pull(mine, beforeRun: false))!.message, 'origin/main에서 받을 새 커밋이 없어요. 올리지 않은 내 커밋이 1개 있어요.');
  });

  for (final (name, file) in [('고친 파일', 'a.txt'), ('새 파일', 'new.txt')]) {
    test('커밋하지 않은 변경($name)이 있으면 건너뛰고 파일은 그대로다 (AT-24)', () async {
      teammate('2');
      write(mine, file, 'mine');
      expect((await adapter.status(mine))!.changed, 1);
      final r = (await adapter.pull(mine))!;
      expect(r.outcome, ItemOutcome.skipped);
      expect(r.message, contains('커밋하지 않은 변경 1개'));
      expect(read(mine, file), 'mine');
      if (file != 'a.txt') expect(read(mine, 'a.txt'), '1');
    });
  }

  test('원격에 접속할 수 없으면 건너뛴다 (AT-24)', () async {
    git(mine, ['remote', 'set-url', 'origin', at('gone.git')]);
    expect(await adapter.fetch(mine), isFalse);
    final r = (await adapter.pull(mine))!;
    expect(r.outcome, ItemOutcome.skipped);
    expect(r.message, contains('접속할 수 없어요'));
    expect(read(mine, 'a.txt'), '1');
  });

  test('내 커밋과 갈라졌으면 병합하지 않고 건너뛴다', () async {
    teammate('2');
    commit(mine, 'b.txt', 'mine');
    final head = git(mine, ['rev-parse', 'HEAD']);
    final r = (await adapter.pull(mine))!;
    expect(r.message, contains('내 커밋 1개'));
    expect(git(mine, ['rev-parse', 'HEAD']), head);
  });

  test('내 커밋이 원격보다 앞서기만 하면 그대로 두고, 내 커밋을 포함해 실행한다고 알린다', () async {
    commit(mine, 'b.txt', 'mine');
    final head = git(mine, ['rev-parse', 'HEAD']);
    final r = (await adapter.pull(mine))!;
    expect((r.outcome, r.message), (ItemOutcome.ok, 'origin/main에서 받을 새 커밋이 없어요. 올리지 않은 내 커밋 1개를 포함해 실행했어요.'));
    final s = (await adapter.status(mine))!;
    expect((s.ahead, s.behind), (1, 0));
    expect(git(mine, ['rev-parse', 'HEAD']), head);
    expect(git(at('remote.git'), ['rev-parse', 'main']), isNot(head), reason: 'push 하지 않는다');
  });

  test('popoling.yaml 이 바뀌어도 받는다(바뀐 명령은 실행기가 다시 읽어 확인받는다, #103)', () async {
    teammate('version: 1', name: 'popoling.yaml');
    final r = (await adapter.pull(mine))!;
    expect(r.outcome, ItemOutcome.ok);
    expect(File('$mine${Platform.pathSeparator}popoling.yaml').readAsStringSync(), contains('version: 1'));
  });

  test('연결된 원격 브랜치가 없거나 브랜치가 아니면 건너뛴다', () async {
    git(mine, ['checkout', '-q', '-b', 'local']);
    expect((await adapter.pull(mine))!.message, contains('원격 브랜치가 없어요'));
    git(mine, ['checkout', '-q', '--detach']);
    expect((await adapter.status(mine))!.branch, isNull);
    expect((await adapter.pull(mine))!.outcome, ItemOutcome.skipped);
  });

  test('저장소의 Git 훅을 실행하지 않는다', () async {
    final hook = File('$mine/.git/hooks/post-merge');
    hook.parent.createSync(recursive: true);
    hook.writeAsStringSync('#!/bin/sh\necho ran > hook-ran\n');
    if (!Platform.isWindows) Process.runSync('chmod', ['+x', hook.path]);
    teammate('2');
    expect((await adapter.pull(mine))!.outcome, ItemOutcome.ok);
    expect(File('$mine/hook-ran').existsSync(), isFalse);
  });

  for (final key in ['core.sshCommand', 'credential.helper', 'credential.https://x.y.helper', 'remote.origin.uploadpack', 'filter.x.clean']) {
    test('저장소 설정에 $key 가 있으면 명령을 실행하지 않고 건너뛴다', () async {
      teammate('2');
      git(mine, ['config', key, 'echo ran > "$mine/ran"; false']);
      if (key.startsWith('filter')) {
        write(mine, '.gitattributes', '* filter=x');
        write(mine, 'a.txt', '3');
        expect(await adapter.status(mine), isNull);
      } else {
        expect(await adapter.status(mine), isNotNull);
        expect(await adapter.fetch(mine), isFalse);
      }
      expect((await adapter.pull(mine))!.message, contains('Git 설정'));
      expect(File('$mine/ran').existsSync(), isFalse);
    });
  }

  test('폴더를 추적하지 않는 상위 저장소는 무시한다', () async {
    final sub = Directory('$mine/projects/demo')..createSync(recursive: true);
    write(sub.path, 'x.txt', 'x');
    write(mine, '.git/info/exclude', 'projects');
    teammate('2');
    expect(await adapter.status(sub.path), isNull);
    expect(await adapter.fetch(sub.path), isFalse);
    expect(await adapter.pull(sub.path), isNull);
    expect(read(mine, 'a.txt'), '1');
  });

  test('새 폴더 안의 파일도 하나씩 세고, 숨기는 설정을 따르지 않는다', () async {
    git(mine, ['config', 'status.showUntrackedFiles', 'no']);
    Directory('$mine/new').createSync();
    write(mine, 'new/a', 'a');
    write(mine, 'new/b', 'b');
    expect((await adapter.status(mine))!.changed, 2);
  });

  test('커밋 안 한 변경의 파일 이름을 알려 준다(바꾼 것·새 파일·이름에 공백)', () async {
    write(mine, 'a.txt', 'changed');
    Directory('$mine/dir').createSync();
    write(mine, 'dir/new file.txt', 'x');
    final s = (await adapter.status(mine))!;
    expect(s.changed, 2);
    expect(s.files..sort(), ['a.txt', 'dir/new file.txt']);
  });

  test('파일 이름은 최대 ${GitStatus.maxFiles}개만 담고 개수는 그대로 센다', () async {
    for (var i = 0; i < GitStatus.maxFiles + 5; i++) {
      write(mine, 'f$i.txt', '$i');
    }
    final s = (await adapter.status(mine))!;
    expect((s.changed, s.files.length), (GitStatus.maxFiles + 5, GitStatus.maxFiles));
  });

  test('incoming: 받을 커밋을 최신 순으로 작성자와 함께 알려 주고, 받으면 비고, 원격 브랜치가 없으면 빈 목록', () async {
    expect(await adapter.incoming(mine), isEmpty);
    teammate('2');
    teammate('3');
    expect(await adapter.fetch(mine), isTrue);
    final list = await adapter.incoming(mine);
    expect(list.map((c) => c.subject), ['3', '2']);
    expect(list.first.author, 't');
    await adapter.pull(mine);
    expect(await adapter.incoming(mine), isEmpty);
    git(mine, ['checkout', '-q', '-b', 'local-only']);
    expect(await adapter.incoming(mine), isEmpty);
    expect(await adapter.incoming((Directory(at('plain'))..createSync()).path), isEmpty);
  });

  test('incomingFiles: 받을 커밋이 바꾸는 파일을 알려 주고, 내 변경 파일과 겹치는지 비교할 수 있다', () async {
    teammate('2', name: 'a.txt');
    teammate('x', name: 'b.txt');
    expect(await adapter.fetch(mine), isTrue);
    write(mine, 'a.txt', 'mine');
    write(mine, 'c.txt', 'mine');
    final changed = (await adapter.status(mine))!.files;
    final incoming = await adapter.incomingFiles(mine);
    expect(incoming, {'a.txt', 'b.txt'});
    expect(changed.toSet().intersection(incoming), {'a.txt'});
    expect(await adapter.incomingFiles((Directory(at('plain'))..createSync()).path), isEmpty);
  });

  test('fetchedAt: 받기 전에는 null, fetch 하면 그 시각', () async {
    final before = DateTime.now().subtract(const Duration(seconds: 2));
    expect(await adapter.fetchedAt(mine), isNull);
    expect(await adapter.fetch(mine), isTrue);
    expect((await adapter.fetchedAt(mine))!.isAfter(before), isTrue);
  });

  test('fetch 하는 사이 막으면 파일을 바꾸지 않는다', () async {
    teammate('2');
    var asked = 0;
    final r = (await adapter.pull(mine, veto: () => asked++ == 0 ? null : '멈춤'))!;
    expect((r.outcome, r.message), (ItemOutcome.skipped, '멈춤'));
    expect(read(mine, 'a.txt'), '1');
  });

  test('같은 저장소의 다른 폴더에서 동시에 받아도 서로 방해하지 않는다', () async {
    Directory('${at('other')}/app').createSync();
    teammate('x', name: 'app/x.txt');
    await adapter.pull(mine);
    teammate('2');
    final all = await Future.wait([for (var i = 0; i < 3; i++) ...[adapter.pull(mine), adapter.pull('$mine/app')]]);
    expect(all.map((r) => r!.outcome), everyElement(ItemOutcome.ok));
  });

  test('동시에 불러도 서로 방해하지 않는다', () async {
    teammate('2');
    final (fetched, pulled) = await (adapter.fetch(mine), adapter.pull(mine)).wait;
    expect(fetched, isTrue);
    expect(pulled!.outcome, ItemOutcome.ok);
  });

  test('원격이 느리면 이미 하는 확인을 함께 기다리고, 끊지 않은 채 지금 코드로 실행한다', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0); // 받기만 하고 답하지 않는 원격
    addTearDown(server.close);
    final sockets = <Socket>[];
    server.listen((s) {
      sockets.add(s);
      s.listen((_) {}, onError: (_) {});
    });
    final slow = GitAdapter(timeout: const Duration(seconds: 3));
    final url = git(mine, ['remote', 'get-url', 'origin']);
    git(mine, ['remote', 'set-url', 'origin', 'git://127.0.0.1:${server.port}/x']);

    var done = false;
    final shown = slow.fetch(mine).whenComplete(() => done = true);
    final r = (await slow.pull(mine))!;
    expect((r.outcome, r.message), (ItemOutcome.skipped, '원격 저장소를 확인하는 데 오래 걸리고 있어요. 지금 코드로 실행했어요.'));
    expect(sockets, hasLength(1));
    expect(done, isFalse);

    for (final s in sockets) {
      s.destroy();
    }
    expect(await shown, isFalse);
    git(mine, ['remote', 'set-url', 'origin', url]);
    teammate('2');
    expect((await slow.pull(mine))!.outcome, ItemOutcome.ok);
    expect(read(mine, 'a.txt'), '2');
  });

  group('remoteUrl', () {
    test('origin 주소를 읽는다', () async {
      expect(await adapter.remoteUrl(mine), endsWith('remote.git'));
    });

    test('원격이 없거나 저장소가 아니면 null', () async {
      git(mine, ['remote', 'remove', 'origin']);
      expect(await adapter.remoteUrl(mine), isNull);
      final plain = Directory(at('plain'))..createSync();
      expect(await adapter.remoteUrl(plain.path), isNull);
    });
  });

  group('history', () {
    test('브랜치 3개와 합친 지점을 읽는다 (AT-30)', () async {
      git(mine, ['checkout', '-qb', 'dev']);
      commit(mine, 'b.txt', 'dev1');
      git(mine, ['checkout', '-qb', 'feat/login']);
      commit(mine, 'c.txt', 'login1');
      git(mine, ['checkout', '-q', 'dev']);
      git(mine, ['merge', '-q', '--no-ff', '-m', 'merge login', 'feat/login']);
      final h = (await adapter.history(mine))!;
      expect(h.branches.map((b) => b.name), ['main', 'dev', 'feat/login']);
      expect(h.current, 'dev');
      expect(h.commits.last.subject, 'merge login');
      expect(h.commits.last.parents, hasLength(2));
      expect(h.commits.first.subject, '1'); // 오래된 것 먼저
    });

    test('로컬과 원격 끝이 갈라져도 둘 다 읽는다 (올리지 않은 커밋이 사라지지 않게)', () async {
      teammate('2');
      commit(mine, 'mine.txt', 'unpushed');
      expect(await adapter.fetch(mine), isTrue);
      final h = (await adapter.history(mine))!;
      expect(h.branches.map((b) => b.name).toSet(), {'main'});
      expect(h.branches.map((b) => b.tip).toSet(), {git(mine, ['rev-parse', 'origin/main']), git(mine, ['rev-parse', 'main'])});
      expect(h.commits.map((c) => c.subject), containsAll(['2', 'unpushed']));
    });

    test('브랜치는 최대 ${GitAdapter.maxBranches}개: main·dev 먼저, 나머지는 최근 커밋순, 마지막 커밋 시각도 담는다', () async {
      final base = DateTime.now().add(const Duration(days: 1)); // main 의 커밋보다 늦게, 브랜치마다 1분씩 차이
      for (var i = 0; i < GitAdapter.maxBranches + 4; i++) {
        git(mine, ['checkout', '-q', 'main']);
        git(mine, ['checkout', '-qb', 'feat/b$i']);
        commitAt(mine, 'f$i.txt', 'b$i', base.add(Duration(minutes: i)));
      }
      git(mine, ['checkout', '-qb', 'dev', 'main']);
      final h = (await adapter.history(mine))!;
      final names = h.branches.map((b) => b.name).toSet().toList();
      expect(names, hasLength(GitAdapter.maxBranches));
      expect(names.take(2), ['main', 'dev']);
      expect(names.skip(2).first, 'feat/b${GitAdapter.maxBranches + 3}', reason: '가장 최근에 커밋한 브랜치가 그다음');
      expect(h.lastCommits.keys.toSet(), names.toSet());
      expect(h.lastCommits['main'], isA<DateTime>());
    });

    test('지금 브랜치는 오래됐어도 20개 안에 든다', () async {
      git(mine, ['checkout', '-qb', 'old']); // 지금 브랜치(커밋 없음, main 과 같은 시각)
      final base = DateTime.now().add(const Duration(days: 1));
      for (var i = 0; i < GitAdapter.maxBranches + 2; i++) {
        git(mine, ['checkout', '-q', 'main']);
        git(mine, ['checkout', '-qb', 'feat/n$i']);
        commitAt(mine, 'g$i.txt', 'n$i', base.add(Duration(minutes: i)));
      }
      git(mine, ['checkout', '-q', 'old']);
      final h = (await adapter.history(mine))!;
      expect(h.current, 'old');
      expect(h.branches.map((b) => b.name).toSet(), contains('old'));
      expect(h.branches.map((b) => b.name).toSet(), hasLength(GitAdapter.maxBranches));
    });

    test('로컬과 원격 끝이 같으면 한 번만', () async {
      final h = (await adapter.history(mine))!;
      expect(h.branches.map((b) => b.name), ['main']);
    });

    test('저장소 설정의 서명 확인 프로그램을 실행하지 않는다', () async {
      final marker = File(at('ran'));
      final script = File(at('fake-gpg.sh'))
        ..writeAsStringSync('#!/bin/sh\ntouch "${marker.path}"\n');
      Process.runSync('chmod', ['+x', script.path]);
      final raw = git(mine, ['cat-file', 'commit', 'HEAD']);
      final cut = raw.indexOf('\n\n');
      final signed = '${raw.substring(0, cut)}\ngpgsig -----BEGIN PGP SIGNATURE-----\n x\n -----END PGP SIGNATURE-----${raw.substring(cut)}\n';
      final p = await Process.start('git', ['hash-object', '-t', 'commit', '-w', '--stdin'], workingDirectory: mine);
      p.stdin.write(signed);
      await p.stdin.close();
      final id = (await p.stdout.transform(const SystemEncoding().decoder).join()).trim();
      await p.exitCode;
      git(mine, ['update-ref', 'refs/heads/main', id]);
      git(mine, ['config', 'log.showSignature', 'true']);
      git(mine, ['config', 'gpg.program', script.path]);
      expect(await adapter.history(mine), isNotNull);
      expect(marker.existsSync(), isFalse);
    }, skip: Platform.isWindows ? '셸 스크립트로 확인' : false);

    test('원격이 없고 detached 면 current 는 null', () async {
      final solo = Directory(at('solo'))..createSync();
      git(solo.path, ['init', '-q', '-b', 'main']);
      commit(solo.path, 'a.txt', 'x');
      git(solo.path, ['checkout', '-q', '--detach']);
      final h = (await adapter.history(solo.path))!;
      expect(h.current, isNull);
      expect(h.branches.map((b) => b.name), ['main']);
    });

    test('저장소가 아니면 null', () async {
      expect(await adapter.history((Directory(at('plain'))..createSync()).path), isNull);
    });
  });

  group('repositoryFolder', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('popoling_repo_folder'));
    tearDown(() => root.deleteSync(recursive: true));
    String sep(String a, String b) => '$a${Platform.pathSeparator}$b';

    test('바로 아래에 저장소가 하나면 그 폴더, worktree(.git 파일)는 세지 않는다', () {
      Directory(sep(sep(root.path, 'app'), '.git')).createSync(recursive: true);
      Directory(sep(root.path, 'wt-fix')).createSync();
      File(sep(sep(root.path, 'wt-fix'), '.git')).writeAsStringSync('gitdir: ../app/.git/worktrees/wt-fix');
      Directory(sep(root.path, 'docs')).createSync();
      expect(GitAdapter.repositoryFolder(root.path), sep(root.path, 'app'));
    });

    test('저장소가 둘이면 고르지 않고, 저장소 안이면 그대로 둔다', () {
      Directory(sep(sep(root.path, 'a'), '.git')).createSync(recursive: true);
      Directory(sep(sep(root.path, 'b'), '.git')).createSync(recursive: true);
      expect(GitAdapter.repositoryFolder(root.path), root.path);
      expect(GitAdapter.repositoryFolder(sep(root.path, 'a')), sep(root.path, 'a'));
    });

    test('아래에 저장소가 없으면 그대로 둔다', () {
      Directory(sep(root.path, 'docs')).createSync();
      expect(GitAdapter.repositoryFolder(root.path), root.path);
    });
  });
}
