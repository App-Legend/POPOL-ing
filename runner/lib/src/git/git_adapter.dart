import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:popoling_core/contracts.dart';

/// 프로젝트 폴더의 Git 상태.
class GitStatus {
  const GitStatus({required this.branch, required this.changed, this.upstream, this.ahead = 0, this.behind = 0, this.files = const []});

  /// 지금 브랜치. 브랜치가 아니면(detached HEAD) null.
  final String? branch;

  /// 커밋하지 않은 변경 파일 수. 새로 만든 파일도 센다.
  final int changed;

  /// 그 파일들의 경로(저장소 루트 기준, 최대 [maxFiles]개). 화면에 이름을 보여 준다.
  final List<String> files;

  /// [files] 에 담는 최대 개수. 변경이 아주 많아도 화면·메모리가 불어나지 않게.
  static const maxFiles = 50;

  /// 비교하는 원격 브랜치(예: `origin/dev`). 없으면 null 이고 [ahead]·[behind] 는 뜻이 없다.
  final String? upstream;
  final int ahead;

  /// 원격보다 뒤처진 커밋 수. 마지막으로 원격을 확인한 때 기준.
  final int behind;
}

/// 원격에는 있고 내 컴퓨터에는 아직 없는(받을) 커밋 하나.
class IncomingCommit {
  const IncomingCommit({required this.author, required this.subject});

  final String author;
  final String subject;
}

/// 브랜치 흐름 그래프의 커밋 하나(FR-20).
class GraphCommit {
  const GraphCommit({required this.id, required this.parents, required this.time, required this.subject});

  final String id;

  /// 첫 부모가 맨 앞.
  final List<String> parents;
  final DateTime time;
  final String subject;
}

/// 브랜치 흐름 그래프에 그릴 브랜치와 커밋.
class BranchHistory {
  const BranchHistory({required this.branches, required this.commits, this.current, this.lastCommits = const {}, this.defaultBranch});

  /// `main`·`dev` 먼저, 나머지는 최근 커밋 순으로 이름 최대 [GitAdapter.maxBranches]개(지금 브랜치는 늘 든다).
  /// 로컬과 `origin/` 의 끝이 다르면 같은 이름으로 둘 다 든다. 이 중 어느 것을 그래프 줄로 그리고 어느 것을 `이외 브랜치` 목록으로 보낼지는 화면이 정한다.
  final List<({String name, String tip})> branches;

  /// 브랜치 이름 → 그 브랜치의 마지막 커밋 시각(로컬과 `origin/` 중 더 최근). `이외 브랜치` 목록을 최신순으로 보이는 데 쓴다.
  final Map<String, DateTime> lastCommits;

  /// 오래된 것 먼저. 부모가 자식보다 앞에 온다.
  final List<GraphCommit> commits;

  /// 지금 브랜치. detached HEAD 면 null.
  final String? current;

  /// 저장소의 기본 브랜치(`origin/HEAD` 가 가리키는 이름). 알 수 없으면 null.
  final String? defaultBranch;
}

/// git 명령을 불러 상태를 읽고, 안전할 때만 최신 코드를 받는다(FR-19). 예외를 던지지 않는다.
///
/// - 커밋하지 않은 변경이나 로컬 커밋을 덮어쓰지 않는다. stash·reset·병합 커밋은 만들지 않는다.
/// - 로그인을 묻는 창을 띄우지 않고, 저장소에 든 Git 훅을 실행하지 않는다.
/// - 저장소 자신의 설정(`.git/config`)에 명령을 실행하는 값이 있으면 그 명령이 돌 수 있는 일은 하지 않는다. 남에게 받은 폴더일 수 있다.
/// - 폴더를 추적하지 않는 상위 저장소(홈 폴더 dotfiles 등)는 이 프로젝트의 저장소로 보지 않는다.
/// - git 의 오류 글은 주소에 든 토큰이 섞일 수 있어 화면에 옮기지 않는다.
class GitAdapter {
  GitAdapter({this.environment = _noEnvironment, this.timeout = const Duration(seconds: 30), this.fetchTimeout = const Duration(minutes: 5)});

  /// git 에 더 줄 환경 변수(PATH).
  final Future<Map<String, String>> Function() environment;

  /// git 명령 하나를 기다리는 시간. 파일을 바꾸는 병합에는 쓰지 않는다.
  /// [pull] 은 fetch 도 이만큼만 기다리고, fetch 는 끊지 않고 둔다.
  final Duration timeout;

  /// fetch 를 끊는 시간. 일찍 끊으면 큰 변경을 매번 처음부터 다시 받는다.
  final Duration fetchTimeout;

  Future<Map<String, String>>? _env;

  /// 같은 저장소의 pull 은 차례로 한다.
  final _queue = <String, Future<void>>{};

  /// 저장소마다 하고 있는 fetch. 겹치면 서로 잠금에 걸리니 하나만 한다.
  final _fetches = <String, ({String remote, Future<bool> done})>{};

  static Future<Map<String, String>> _noEnvironment() async => const {};

  /// 원격(origin) 주소. 원격이 없거나 저장소가 아니면 null. 저장소는 바꾸지 않는다.
  Future<String?> remoteUrl(String folder) async {
    try {
      if (!await _isProjectRepository(folder)) return null;
      final out = (await _git(folder, ['remote', 'get-url', 'origin']))?.trim();
      return out == null || out.isEmpty ? null : out;
    } on Object {
      return null;
    }
  }

  /// Git 이 없거나 저장소가 아니면 null.
  Future<GitStatus?> status(String folder) async {
    try {
      if (!await _isProjectRepository(folder) || await _hasLocalConfig(folder, _readCommands)) return null;
      final out = await _git(folder, [
        'status', '--porcelain=v2', '--branch', '--untracked-files=all',
        '--ignore-submodules=dirty', // 하위 저장소 안에서 status 를 돌리면 그쪽 설정의 명령이 돈다
      ]);
      return out == null ? null : _parseStatus(out);
    } on Object {
      return null;
    }
  }

  /// 받을 커밋(원격에는 있고 내게 없는 것, 최신 순 최대 [max]개). 원격 브랜치가 없거나 읽지 못하면 빈 목록. 예외를 던지지 않는다.
  Future<List<IncomingCommit>> incoming(String folder, {int max = 30}) async {
    try {
      if (!await _isProjectRepository(folder) || await _hasLocalConfig(folder, _readCommands)) return const [];
      final out = await _git(folder, ['log', '--max-count=$max', '-z', '--format=%an%x1f%s', 'HEAD..@{upstream}', '--']);
      if (out == null) return const [];
      return [
        for (final entry in out.split('\x00'))
          if (entry.trim().split('\x1f') case [final author, ...final subject] when subject.isNotEmpty)
            IncomingCommit(author: author, subject: subject.join('\x1f')),
      ];
    } on Object {
      return const [];
    }
  }

  /// 받을 커밋들이 바꾸는 파일 경로(저장소 루트 기준). 내 변경 파일([GitStatus.files], 같은 기준)과 겹치는지 알리는 데 쓴다.
  /// 원격 브랜치가 없거나 읽지 못하면 빈 집합.
  Future<Set<String>> incomingFiles(String folder) async {
    try {
      if (!await _isProjectRepository(folder) || await _hasLocalConfig(folder, _readCommands)) return const {};
      final out = await _git(folder, ['diff', '--name-only', '-z', 'HEAD...@{upstream}', '--']);
      return out == null ? const {} : {for (final f in out.split('\x00')) if (f.isNotEmpty) f};
    } on Object {
      return const {};
    }
  }

  /// 원격을 마지막으로 확인한(fetch 한) 시각. 한 번도 안 했거나 읽지 못하면 null.
  Future<DateTime?> fetchedAt(String folder) async {
    try {
      if (!await _isProjectRepository(folder) || await _hasLocalConfig(folder, _readCommands)) return null;
      final path = (await _git(folder, ['rev-parse', '--git-path', 'FETCH_HEAD']))?.trim();
      if (path == null || path.isEmpty) return null;
      final file = File(Uri.directory(folder).resolve(path.replaceAll('\\', '/')).toFilePath());
      return await file.exists() ? await file.lastModified() : null;
    } on Object {
      return null;
    }
  }

  /// `origin/HEAD` 가 가리키는 기본 브랜치 이름. 원격이 없거나 정해지지 않았으면 null.
  Future<String?> _defaultBranch(String folder) async {
    final ref = (await _git(folder, ['symbolic-ref', '-q', '--short', 'refs/remotes/origin/HEAD']))?.trim();
    return ref != null && ref.startsWith('origin/') && ref.length > 7 ? ref.substring(7) : null;
  }

  /// 읽는 브랜치 이름의 최대 개수. 그래프에는 이 중 일부만 줄로 그리고 나머지는 `이외 브랜치` 목록에 둔다.
  static const maxBranches = 20;

  /// 읽는 커밋의 최대 개수. 이보다 큰 저장소는 가장 오래된 쪽이 빠진다(그래프가 끝없이 길어지지 않게).
  static const maxCommits = 1000;

  /// 첫 커밋부터(개발 기간이 보이게), 브랜치 최대 [maxBranches]개, 가장 최근 커밋 [maxCommits]개까지. 저장소가 아니거나 읽지 못하면 null.
  Future<BranchHistory?> history(String folder) async {
    try {
      if (!await _isProjectRepository(folder) || await _hasLocalConfig(folder, _readCommands)) return null;
      final refs = await _git(folder, [
        'for-each-ref', '--format=%(refname)%00%(objectname)%00%(committerdate:unix)', 'refs/heads', 'refs/remotes/origin',
      ]);
      if (refs == null) return null;
      // 같은 이름의 로컬·origin/ 끝이 다르면 둘 다 둔다. 올리지 않은 커밋과 받지 않은 커밋이 모두 보이게.
      final tips = <String, Set<String>>{}, times = <String, int>{};
      for (final line in const LineSplitter().convert(refs)) {
        final f = line.split('\x00');
        if (f.length != 3) continue;
        final name = f[0].startsWith('refs/heads/') ? f[0].substring('refs/heads/'.length) : f[0].substring('refs/remotes/origin/'.length);
        if (name == 'HEAD') continue;
        (tips[name] ??= {}).add(f[1]);
        final time = int.tryParse(f[2]) ?? 0;
        if (time > (times[name] ?? -1)) times[name] = time;
      }
      // 기본 브랜치(모르면 main·master)가 먼저, 그다음 통합 브랜치로 흔한 이름(dev 등), 나머지는 최근 순
      final defaultBranch = await _defaultBranch(folder);
      bool isDefault(String n) => defaultBranch == null ? n == 'main' || n == 'master' : n == defaultBranch;
      int rank(String n) => isDefault(n) ? 0 : const {'dev', 'develop', 'development'}.contains(n) ? 1 : 2;
      final names = tips.keys.toList()
        ..sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : times[b]! - times[a]!);
      final current = (await _git(folder, ['symbolic-ref', '-q', '--short', 'HEAD']))?.trim();
      final picked = names.take(maxBranches).toList();
      // 지금 브랜치는 오래됐어도 빠지지 않게, 꼴찌 자리를 내준다
      if (current != null && current.isNotEmpty && tips.containsKey(current) && !picked.contains(current)) picked[picked.length - 1] = current;
      final branches = [
        for (final n in picked)
          for (final tip in tips[n]!) (name: n, tip: tip),
      ];
      final lastCommits = {for (final n in picked) n: DateTime.fromMillisecondsSinceEpoch(times[n]! * 1000)};
      if (branches.isEmpty) return BranchHistory(branches: const [], commits: const [], current: current, defaultBranch: defaultBranch);
      final log = await _git(folder, [
        'log', '--date-order', '--reverse', '--max-count=$maxCommits', '-z',
        '--format=%H%x1f%P%x1f%ct%x1f%s', for (final b in branches) b.tip, '--',
      ]);
      if (log == null) return null;
      final commits = <GraphCommit>[];
      for (final entry in log.split('\x00')) {
        final f = entry.trim().split('\x1f');
        if (f.length != 4) continue;
        commits.add(GraphCommit(
          id: f[0],
          parents: f[1].isEmpty ? const [] : f[1].split(' '),
          time: DateTime.fromMillisecondsSinceEpoch((int.tryParse(f[2]) ?? 0) * 1000),
          subject: f[3],
        ));
      }
      return BranchHistory(branches: branches, commits: commits, current: current?.isEmpty ?? true ? null : current, lastCommits: lastCommits, defaultBranch: defaultBranch);
    } on Object {
      return null;
    }
  }

  /// [folder] 기준 상대 경로 [path] 파일을 마지막으로 바꾼 커밋. 저장소가 아니거나 커밋된 적 없으면 null.
  /// [path] 가 폴더 안인지는 부르는 쪽이 확인한다.
  Future<FileCommit?> lastCommit(String folder, String path) async {
    try {
      if (!await _isProjectRepository(folder) || await _hasLocalConfig(folder, _readCommands)) return null;
      // :(literal) 은 경로의 * 같은 글자를 패턴으로 읽지 않게 한다
      final out = await _git(folder, ['log', '-1', '--no-mailmap', '--format=%h%x00%an%x00%cI%x00%s', '--', ':(literal)$path']);
      if (out case final text? when text.trim().isNotEmpty) {
        final [hash, author, at, subject] = text.trim().split('\x00');
        return FileCommit(shortHash: hash, author: author, committedAt: DateTime.parse(at), subject: subject);
      }
      return null;
    } on Object {
      return null;
    }
  }

  /// 원격을 한 번 확인한다. 작업 중인 파일은 바뀌지 않는다. 실패하면 false.
  Future<bool> fetch(String folder) async {
    try {
      return await _fetch(folder) ?? false;
    } on Object {
      return false;
    }
  }

  /// 안전하게 받을 수 있으면 받는다. 저장소가 아니면 null.
  /// [veto] 가 문장을 돌려주면 파일을 바꾸지 않고 그 문장으로 건너뛴다. 병합 직전에 묻는다.
  /// [beforeRun] 이 false 면(Git 탭 [최신 코드 받기]) 문장에 실행 이야기를 붙이지 않는다.
  Future<PullResult?> pull(String folder, {String? Function()? veto, bool beforeRun = true}) async {
    PullResult skip(String reason) =>
        PullResult(outcome: ItemOutcome.skipped, message: beforeRun ? '$reason 지금 코드로 실행했어요.' : reason);
    try {
      return await _inTurn(folder, () => _pull(folder, veto, skip, beforeRun));
    } on Object {
      return skip('Git 을 실행하지 못했어요.');
    }
  }

  Future<PullResult?> _pull(
      String folder, String? Function()? veto, PullResult Function(String) skip, bool beforeRun) async {
    PullResult? vetoed() => switch (veto?.call()) {
          final reason? => PullResult(outcome: ItemOutcome.skipped, message: reason),
          null => null,
        };
    if (!await _isProjectRepository(folder)) return null;
    if (vetoed() case final skipped?) return skipped;
    if (await _hasLocalConfig(folder, _readCommands) || await _hasLocalConfig(folder, _remoteCommands)) {
      return skip('이 저장소의 Git 설정에 명령을 실행하는 값이 있어 자동으로 받지 않았어요. 직접 받아 주세요.');
    }
    final before = await status(folder);
    if (before == null) return null;
    if (before.branch == null) return skip('브랜치가 아닌 커밋을 보고 있어요.');
    if (before.changed > 0) return skip('커밋하지 않은 변경 ${before.changed}개가 있어요.');
    if (!await _hasUpstreamConfig(folder, before.branch!)) return skip('이 브랜치에 연결된 원격 브랜치가 없어요.');
    switch (await _fetch(folder).timeout(timeout, onTimeout: () => null)) {
      case null:
        return skip('원격 저장소를 확인하는 데 오래 걸리고 있어요.');
      case false:
        return skip('원격 저장소에 접속할 수 없어요.');
      case true:
    }

    final now = await status(folder); // 기다리는 사이 바뀌었을 수 있다
    if (now == null || now.upstream == null) return skip('연결된 원격 브랜치를 찾을 수 없어요.');
    if (now.branch != before.branch || now.changed > 0) return skip('확인하는 사이 저장소가 바뀌었어요.');
    if (now.behind == 0) {
      // '최신'이라고 하지 않는다. 연결된 브랜치하고만 비교했고, 내가 앞서 있을 수도 있다.
      final mine = now.ahead == 0
          ? ''
          : beforeRun
              ? ' 올리지 않은 내 커밋 ${now.ahead}개를 포함해 실행했어요.'
              : ' 올리지 않은 내 커밋이 ${now.ahead}개 있어요.';
      return PullResult(outcome: ItemOutcome.ok, message: '${now.upstream}에서 받을 새 커밋이 없어요.$mine');
    }
    if (now.ahead > 0) return skip('원격에 없는 내 커밋 ${now.ahead}개가 있어 바로 합칠 수 없어요.');

    // 확인한 커밋과 받는 커밋이 같도록 번호로 고정한다. pull 을 다시 부르면 그사이 올라온 것이 섞인다.
    final target = (await _git(folder, ['rev-parse', '--verify', '@{upstream}^{commit}']))?.trim();
    if (target == null) return skip('연결된 원격 브랜치를 찾을 수 없어요.');
    // popoling.yaml 이 바뀌어도 받는다. 실행기가 받은 뒤 설정을 다시 읽고, 실행 명령이 바뀌었으면 확인 창을 거친 뒤에만 띄운다(#103).
    if (vetoed() case final skipped?) return skipped;
    // 파일을 바꾸는 도중에 멈추면 저장소가 깨지니 시간 제한을 두지 않는다.
    final merged = await _gitWithin(folder, ['merge', '--ff-only', '--no-autostash', '--quiet', target], null);
    return merged == null
        ? skip('최신 코드를 합치지 못했어요.')
        : PullResult(outcome: ItemOutcome.ok, message: '${now.upstream}에서 새 커밋 ${now.behind}개를 받았어요.');
  }

  /// 같은 원격을 이미 확인하는 중이면 그 결과를 함께 쓴다. null 은 [pull] 이 시간 초과에 쓴다.
  Future<bool?> _fetch(String folder) async {
    if (!await _isProjectRepository(folder) || await _hasLocalConfig(folder, _remoteCommands)) return false;
    final key = await _repositoryKey(folder);
    final branch = (await _git(folder, ['branch', '--show-current']))?.trim() ?? '';
    final remote = (await _git(folder, ['config', '--get', 'branch.$branch.remote']))?.trim() ?? '';
    while (_fetches[key] != null) {
      final running = _fetches[key]!;
      if (running.remote == remote) return running.done;
      await running.done; // worktree 는 브랜치마다 원격이 다를 수 있다
    }
    final done = _gitWithin(folder, ['fetch', '--quiet', '--no-recurse-submodules'], fetchTimeout)
        .then((out) => out != null, onError: (_) => false)
        .whenComplete(() {
      _fetches.remove(key);
    });
    _fetches[key] = (remote: remote, done: done);
    return done;
  }

  Future<bool> _hasUpstreamConfig(String folder, String branch) async =>
      await _git(folder, ['config', '--get', 'branch.$branch.merge']) != null;

  Future<T> _inTurn<T>(String folder, Future<T> Function() action) async {
    final key = await _repositoryKey(folder);
    final result = (_queue[key] ?? Future<void>.value()).then((_) => action());
    _queue[key] = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// 같은 저장소의 하위 폴더·worktree 는 잠금을 함께 쓰니 공통 `.git` 폴더로 구분한다.
  Future<String> _repositoryKey(String folder) async {
    if (!_inRepository(folder)) return folder;
    final out = (await _git(folder, ['rev-parse', '--git-common-dir']))?.trim();
    if (out == null) return folder;
    final dir = Directory(out).isAbsolute ? out : '$folder${Platform.pathSeparator}$out';
    return Directory(dir).resolveSymbolicLinks();
  }

  /// 상태만 읽어도 명령이 돌거나 다른 폴더를 건드리게 하는 설정.
  static final _readCommands = RegExp(r'^(filter\..*\.(clean|smudge|process)|core\.worktree)$', dotAll: true, caseSensitive: false);

  /// 원격에 접속할 때 명령이 도는 설정.
  static final _remoteCommands = RegExp(
      r'^(core\.(sshcommand|gitproxy|askpass|alternaterefscommand)|credential\.(.*\.)?helper|remote\..*\.(uploadpack|vcs))$',
      dotAll: true,
      caseSensitive: false);

  /// 저장소 자신의 설정에 [keys] 가 있는지. 사용자 전역 설정은 보지 않는다. 읽지 못하면 있다고 본다.
  Future<bool> _hasLocalConfig(String folder, RegExp keys) async {
    final out = await _git(folder, ['config', '--list', '--show-scope', '--name-only', '-z']);
    if (out == null) return true;
    final fields = out.split('\x00'); // 범위, 이름, 범위, 이름, …
    for (var i = 0; i + 1 < fields.length; i += 2) {
      if ((fields[i] == 'local' || fields[i] == 'worktree') && keys.hasMatch(fields[i + 1])) return true;
    }
    return false;
  }

  /// [folder] 가 저장소 맨 위이거나, 상위 저장소가 추적하는 폴더인지.
  Future<bool> _isProjectRepository(String folder) async {
    if (!_inRepository(folder)) return false;
    if (_hasDotGit(Directory(folder))) return true;
    return (await _git(folder, ['ls-files', '--', '.']))?.isNotEmpty ?? false;
  }

  static bool _hasDotGit(Directory dir) =>
      FileSystemEntity.typeSync('${dir.path}${Platform.pathSeparator}.git') != FileSystemEntityType.notFound;

  /// Git 을 읽을 폴더. [folder] 가 저장소 안이면 그대로 둔다.
  /// 아니면 바로 아래 폴더 중 저장소(`.git` 폴더)가 꼭 하나일 때 그 폴더를 준다. 같은 저장소의 worktree(`.git` 파일)는 세지 않는다.
  /// 저장소를 여러 개 두고 한 폴더로 묶어 등록한 경우(`프로젝트/저장소`, `프로젝트/wt-기능`)에도 Git 탭을 보이려고.
  static String repositoryFolder(String folder) {
    if (_inRepository(folder)) return folder;
    final List<FileSystemEntity> entries;
    try {
      entries = Directory(folder).listSync(followLinks: false);
    } on FileSystemException {
      return folder;
    }
    final repos = [
      for (final e in entries)
        if (e is Directory && FileSystemEntity.typeSync('${e.path}${Platform.pathSeparator}.git', followLinks: false) == FileSystemEntityType.directory) e.path,
    ];
    return repos.length == 1 ? repos.single : folder;
  }

  /// `.git` 이 없으면 git 을 부르지 않는다. 개발 도구가 없는 macOS 는 git 을 부르면 설치 창이 뜬다.
  static bool _inRepository(String folder) {
    for (var dir = Directory(folder).absolute;; dir = dir.parent) {
      if (_hasDotGit(dir)) return true;
      if (dir.parent.path == dir.path) return false;
    }
  }

  /// 저장소 설정보다 앞서는 값. 저장소가 시키는 명령과 위험한 원격 주소를 막는다.
  static const _safe = [
    'core.hooksPath=/dev/null',
    'core.fsmonitor=false',
    'log.showSignature=false', // 켜져 있으면 log 가 저장소 설정의 gpg.program 을 실행한다
    'safe.bareRepository=explicit',
    'protocol.ext.allow=never',
    'submodule.recurse=false',
    'merge.verifySignatures=false',
    'gc.auto=0',
    'maintenance.auto=false',
  ];

  Future<String?> _git(String folder, List<String> args) => _gitWithin(folder, args, timeout);

  /// stdout. 실패하거나 [limit] 을 넘기면 null.
  Future<String?> _gitWithin(String folder, List<String> args, Duration? limit) async {
    final process = await Process.start(
      'git',
      ['--no-optional-locks', for (final c in _safe) ...['-c', c], ...args],
      workingDirectory: folder,
      environment: {
        ...await (_env ??= environment()),
        'LC_ALL': 'C',
        'GIT_TERMINAL_PROMPT': '0',
        'GCM_INTERACTIVE': 'never',
        'GIT_ASKPASS': '',
        'SSH_ASKPASS_REQUIRE': 'never',
      },
    );
    process.stdin.close().ignore();
    process.stderr.drain<void>().ignore();
    final out = process.stdout.transform(const Utf8Decoder(allowMalformed: true)).join();
    out.ignore();
    Future<String?> result() async => await process.exitCode == 0 ? await out : null;
    if (limit == null) return result();
    return result().timeout(limit, onTimeout: () {
      process.kill(); // 직접 띄운 git 이라 멈춰도 된다
      return null;
    });
  }

  /// `status --porcelain=v2` 한 줄의 파일 경로. 바꾼 이름(`2 …`)은 새 이름. 읽지 못하면 null.
  /// shortcut: 특수 문자가 든 경로는 git 이 따옴표로 감싸 주는데 그대로 보여 준다. 필요해지면 `-z` 로 바꾼다.
  static String? _pathOf(String line) {
    final f = line.split(' ');
    final path = switch (line.isEmpty ? '' : line[0]) {
      '?' || '!' => line.length > 2 ? line.substring(2) : null,
      '1' => f.length > 8 ? f.sublist(8).join(' ') : null,
      '2' => f.length > 9 ? f.sublist(9).join(' ').split('\t').first : null,
      'u' => f.length > 10 ? f.sublist(10).join(' ') : null,
      _ => null,
    };
    return path == null || path.isEmpty ? null : path;
  }

  static GitStatus _parseStatus(String out) {
    String? branch, upstreamName;
    var changed = 0, compared = false, ahead = 0, behind = 0;
    final files = <String>[];
    for (final line in const LineSplitter().convert(out)) {
      if (line.startsWith('# branch.head ')) {
        final head = line.substring('# branch.head '.length);
        branch = head == '(detached)' ? null : head;
      } else if (line.startsWith('# branch.upstream ')) {
        upstreamName = line.substring('# branch.upstream '.length);
      } else if (RegExp(r'^# branch\.ab \+(\d+) -(\d+)$').firstMatch(line) case final m?) {
        compared = true; // 원격 브랜치가 지워졌으면 이 줄이 없다
        ahead = int.parse(m[1]!);
        behind = int.parse(m[2]!);
      } else if (line.isNotEmpty && !line.startsWith('#')) {
        changed++;
        if (files.length < GitStatus.maxFiles) {
          final path = _pathOf(line);
          if (path != null) files.add(path);
        }
      }
    }
    return GitStatus(branch: branch, changed: changed, upstream: compared ? upstreamName : null, ahead: ahead, behind: behind, files: files);
  }
}
