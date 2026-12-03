import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:popoling_core/contracts.dart';

import '../git/git_adapter.dart';
import 'token_store.dart';

/// 포폴링 OAuth 앱의 Client ID(공개값). 팀이 GitHub 에 OAuth 앱(Device Flow 켬)을 등록하면 채운다.
/// 비어 있으면 로그인 버튼 대신 "GitHub 연결은 준비 중이에요"를 보인다.
const githubClientId = 'Ov23lifW8STTvRPXGZAr';

/// `https://github.com/o/r(.git)`, `git@github.com:o/r(.git)`, `ssh://git@github.com/o/r(.git)` 만 GitHub 로 본다.
({String owner, String repo})? parseGitHubRepo(String url) {
  final m = RegExp(r'^(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+?)(?:\.git)?/?$')
      .firstMatch(url.trim());
  return m == null ? null : (owner: m[1]!, repo: m[2]!);
}

/// [GitHubCi] 진짜 구현. GitHub REST 를 `dart:io HttpClient` 로 부른다.
class RunnerGitHubCi implements GitHubCi {
  RunnerGitHubCi({
    required this.git,
    required this.tokens,
    this.clientId = githubClientId,
    Uri? apiBase,
    Uri? webBase,
  })  : _api = apiBase ?? Uri.parse('https://api.github.com'),
        _web = webBase ?? Uri.parse('https://github.com');

  final GitAdapter git;
  final TokenStore tokens;

  /// OAuth 앱 Client ID. 비어 있으면 로그인할 수 없다.
  final String clientId;
  final Uri _api;
  final Uri _web;
  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  Completer<void>? _cancel;

  static const _timeout = Duration(seconds: 10);

  @override
  bool get canLogin => clientId.isNotEmpty;

  @override
  Future<String?> account() async {
    final token = await _token();
    if (token == null) return null;
    try {
      final r = await _get('/user', token);
      if (r.status == 401) await tokens.delete();
      return r.status == 200 ? (r.body as Map)['login'] as String? : null;
    } on Object {
      return null; // 연결 실패·형식이 다른 응답·저장소 오류
    }
  }

  /// 저장한 토큰. 보안 저장소를 읽지 못하면(키체인 잠김 등) 로그인 안 한 것으로 본다.
  Future<String?> _token() async {
    try {
      return await tokens.read();
    } on Object {
      return null;
    }
  }

  @override
  Future<DeviceLogin> startLogin() async {
    try {
      final r = await _post('/login/device/code', {'client_id': clientId, 'scope': 'repo'});
      final b = r.body;
      if (r.status != 200 || b is! Map || b['error'] != null) {
        throw GitHubLoginFailed(LoginFailure.rejected, code: _errorName(b) ?? 'HTTP ${r.status}');
      }
      return DeviceLogin(
        userCode: b['user_code'] as String,
        verificationUri: b['verification_uri'] as String,
        expiresAt: DateTime.now().add(Duration(seconds: (b['expires_in'] as num).toInt())),
        interval: Duration(seconds: (b['interval'] as num?)?.toInt() ?? 5),
        deviceCode: b['device_code'] as String,
      );
    } on GitHubLoginFailed {
      rethrow;
    } on _Offline {
      throw const GitHubLoginFailed(LoginFailure.offline);
    } on Object {
      throw const GitHubLoginFailed(LoginFailure.rejected, code: '응답 형식이 달라요');
    }
  }

  @override
  Future<String> finishLogin(DeviceLogin login) async {
    final cancel = _cancel = Completer<void>();
    var interval = login.interval;
    try {
      while (true) {
        if (cancel.isCompleted) throw const GitHubLoginFailed(LoginFailure.cancelled);
        if (DateTime.now().isAfter(login.expiresAt)) throw const GitHubLoginFailed(LoginFailure.expired);
        final Map b;
        try {
          b = (await _post('/login/oauth/access_token', {
            'client_id': clientId,
            'device_code': login.deviceCode,
            'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
          }))
              .body as Map;
        } on _Offline {
          throw const GitHubLoginFailed(LoginFailure.offline);
        }
        if (cancel.isCompleted) throw const GitHubLoginFailed(LoginFailure.cancelled);
        final token = b['access_token'] as String?;
        if (token != null) {
          await tokens.write(token);
          final name = await account();
          if (name == null) {
            await tokens.delete();
            throw const GitHubLoginFailed(LoginFailure.offline);
          }
          return name;
        }
        switch (b['error']) {
          case 'authorization_pending':
            break;
          case 'slow_down':
            interval += const Duration(seconds: 5);
          case 'access_denied':
            throw const GitHubLoginFailed(LoginFailure.denied);
          case 'expired_token':
            throw const GitHubLoginFailed(LoginFailure.expired);
          default:
            throw GitHubLoginFailed(LoginFailure.rejected, code: _errorName(b) ?? '알 수 없는 응답');
        }
        await Future.any([Future<void>.delayed(interval), cancel.future]);
      }
    } on GitHubLoginFailed {
      rethrow;
    } on Object {
      // 형식이 다른 응답(5xx HTML 등)이나 토큰 저장 실패. 반쯤 저장된 토큰은 지운다
      await tokens.delete().catchError((_) {});
      throw const GitHubLoginFailed(LoginFailure.offline);
    } finally {
      if (identical(_cancel, cancel)) _cancel = null;
    }
  }

  /// GitHub 오류 응답의 `error` 이름. 짧은 영문 식별자만 받는다(비밀값이 섞이지 않게).
  static String? _errorName(Object? body) {
    final e = body is Map ? body['error'] : null;
    return e is String && RegExp(r'^[a-z_]{1,64}$').hasMatch(e) ? e : null;
  }

  @override
  void cancelLogin() {
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete();
  }

  /// 이 컴퓨터의 토큰을 지우고, GitHub 에도 그 토큰을 폐기해 달라고 요청한다.
  /// 폐기 요청(`POST /credentials/revoke`)은 앱 비밀 키 없이 토큰만으로 부를 수 있다. 로그인 없이 부르고 토큰을 보내는 건 폐기할 그 토큰뿐이다.
  /// 오프라인이어도 로컬 토큰은 지운다. 이때는 GitHub 설정의 승인된 앱에 남을 수 있다.
  @override
  Future<void> logout() async {
    final token = await _token();
    try {
      if (token != null) {
        await _send('POST', _api.resolve('/credentials/revoke'), {'Accept': 'application/vnd.github+json'}, null, {
          'credentials': [token],
        });
      }
    } on Object {
      // 연결 실패여도 이 컴퓨터에서는 해제한다
    } finally {
      await tokens.delete();
    }
  }

  @override
  Future<CiReport> pullRequests(String folder) async {
    final url = await git.remoteUrl(folder);
    final repo = url == null ? null : parseGitHubRepo(url);
    if (repo == null) return const CiUnavailable(CiUnavailableReason.notGitHub);
    final token = await _token();
    if (token == null) return const CiUnavailable(CiUnavailableReason.loggedOut);
    try {
      final base = '/repos/${repo.owner}/${repo.repo}';
      final r = await _get('$base/pulls?state=open&sort=updated&direction=desc&per_page=10', token);
      if (r.status != 200) return await _denied(r);
      final pulls = <PullCi>[];
      for (final p in (r.body as List).cast<Map>()) {
        final head = p['head'] as Map;
        final c = await _get('$base/commits/${head['sha']}/check-runs?per_page=100', token);
        if (c.status != 200) return await _denied(c);
        final runs = ((c.body as Map)['check_runs'] as List).cast<Map>();
        final jobs = [for (final run in runs) _job(run)];
        // 모두 건너뛴 CI 는 아무것도 확인하지 않았으니 통과로 보지 않는다(합치기 버튼이 걸려 있어서)
        final allSkipped = runs.isNotEmpty && runs.every((r) => r['status'] == 'completed' && const {'skipped', 'neutral'}.contains(r['conclusion']));
        final state = allSkipped ? CiState.none : ciStateOf(jobs);
        pulls.add(PullCi(
          number: (p['number'] as num).toInt(),
          title: p['title'] as String? ?? '',
          head: head['ref'] as String? ?? '',
          base: (p['base'] as Map)['ref'] as String? ?? '',
          url: p['html_url'] as String? ?? '',
          headSha: head['sha'] as String? ?? '',
          state: state,
          duration: state == CiState.running ? null : _span(runs),
          jobs: jobs,
        ));
      }
      return CiPulls(pulls);
    } on _Offline {
      return const CiUnavailable(CiUnavailableReason.offline);
    } on Object {
      // 응답 형식이 예상과 다르다. 토큰이 섞일 수 있는 원문은 남기지 않는다
      return const CiUnavailable(CiUnavailableReason.offline);
    }
  }

  @override
  Future<MergeResult> merge(String folder, PullCi pull) async {
    if (pull.state != CiState.passed) return const MergeResult(MergeOutcome.blocked, message: 'CI가 통과한 PR만 합칠 수 있어요');
    // 본 커밋을 모르면 그 사이 올라온 확인 안 된 커밋까지 합칠 수 있어 묻지 않는다
    if (pull.headSha.isEmpty) return const MergeResult(MergeOutcome.blocked, message: '확인한 커밋을 몰라 합칠 수 없어요. 새로고침해 주세요');
    final url = await git.remoteUrl(folder);
    final repo = url == null ? null : parseGitHubRepo(url);
    final token = await _token();
    if (repo == null || token == null) return const MergeResult(MergeOutcome.noAccess);
    try {
      // sha 를 함께 보내, 화면에서 본 뒤 새 커밋이 올라왔으면 GitHub 가 409 로 거절하게 한다
      final r = await _put('/repos/${repo.owner}/${repo.repo}/pulls/${pull.number}/merge', token,
          {'merge_method': 'merge', 'sha': pull.headSha});
      if (r.status == 200) return const MergeResult(MergeOutcome.merged);
      if (r.status == 409) return const MergeResult(MergeOutcome.changed);
      if (r.rateLimited) return const MergeResult(MergeOutcome.blocked, message: 'GitHub 요청 한도를 넘었어요. 잠시 뒤 다시 해 주세요');
      if (r.status == 401) {
        await tokens.delete().catchError((_) {});
        return const MergeResult(MergeOutcome.noAccess);
      }
      if (r.status == 404) return const MergeResult(MergeOutcome.noAccess);
      // 5xx 는 GitHub 가 이미 합쳤을 수도 있다
      if (r.status >= 500) return const MergeResult(MergeOutcome.unknown);
      // 403 은 조직의 외부 앱 제한·읽기 권한·추가 요청 한도 등이라 다시 연동해도 안 풀린다. GitHub 의 이유를 보여 준다
      return MergeResult(MergeOutcome.blocked, message: _githubMessage(r.body) ?? 'HTTP ${r.status}');
    } on Object {
      // 요청을 보낸 뒤 끊겼으면 GitHub 가 이미 합쳤을 수 있어 실패라고 하지 않는다
      return const MergeResult(MergeOutcome.unknown);
    }
  }

  @override
  Future<List<CiJobLog>> failedJobLogs(String folder, PullCi pull) async {
    final failed = pull.jobs.where((j) => j.state == CiState.failed).take(5).toList();
    final url = await git.remoteUrl(folder);
    final repo = url == null ? null : parseGitHubRepo(url);
    final token = await _token();
    if (repo == null || token == null) return [for (final j in failed) CiJobLog(job: j)];
    final base = '/repos/${repo.owner}/${repo.repo}';
    return Future.wait([
      for (final j in failed)
        if (j.id == null)
          Future.value(CiJobLog(job: j))
        else
          (_annotations('$base/check-runs/${j.id}/annotations?per_page=50', token), _jobLines('$base/actions/jobs/${j.id}/logs', token))
              .wait
              .then((r) => CiJobLog(job: j, annotations: r.$1, lines: r.$2)),
    ]);
  }

  /// 실패(`failure`) 오류 표시만 10개까지. 읽지 못하면 빈 목록.
  /// 모든 실패 단계에 붙는 `.github` 의 "exit code N" 표시는 고칠 파일이 아니라 뺀다.
  Future<List<CiAnnotation>> _annotations(String path, String token) async {
    try {
      final r = await _get(path, token);
      if (r.status != 200) return const [];
      return [
        for (final a in (r.body as List).cast<Map>().where((a) => a['annotation_level'] == 'failure' && a['path'] != '.github').take(10))
          CiAnnotation(path: a['path'] as String? ?? '', line: (a['start_line'] as num?)?.toInt(), message: _clip(a['message'] as String? ?? '')),
      ];
    } on Object {
      return const [];
    }
  }

  /// job 로그에서 마지막 `##[error]` 줄(없으면 끝)까지 50줄. GitHub Actions 가 아니거나 읽지 못하면 null.
  /// 로그는 수십 MB 일 수 있어 한 번에 받지 않고 줄 단위로 읽으며 50줄만 남긴다.
  Future<List<String>?> _jobLines(String path, String token) async {
    try {
      // 로그는 다른 호스트(저장소 파일 주소)로 넘겨 준다. 그 주소에는 토큰을 보내지 않으려고 직접 따라간다
      final first = await _open(_api.resolve(path), token);
      final location = first.headers.value('location');
      unawaited(first.drain<void>().catchError((_) {}));
      if (first.statusCode != 302 || location == null) return null;
      final r = await _open(Uri.parse(location), null);
      if (r.statusCode != 200) {
        unawaited(r.drain<void>().catchError((_) {}));
        return null;
      }
      final stamp = RegExp(r'^﻿?\d{4}-\d\d-\d\dT[\d:.]+Z ?');
      final keep = ListQueue<String>();
      List<String>? atError;
      // 시간 제한은 줄마다 건다(느려도 계속 오면 읽는다). 넘으면 await for 가 연결을 끊는다
      await for (final l in r.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).timeout(_timeout)) {
        final line = _clip(l.replaceFirst(stamp, ''));
        keep.add(line);
        if (keep.length > 50) keep.removeFirst();
        if (line.contains('##[error]')) atError = keep.toList();
      }
      return atError ?? keep.toList();
    } on Object {
      return null;
    }
  }

  static String _clip(String line) => line.length > 300 ? '${line.substring(0, 300)}…' : line;

  /// 리다이렉트를 따라가지 않는 GET. [token] 이 null 이면 Authorization 을 붙이지 않는다. 본문은 부르는 쪽이 읽는다.
  Future<HttpClientResponse> _open(Uri uri, String? token) async {
    final q = await _http.getUrl(uri).timeout(_timeout);
    q.followRedirects = false;
    q.headers.set('User-Agent', 'popoling');
    if (token != null) q.headers.set('Authorization', 'Bearer $token');
    return q.close().timeout(_timeout);
  }

  /// GitHub 오류 응답의 `message`(예: 필요한 승인 수). 길면 자른다.
  static String? _githubMessage(Object? body) {
    final m = body is Map ? body['message'] : null;
    if (m is! String || m.isEmpty) return null;
    return m.length > 200 ? '${m.substring(0, 200)}…' : m;
  }

  Future<CiReport> _denied(({int status, Object? body, bool rateLimited}) r) async {
    final status = r.status;
    if (r.rateLimited) return const CiUnavailable(CiUnavailableReason.rateLimited);
    if (status == 401) await tokens.delete();
    return CiUnavailable(status == 401 || status == 403 || status == 404 ? CiUnavailableReason.noAccess : CiUnavailableReason.offline);
  }

  static CiJob _job(Map run) {
    final done = run['status'] == 'completed';
    final state = !done
        ? CiState.running
        : const {'success', 'neutral', 'skipped'}.contains(run['conclusion'])
            ? CiState.passed
            : CiState.failed;
    final start = DateTime.tryParse(run['started_at'] as String? ?? '');
    final end = DateTime.tryParse(run['completed_at'] as String? ?? '');
    return CiJob(
      id: (run['id'] as num?)?.toInt(),
      name: run['name'] as String? ?? '',
      state: state,
      duration: done && start != null && end != null ? end.difference(start) : null,
      url: run['html_url'] as String? ?? '',
    );
  }

  /// 가장 이른 시작부터 가장 늦은 끝까지.
  static Duration? _span(List<Map> runs) {
    final starts = runs.map((r) => DateTime.tryParse(r['started_at'] as String? ?? '')).nonNulls;
    final ends = runs.map((r) => DateTime.tryParse(r['completed_at'] as String? ?? '')).nonNulls;
    if (starts.isEmpty || ends.isEmpty) return null;
    return ends.reduce((a, b) => a.isAfter(b) ? a : b).difference(starts.reduce((a, b) => a.isBefore(b) ? a : b));
  }

  Future<({int status, Object? body, bool rateLimited})> _get(String path, String token) =>
      _send('GET', _api.resolve(path), {'Authorization': 'Bearer $token', 'Accept': 'application/vnd.github+json'});

  Future<({int status, Object? body, bool rateLimited})> _post(String path, Map<String, String> form) =>
      _send('POST', _web.resolve(path), {'Accept': 'application/json'}, form);

  Future<({int status, Object? body, bool rateLimited})> _put(String path, String token, Map<String, Object?> json) => _send(
      'PUT', _api.resolve(path), {'Authorization': 'Bearer $token', 'Accept': 'application/vnd.github+json'}, null, json);

  Future<({int status, Object? body, bool rateLimited})> _send(String method, Uri uri, Map<String, String> headers,
      [Map<String, String>? form, Map<String, Object?>? json]) async {
    try {
      final q = await _http.openUrl(method, uri).timeout(_timeout);
      q.headers.set('User-Agent', 'popoling');
      headers.forEach(q.headers.set);
      if (form != null) {
        q.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
        q.write(Uri(queryParameters: form).query);
      }
      if (json != null) {
        q.headers.contentType = ContentType.json;
        q.write(jsonEncode(json));
      }
      final r = await q.close().timeout(_timeout);
      final text = await r.transform(utf8.decoder).join().timeout(_timeout);
      Object? body;
      try {
        body = text.isEmpty ? null : jsonDecode(text);
      } on FormatException {
        body = null;
      }
      // 요청 한도 초과는 403·429 에 남은 횟수 0 으로 온다
      final limited = (r.statusCode == 403 || r.statusCode == 429) && r.headers.value('x-ratelimit-remaining') == '0';
      return (status: r.statusCode, body: body, rateLimited: limited);
    } on SocketException {
      throw const _Offline();
    } on HandshakeException {
      throw const _Offline();
    } on TimeoutException {
      throw const _Offline();
    } on HttpException {
      throw const _Offline();
    }
  }
}

/// 연결 실패(인터넷 끊김·시간 초과). 밖으로 내보내지 않는다.
class _Offline implements Exception {
  const _Offline();
}
