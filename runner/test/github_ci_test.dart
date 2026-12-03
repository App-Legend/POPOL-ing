import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/testing.dart';
import 'package:popoling_runner/src/git/git_adapter.dart';
import 'package:popoling_runner/src/github/github_ci.dart';
import 'package:popoling_runner/src/github/token_store.dart';

/// 가짜 GitHub. 웹(`/login/...`)과 API 를 한 서버가 받는다.
class FakeGitHub {
  late HttpServer server;
  String token = 'gho_secret123';
  String loginReply = 'ok'; // ok | access_denied | expired_token | pending
  String? deviceError; // 정하면 /login/device/code 가 400 과 이 error 로 답한다
  bool rateLimited = false; // API 가 403 + x-ratelimit-remaining: 0 으로 답한다
  bool userIsList = false;
  String mergeSha = 'abc'; // PR 의 지금 head. 다르면 409
  int? mergeStatus; // 정하면 합치기가 이 코드와 message 로 답한다
  Map<String, Object?>? mergeBody; // 받은 합치기 요청 본문 // /user 가 예상과 다른 형식으로 답한다
  int? status; // 정하면 API 요청이 모두 이 코드로 답한다
  List<Map<String, Object?>> pulls = [];
  Map<String, List<Map<String, Object?>>> checks = {};
  Map<int, List<Map<String, Object?>>> annotations = {};
  Map<int, Object> logs = {}; // job 번호 → 로그 원문(String 또는 바이트). 없으면 404
  Map<String, Object?>? revoked; // 받은 토큰 폐기 요청 본문
  String? revokeAuth; // 폐기 요청에 붙어 온 Authorization(없어야 한다)
  String? blobAuth; // 로그 파일(리다이렉트 뒤) 요청에 붙어 온 Authorization

  Uri get base => Uri.parse('http://${server.address.host}:${server.port}');

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest q) async {
    final path = q.uri.path;
    if (q.method == 'PUT' && path == '/repos/o/r/pulls/7/merge') {
      final sent = jsonDecode(await utf8.decoder.bind(q).join()) as Map<String, Object?>;
      mergeBody = sent;
      final authed = q.headers.value('authorization') == 'Bearer $token';
      final code = !authed ? 401 : mergeStatus ?? (sent['sha'] == mergeSha ? 200 : 409);
      q.response
        ..statusCode = code
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(code == 200
            ? {'merged': true, 'sha': 'm1', 'message': 'Pull Request successfully merged'}
            : {'message': code == 405 ? 'At least 1 approving review is required by reviewers with write access.' : 'Head branch was modified. Review and try the merge again.'}));
      await q.response.close();
      return;
    }
    if (q.method == 'POST' && path == '/credentials/revoke') {
      revoked = jsonDecode(await utf8.decoder.bind(q).join()) as Map<String, Object?>;
      revokeAuth = q.headers.value('authorization');
      q.response.statusCode = 202;
      await q.response.close();
      return;
    }
    if (path.startsWith('/blob/')) {
      blobAuth = q.headers.value('authorization');
      final log = logs[int.parse(path.split('/')[2])];
      log is List<int> ? q.response.add(log) : q.response.write(log);
      await q.response.close();
      return;
    }
    final jobLog = RegExp(r'^/repos/o/r/actions/jobs/(\d+)/logs$').firstMatch(path);
    if (jobLog != null && q.headers.value('authorization') == 'Bearer $token' && logs.containsKey(int.parse(jobLog[1]!))) {
      q.response
        ..statusCode = 302
        ..headers.set('location', base.resolve('/blob/${jobLog[1]}').toString());
      await q.response.close();
      return;
    }
    Object? body;
    var code = 200;
    if (path == '/login/device/code' && deviceError != null) {
      q.response
        ..statusCode = 400
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': deviceError}));
      await q.response.close();
      return;
    }
    if (rateLimited && !path.startsWith('/login/')) {
      q.response
        ..statusCode = 403
        ..headers.set('x-ratelimit-remaining', '0')
        ..write('{"message":"API rate limit exceeded"}');
      await q.response.close();
      return;
    }
    if (path == '/login/oauth/access_token' && loginReply == '503') {
      q.response
        ..statusCode = 503
        ..write('<html>busy</html>');
      await q.response.close();
      return;
    }
    if (path == '/user' && userIsList && q.headers.value('authorization') == 'Bearer $token') {
      body = [];
    } else if (path == '/login/device/code') {
      body = {'device_code': 'dc', 'user_code': 'WDJB-MJHT', 'verification_uri': 'https://github.com/login/device', 'expires_in': 900, 'interval': 0};
    } else if (path == '/login/oauth/access_token') {
      body = loginReply == 'ok' ? {'access_token': token, 'token_type': 'bearer', 'scope': 'repo'} : {'error': loginReply == 'pending' ? 'authorization_pending' : loginReply};
    } else if (q.headers.value('authorization') != 'Bearer $token') {
      code = 401;
      body = {'message': 'Bad credentials'};
    } else if (status != null) {
      code = status!;
      body = {'message': 'boom $token'};
    } else if (path == '/user') {
      body = {'login': 'octo'};
    } else if (path == '/repos/o/r/pulls') {
      body = pulls;
    } else if (RegExp(r'^/repos/o/r/check-runs/\d+/annotations$').hasMatch(path)) {
      body = annotations[int.parse(path.split('/')[5])] ?? [];
    } else if (path.startsWith('/repos/o/r/commits/') && path.endsWith('/check-runs')) {
      body = {'check_runs': checks[path.split('/')[5]] ?? []};
    } else {
      code = 404;
      body = {'message': 'Not Found'};
    }
    q.response
      ..statusCode = code
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    await q.response.close();
  }
}

String git(String folder, List<String> args) {
  final r = Process.runSync('git', ['-c', 'user.name=t', '-c', 'user.email=t@example.com', '-c', 'commit.gpgsign=false', ...args],
      workingDirectory: folder);
  if (r.exitCode != 0) throw StateError('git $args: ${r.stderr}');
  return (r.stdout as String).trim();
}

/// 원격이 [remote] 인 커밋 하나짜리 저장소.
String repo(Directory root, String remote) {
  final dir = Directory('${root.path}${Platform.pathSeparator}repo')..createSync();
  git(dir.path, ['init', '-q', '-b', 'main']);
  File('${dir.path}${Platform.pathSeparator}a.txt').writeAsStringSync('1');
  git(dir.path, ['add', '.']);
  git(dir.path, ['commit', '-qm', '1']);
  git(dir.path, ['remote', 'add', 'origin', remote]);
  return dir.path;
}

Map<String, Object?> pull(int n, String sha) => {
      'number': n,
      'title': 'PR $n',
      'html_url': 'https://github.com/o/r/pull/$n',
      'head': {'ref': 'feat/x', 'sha': sha},
      'base': {'ref': 'dev'},
    };

Map<String, Object?> run(String name, String? conclusion, String start, String? end, {int id = 1}) => {
      'id': id,
      'name': name,
      'status': end == null ? 'in_progress' : 'completed',
      'conclusion': conclusion,
      'started_at': start,
      'completed_at': end,
      'html_url': 'https://github.com/o/r/runs/1',
    };

/// 보안 저장소를 읽지 못하는 컴퓨터(키체인 잠김 등).
class BrokenTokenStore implements TokenStore {
  @override
  Future<String?> read() => Future.error(StateError('keychain'));
  @override
  Future<void> write(String token) => Future.error(StateError('keychain'));
  @override
  Future<void> delete() async {}
}

const passed = PullCi(number: 7, title: 'PR 7', head: 'feat/x', base: 'dev', url: 'https://github.com/o/r/pull/7', state: CiState.passed, headSha: 'abc');

void main() {
  late Directory root;
  late FakeGitHub gh;
  late TokenStore tokens;

  RunnerGitHubCi make() => RunnerGitHubCi(git: GitAdapter(), tokens: tokens, clientId: 'cid', apiBase: gh.base, webBase: gh.base);

  setUp(() async {
    root = Directory.systemTemp.createTempSync('popoling_gh_');
    gh = FakeGitHub();
    await gh.start();
    tokens = MemoryTokenStore();
  });
  tearDown(() async {
    await gh.server.close(force: true);
    root.deleteSync(recursive: true);
  });

  test('연동 해제하면 이 컴퓨터의 토큰을 지우고 GitHub 에도 폐기를 요청한다', () async {
    tokens = MemoryTokenStore('gho_secret123');
    await make().logout();
    expect(await tokens.read(), isNull);
    expect(gh.revoked, {'credentials': ['gho_secret123']});
    expect(gh.revokeAuth, isNull, reason: '폐기 요청은 로그인 없이 보낸다(로그인해서 보내면 GitHub 가 403)');
  });

  test('연동 해제할 때 인터넷이 끊겨 있어도 이 컴퓨터의 토큰은 지운다', () async {
    tokens = MemoryTokenStore('gho_secret123');
    final ci = make();
    await gh.server.close(force: true);
    await ci.logout();
    expect(await tokens.read(), isNull);
  });

  group('약속', () {
    gitHubCiContract(() async {
      root = Directory.systemTemp.createTempSync('popoling_gh_');
      return GitHubCiFixture(
          ci: make(),
          folder: repo(root, 'https://github.com/o/r.git'),
          denyNextLogin: () async => gh.loginReply = 'access_denied',
          passedPull: passed);
    });
  });

  test('GitHub 주소만 인정한다', () {
    expect(parseGitHubRepo('https://github.com/a/b.git'), (owner: 'a', repo: 'b'));
    expect(parseGitHubRepo('https://github.com/a/b/'), (owner: 'a', repo: 'b'));
    expect(parseGitHubRepo('git@github.com:a/b'), (owner: 'a', repo: 'b'));
    expect(parseGitHubRepo('ssh://git@github.com/a/b.git'), (owner: 'a', repo: 'b'));
    expect(parseGitHubRepo('https://gitlab.com/a/b'), isNull);
    expect(parseGitHubRepo('https://github.com.evil.com/a/b'), isNull);
    expect(parseGitHubRepo('https://github.com/a'), isNull);
  });

  test('원격이 GitHub 가 아니면 notGitHub', () async {
    tokens = MemoryTokenStore('gho_secret123');
    final r = await make().pullRequests(repo(root, 'https://gitlab.com/o/r.git'));
    expect(r, isA<CiUnavailable>().having((r) => r.reason, 'reason', CiUnavailableReason.notGitHub));
  });

  test('PR 과 단계 결과를 읽는다', () async {
    tokens = MemoryTokenStore('gho_secret123');
    gh.pulls = [pull(7, 'abc')];
    gh.checks['abc'] = [
      run('analyze', 'success', '2026-11-30T00:00:00Z', '2026-11-30T00:00:42Z'),
      run('test (runner)', 'failure', '2026-11-30T00:00:10Z', '2026-11-30T00:02:40Z'),
    ];
    final r = await make().pullRequests(repo(root, 'git@github.com:o/r.git')) as CiPulls;
    final p = r.pulls.single;
    expect((p.number, p.title, p.head, p.base, p.url), (7, 'PR 7', 'feat/x', 'dev', 'https://github.com/o/r/pull/7'));
    expect(p.state, CiState.failed);
    expect(p.duration, const Duration(minutes: 2, seconds: 40));
    expect(p.jobs.map((j) => (j.name, j.state, j.duration)), [
      ('analyze', CiState.passed, const Duration(seconds: 42)),
      ('test (runner)', CiState.failed, const Duration(minutes: 2, seconds: 30)),
    ]);
  });

  test('도는 중인 단계가 있으면 도는 중이고 시간이 없다', () async {
    tokens = MemoryTokenStore('gho_secret123');
    gh.pulls = [pull(1, 's')];
    gh.checks['s'] = [run('analyze', null, '2026-11-30T00:00:00Z', null)];
    final p = (await make().pullRequests(repo(root, 'https://github.com/o/r')) as CiPulls).pulls.single;
    expect((p.state, p.duration, p.jobs.single.duration), (CiState.running, null, null));
  });

  test('check run 이 없으면 CI 없음', () async {
    tokens = MemoryTokenStore('gho_secret123');
    gh.pulls = [pull(1, 'none')];
    final p = (await make().pullRequests(repo(root, 'https://github.com/o/r')) as CiPulls).pulls.single;
    expect(p.state, CiState.none);
  });

  test('401 이면 noAccess 이고 토큰을 지운다', () async {
    tokens = MemoryTokenStore('gho_old');
    final ci = make();
    final r = await ci.pullRequests(repo(root, 'https://github.com/o/r'));
    expect(r, isA<CiUnavailable>().having((r) => r.reason, 'reason', CiUnavailableReason.noAccess));
    expect(await ci.account(), isNull);
  });

  test('서버가 꺼져 있으면 offline', () async {
    tokens = MemoryTokenStore('gho_secret123');
    final folder = repo(root, 'https://github.com/o/r');
    final ci = make();
    await gh.server.close(force: true);
    final r = await ci.pullRequests(folder);
    expect(r, isA<CiUnavailable>().having((r) => r.reason, 'reason', CiUnavailableReason.offline));
    await gh.start(); // tearDown 이 닫을 서버
  });

  test('토큰은 오류 메시지에 들어가지 않는다', () async {
    tokens = MemoryTokenStore('gho_secret123');
    gh.status = 500;
    Object? caught;
    CiReport? r;
    try {
      r = await make().pullRequests(repo(root, 'https://github.com/o/r'));
    } catch (e) {
      caught = e;
    }
    expect('$r $caught', isNot(contains('gho_secret123')));
    expect(r, isA<CiUnavailable>());
  });

  test('로그인하면 토큰을 저장하고 이름을 돌려준다', () async {
    final ci = make();
    expect(await ci.finishLogin(await ci.startLogin()), 'octo');
    expect(await tokens.read(), 'gho_secret123');
  });

  test('만료되면 expired, 저장 안 함', () async {
    gh.loginReply = 'expired_token';
    final ci = make();
    await expectLater(ci.finishLogin(await ci.startLogin()),
        throwsA(isA<GitHubLoginFailed>().having((e) => e.reason, 'reason', LoginFailure.expired)));
    expect(await tokens.read(), isNull);
  });

  test('cancelLogin 하면 cancelled', () async {
    gh.loginReply = 'pending';
    final ci = make();
    final waiting = ci.finishLogin(await ci.startLogin());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    ci.cancelLogin();
    await expectLater(waiting, throwsA(isA<GitHubLoginFailed>().having((e) => e.reason, 'reason', LoginFailure.cancelled)));
  });

  test('Client ID 가 없으면 로그인할 수 없다', () {
    expect(RunnerGitHubCi(git: GitAdapter(), tokens: tokens, clientId: '').canLogin, isFalse);
    expect(make().canLogin, isTrue);
  });

  test('보안 저장소를 읽지 못하면 로그인 안 한 것으로 본다', () async {
    tokens = BrokenTokenStore();
    final ci = make();
    expect(await ci.account(), isNull);
    final r = await ci.pullRequests(repo(root, 'https://github.com/o/r'));
    expect(r, isA<CiUnavailable>().having((r) => r.reason, 'reason', CiUnavailableReason.loggedOut));
  });

  test('로그인 확인 중 서버가 HTML 503 을 주면 GitHubLoginFailed(offline)', () async {
    gh.loginReply = '503';
    final ci = make();
    await expectLater(ci.finishLogin(await ci.startLogin()),
        throwsA(isA<GitHubLoginFailed>().having((e) => e.reason, 'reason', LoginFailure.offline)));
  });

  test('토큰을 저장하지 못하면 GitHubLoginFailed', () async {
    tokens = BrokenTokenStore();
    final ci = make();
    await expectLater(ci.finishLogin(await ci.startLogin()), throwsA(isA<GitHubLoginFailed>()));
  });

  test('/user 응답 형식이 다르면 account 는 null', () async {
    tokens = MemoryTokenStore('gho_secret123');
    gh.userIsList = true;
    expect(await make().account(), isNull);
  });

  test('Device Flow 가 꺼져 있으면 rejected 와 GitHub 오류 이름', () async {
    gh.deviceError = 'device_flow_disabled';
    await expectLater(make().startLogin(),
        throwsA(isA<GitHubLoginFailed>().having((e) => (e.reason, e.code), 'reason', (LoginFailure.rejected, 'device_flow_disabled'))));
  });

  test('확인 중 모르는 오류는 rejected 와 오류 이름', () async {
    gh.loginReply = 'incorrect_client_credentials';
    final ci = make();
    await expectLater(ci.finishLogin(await ci.startLogin()),
        throwsA(isA<GitHubLoginFailed>().having((e) => (e.reason, e.code), 'reason', (LoginFailure.rejected, 'incorrect_client_credentials'))));
  });

  test('요청 한도를 넘으면 rateLimited 이고 토큰은 그대로', () async {
    tokens = MemoryTokenStore('gho_secret123');
    gh.rateLimited = true;
    final r = await make().pullRequests(repo(root, 'https://github.com/o/r'));
    expect(r, isA<CiUnavailable>().having((r) => r.reason, 'reason', CiUnavailableReason.rateLimited));
    expect(await tokens.read(), 'gho_secret123');
  });

  group('합치기', () {
    late String folder;
    setUp(() {
      tokens = MemoryTokenStore('gho_secret123');
      folder = repo(root, 'https://github.com/o/r');
    });

    test('본 커밋(sha)과 merge 방식을 보내고 merged', () async {
      expect((await make().merge(folder, passed)).outcome, MergeOutcome.merged);
      expect(gh.mergeBody, {'merge_method': 'merge', 'sha': 'abc'});
    });

    test('그 사이 새 커밋이 올라왔으면 changed', () async {
      gh.mergeSha = 'def';
      expect((await make().merge(folder, passed)).outcome, MergeOutcome.changed);
    });

    test('GitHub 가 막으면 blocked 이고 GitHub 의 이유를 담는다', () async {
      gh.mergeStatus = 405;
      final r = await make().merge(folder, passed);
      expect(r.outcome, MergeOutcome.blocked);
      expect(r.message, contains('approving review'));
    });

    test('CI 가 통과하지 않은 PR 은 GitHub 에 묻지 않는다', () async {
      const running = PullCi(number: 7, title: 't', head: 'h', base: 'b', url: 'u', state: CiState.running, headSha: 'abc');
      expect((await make().merge(folder, running)).outcome, MergeOutcome.blocked);
      expect(gh.mergeBody, isNull);
    });

    test('401 이면 noAccess 이고 토큰을 지운다', () async {
      tokens = MemoryTokenStore('gho_old');
      expect((await make().merge(folder, passed)).outcome, MergeOutcome.noAccess);
      expect(await tokens.read(), isNull);
    });

    test('GitHub 저장소가 아니면 noAccess', () async {
      final other = Directory('${root.path}${Platform.pathSeparator}other')..createSync();
      git(other.path, ['init', '-q']);
      File('${other.path}${Platform.pathSeparator}a').writeAsStringSync('1');
      git(other.path, ['add', '.']);
      git(other.path, ['commit', '-qm', '1']);
      git(other.path, ['remote', 'add', 'origin', 'https://gitlab.com/o/r']);
      expect((await make().merge(other.path, passed)).outcome, MergeOutcome.noAccess);
    });

    test('연결이 끊기면 합쳐졌는지 모른다(unknown)', () async {
      final ci = make();
      await gh.server.close(force: true);
      expect((await ci.merge(folder, passed)).outcome, MergeOutcome.unknown);
      await gh.start();
    });

    test('GitHub 가 5xx 로 답하면 합쳐졌는지 모른다(unknown)', () async {
      gh.mergeStatus = 502;
      expect((await make().merge(folder, passed)).outcome, MergeOutcome.unknown);
    });

    test('403 은 다시 연동하라는 대신 GitHub 의 이유와 함께 blocked', () async {
      gh.mergeStatus = 403;
      final r = await make().merge(folder, passed);
      expect(r.outcome, MergeOutcome.blocked);
      expect(r.message, isNotNull);
      expect(await tokens.read(), 'gho_secret123');
    });

    test('본 커밋(headSha)을 모르면 GitHub 에 묻지 않고 blocked', () async {
      const noSha = PullCi(number: 7, title: 't', head: 'h', base: 'b', url: 'u', state: CiState.passed);
      expect((await make().merge(folder, noSha)).outcome, MergeOutcome.blocked);
      expect(gh.mergeBody, isNull);
    });
  });

  test('PR 에 CI 를 돌린 커밋(headSha)을 채운다', () async {
    tokens = MemoryTokenStore('gho_secret123');
    gh.pulls = [pull(7, 'abc')];
    final p = (await make().pullRequests(repo(root, 'https://github.com/o/r')) as CiPulls).pulls.single;
    expect(p.headSha, 'abc');
  });

  test('단계가 모두 건너뜀이면 통과가 아니라 CI 없음', () async {
    tokens = MemoryTokenStore('gho_secret123');
    gh.pulls = [pull(7, 'sk')];
    gh.checks['sk'] = [
      run('analyze', 'skipped', '2026-11-30T00:00:00Z', '2026-11-30T00:00:01Z'),
      run('test', 'skipped', '2026-11-30T00:00:00Z', '2026-11-30T00:00:01Z'),
    ];
    final p = (await make().pullRequests(repo(root, 'https://github.com/o/r')) as CiPulls).pulls.single;
    expect(p.state, CiState.none);
  });

  group('failedJobLogs', () {
    const failedJob = CiJob(id: 11, name: 'test', state: CiState.failed, url: 'u');
    const failedPull = PullCi(number: 7, title: 'PR 7', head: 'feat/x', base: 'dev', url: 'u', state: CiState.failed, jobs: [
      CiJob(id: 10, name: 'analyze', state: CiState.passed, url: 'u'),
      failedJob,
    ]);
    late String folder;
    setUp(() {
      tokens = MemoryTokenStore('gho_secret123');
      folder = repo(root, 'https://github.com/o/r.git');
    });

    test('PR 단계에 check run 번호를 채운다', () async {
      gh.pulls = [pull(7, 'abc')];
      gh.checks['abc'] = [run('test', 'failure', '2026-11-30T00:00:00Z', '2026-11-30T00:01:00Z', id: 11)];
      final r = await make().pullRequests(folder) as CiPulls;
      expect(r.pulls.single.jobs.single.id, 11);
    });

    test('실패한 단계의 오류 표시와 로그를 읽고, 통과한 단계는 읽지 않는다', () async {
      gh.annotations[11] = [
        {'path': 'lib/a.dart', 'start_line': 42, 'annotation_level': 'failure', 'message': 'Expected 1'},
        {'path': 'lib/b.dart', 'start_line': 3, 'annotation_level': 'warning', 'message': 'unused'},
      ];
      gh.logs[11] = '2026-11-30T00:00:01.1234567Z FAIL a\n2026-11-30T00:00:02.0000000Z ##[error]Process completed with exit code 1.\n';
      gh.logs[10] = 'should not be read';
      final logs = await make().failedJobLogs(folder, failedPull);
      expect(logs.map((l) => l.job.name), ['test']);
      expect(logs.single.annotations.map((a) => '${a.path}:${a.line} ${a.message}'), ['lib/a.dart:42 Expected 1']);
      expect(logs.single.lines, ['FAIL a', '##[error]Process completed with exit code 1.']);
    });

    test('리다이렉트 뒤 로그 파일 요청에는 토큰을 보내지 않는다', () async {
      gh.logs[11] = 'x';
      await make().failedJobLogs(folder, failedPull);
      expect(gh.blobAuth, isNull);
    });

    test('마지막 ##[error] 에서 끝나는 50줄만, 한 줄은 300자에서 자른다', () async {
      gh.logs[11] = [
        for (var i = 1; i <= 80; i++) 'line $i',
        '##[error]boom',
        'Post job cleanup.',
        'x' * 400,
      ].join('\n');
      final lines = (await make().failedJobLogs(folder, failedPull)).single.lines!;
      expect(lines, hasLength(50));
      expect(lines.first, 'line 32');
      expect(lines.last, '##[error]boom');
      gh.logs[11] = 'y' * 400;
      final one = (await make().failedJobLogs(folder, failedPull)).single.lines!.single;
      expect(one, '${'y' * 300}…');
    });

    test('UTF-8 이 아닌 바이트가 섞여도 로그를 읽는다', () async {
      gh.logs[11] = [...utf8.encode('ok '), 0xff, ...utf8.encode('\n##[error]boom')];
      expect((await make().failedJobLogs(folder, failedPull)).single.lines, ['ok \uFFFD', '##[error]boom']);
    });

    test('모든 실패에 붙는 .github 의 종료 코드 표시는 파일 근거로 넣지 않는다', () async {
      gh.annotations[11] = [
        {'path': '.github', 'start_line': 1, 'annotation_level': 'failure', 'message': 'Process completed with exit code 1.'},
        {'path': 'lib/a.dart', 'start_line': 2, 'annotation_level': 'failure', 'message': 'm'},
      ];
      expect((await make().failedJobLogs(folder, failedPull)).single.annotations.map((a) => a.path), ['lib/a.dart']);
    });

    test('로그가 없으면(Actions 가 아닌 CI) lines 는 null 이고 오류 표시는 그대로', () async {
      gh.annotations[11] = [
        {'path': 'a.py', 'start_line': 1, 'annotation_level': 'failure', 'message': 'm'},
      ];
      final log = (await make().failedJobLogs(folder, failedPull)).single;
      expect(log.lines, isNull);
      expect(log.annotations, hasLength(1));
    });

    test('연결이 끊기면 던지지 않고 빈 칸으로 준다', () async {
      final ci = make();
      await gh.server.close(force: true);
      final log = (await ci.failedJobLogs(folder, failedPull)).single;
      expect(log.lines, isNull);
      expect(log.annotations, isEmpty);
    });

    test('로그인하지 않았거나 GitHub 가 아니면 빈 칸으로 준다', () async {
      tokens = MemoryTokenStore();
      expect((await make().failedJobLogs(folder, failedPull)).single.lines, isNull);
    });
  });
}
