import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../github/open_url.dart';

/// Git 탭 'PR과 CI' 패널(FR-20). 탭을 열 때 한 번, [새로고침]으로 다시 읽는다.
class CiPanel extends StatefulWidget {
  const CiPanel({super.key, required this.ci, required this.folder, this.openUrl = openInBrowser, this.copy = _copy});

  final GitHubCi ci;
  final String folder;
  final Future<void> Function(Uri) openUrl;
  final Future<void> Function(String) copy;

  static Future<void> _copy(String text) => Clipboard.setData(ClipboardData(text: text));

  @override
  State<CiPanel> createState() => _CiPanelState();
}

const _reasons = {
  CiUnavailableReason.notGitHub: 'GitHub 저장소가 아니라 CI 결과를 볼 수 없어요',
  CiUnavailableReason.loggedOut: 'PR의 CI 결과를 보려면 GitHub에 로그인해 주세요',
  CiUnavailableReason.noAccess: '이 저장소의 PR을 볼 수 없어요. 다시 로그인해 주세요',
  CiUnavailableReason.offline: '인터넷에 연결되지 않아 CI 결과를 읽지 못했어요',
  CiUnavailableReason.rateLimited: 'GitHub 요청 한도를 넘었어요. 잠시 뒤 [새로고침]을 눌러 주세요',
};

const _states = {
  CiState.passed: ('통과', C.ok),
  CiState.failed: ('실패', C.bad),
  CiState.running: ('도는 중', C.warn),
  CiState.none: ('CI 없음', C.idle),
};

/// 로그인 실패 이유를 화면 문구로.
String loginFailureText(GitHubLoginFailed e) => switch (e.reason) {
      LoginFailure.denied => '로그인을 허용하지 않았어요',
      LoginFailure.expired => '코드 시간이 지났어요. 창을 닫고 다시 눌러 주세요',
      LoginFailure.rejected => 'GitHub가 로그인 요청을 받지 않았어요 (${e.code ?? '알 수 없음'}). 팀의 OAuth 앱 설정을 확인해 주세요',
      LoginFailure.cancelled => '로그인을 취소했어요',
      LoginFailure.offline => '인터넷에 연결되지 않아 GitHub에 연결하지 못했어요',
    };

/// CI 가 통과하지 않아 [합치기]를 둘 수 없는 이유(AT-32).
const _mergeBlocked = {
  CiState.failed: 'CI가 실패해서 합칠 수 없어요',
  CiState.running: 'CI가 끝나면 합칠 수 있어요',
  CiState.none: 'CI 결과가 없어 합칠 수 없어요',
};

/// `3분 12초`, 1분 미만은 `42초`.
String ciDuration(Duration d) => d.inMinutes == 0 ? '${d.inSeconds}초' : '${d.inMinutes}분 ${d.inSeconds % 60}초';

class _CiPanelState extends State<CiPanel> {
  String? _user;
  CiReport? _report;
  var _loading = true;
  var _merging = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    String? user;
    CiReport report;
    try {
      (user, report) = await (widget.ci.account(), widget.ci.pullRequests(widget.folder)).wait;
    } on Object {
      report = const CiUnavailable(CiUnavailableReason.offline); // 계약을 어긴 예외에도 로딩에 멈추지 않게
    }
    if (mounted) {
      setState(() {
        _user = user;
        _report = report;
        _loading = false;
      });
    }
  }

  Future<void> _login() async {
    final DeviceLogin login;
    try {
      login = await widget.ci.startLogin();
    } on GitHubLoginFailed catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(loginFailureText(e))));
      return;
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Dialog(child: GitHubLoginDialog(ci: widget.ci, login: login, openUrl: widget.openUrl, copy: widget.copy)),
    );
    if (ok == true) await _load();
  }

  /// 확인 창([취소]가 기본)을 거쳐 GitHub 에서 합친다. 내 컴퓨터 저장소는 바꾸지 않는다.
  Future<void> _merge(PullCi p) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => Dialog(child: _MergeDialog(pull: p)));
    if (ok != true || !mounted) return;
    setState(() => _merging = true);
    MergeResult r;
    try {
      r = await widget.ci.merge(widget.folder, p);
    } on Object {
      r = const MergeResult(MergeOutcome.unknown); // 계약을 어긴 예외에도 버튼이 멈추지 않게
    } finally {
      if (mounted) setState(() => _merging = false);
    }
    if (!mounted) return;
    final text = switch (r.outcome) {
      MergeOutcome.merged => '#${p.number}을 ${p.base}에 합쳤어요',
      MergeOutcome.changed => '그 사이 새 커밋이 올라왔어요. 다시 확인해 주세요',
      MergeOutcome.blocked => ['GitHub가 합치기를 막았어요', ?r.message].join(' · '),
      MergeOutcome.noAccess => '이 저장소의 PR을 합칠 수 없어요. GitHub를 다시 연동해 주세요',
      MergeOutcome.unknown => '합쳐졌는지 확인하지 못했어요. 목록을 확인해 주세요',
    };
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
    await _load();
  }

  Future<void> _logout() async {
    await widget.ci.logout();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final r = _report;
    // GitHub 저장소가 아니면 볼 것이 없으니 패널을 숨긴다(리뷰 반영)
    if (r case CiUnavailable(reason: CiUnavailableReason.notGitHub)) return const SizedBox.shrink();
    return Panel(
      title: 'PR과 CI',
      subtitle: _user == null ? null : 'GitHub: $_user',
      padding: EdgeInsets.zero,
      actions: [
        Btn('새로고침', small: true, onPressed: _loading ? null : _load),
        if (_user != null) Btn('로그아웃', small: true, ghost: true, onPressed: _loading ? null : _logout),
      ],
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
        child: switch (r) {
          null => const LinearProgressIndicator(),
          CiUnavailable(:final reason) => _unavailable(reason),
          CiPulls(:final pulls) when pulls.isEmpty => const Text('열린 PR이 없어요', style: TextStyle(color: C.muted)),
          CiPulls(:final pulls) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final (i, p) in pulls.indexed) _pull(p, first: i == 0)],
            ),
        },
      ),
    );
  }

  Widget _unavailable(CiUnavailableReason reason) {
    final needsLogin = reason == CiUnavailableReason.loggedOut || reason == CiUnavailableReason.noAccess;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
      Text(_reasons[reason]!, style: const TextStyle(fontSize: 14, color: C.text2)),
      if (needsLogin && widget.ci.canLogin) Btn('GitHub로 로그인', primary: true, onPressed: _login),
      if (needsLogin && !widget.ci.canLogin) const Text('GitHub 연결은 준비 중이에요', style: TextStyle(fontSize: 13, color: C.muted)),
    ]);
  }

  Widget _pull(PullCi p, {required bool first}) {
    final (label, tone) = _states[p.state]!;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: first ? null : const BoxDecoration(border: Border(top: BorderSide(color: C.divider))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
        Row(spacing: 10, children: [
          Expanded(
            child: Text('#${p.number} ${p.title}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: C.text)),
          ),
          // 합치는 중·다시 읽는 중에는 막는다(방금 합친 PR 을 또 누르지 않게). 글자로도 알린다
          if (p.state == CiState.passed) Btn(_merging ? '합치는 중…' : '합치기', small: true, onPressed: _merging || _loading ? null : () => _merge(p)),
          Btn('GitHub에서 보기', small: true, onPressed: () => widget.openUrl(Uri.parse(p.url))),
        ]),
        if (_mergeBlocked[p.state] case final why?) Text(why, style: const TextStyle(fontSize: 12.5, color: C.muted)),
        Row(spacing: 8, children: [
          StatusChip(label, tone),
          if (p.duration case final d?) Text(ciDuration(d), style: const TextStyle(fontSize: 13, color: C.text2)),
          Flexible(child: Text('${p.head} → ${p.base}', overflow: TextOverflow.ellipsis, style: mono.copyWith(fontSize: 12.5, color: C.muted))),
        ]),
        for (final j in p.jobs)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              '${_states[j.state]!.$1} · ${j.name}${j.duration == null ? '' : ' · ${ciDuration(j.duration!)}'}',
              style: TextStyle(fontSize: 13, color: j.state == CiState.failed ? C.bad.$2 : C.text2),
            ),
          ),
      ]),
    );
  }
}

/// GitHub 로그인 확인 창(기획서 §10). 허용되면 true 로 닫힌다.
class GitHubLoginDialog extends StatefulWidget {
  const GitHubLoginDialog({super.key, required this.ci, required this.login, required this.openUrl, required this.copy});

  final GitHubCi ci;
  final DeviceLogin login;
  final Future<void> Function(Uri) openUrl;
  final Future<void> Function(String) copy;

  @override
  State<GitHubLoginDialog> createState() => _GitHubLoginDialogState();
}

class _GitHubLoginDialogState extends State<GitHubLoginDialog> {
  var _waiting = false;
  String? _error;

  Future<void> _start() async {
    setState(() {
      _waiting = true;
      _error = null;
    });
    // 복사·브라우저 열기에 실패해도 코드는 창에 보이니 기다리기는 이어 간다
    await widget.copy(widget.login.userCode).catchError((_) {});
    await widget.openUrl(Uri.parse(widget.login.verificationUri)).catchError((_) {});
    try {
      await widget.ci.finishLogin(widget.login);
      if (mounted) Navigator.pop(context, true);
    } on GitHubLoginFailed catch (e) {
      if (!mounted || e.reason == LoginFailure.cancelled) return;
      setState(() {
        _waiting = false;
        _error = loginFailureText(e);
      });
    }
  }

  void _cancel() {
    widget.ci.cancelLogin();
    Navigator.pop(context, false);
  }

  @override
  Widget build(BuildContext context) => DialogBody('GitHub로 로그인', [
        const Text('브라우저에서 코드를 넣고 [허용]을 눌러 주세요', style: TextStyle(fontSize: 14, color: C.text2)),
        SelectableText(widget.login.userCode,
            textAlign: TextAlign.center, style: mono.copyWith(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: 2)),
        const Text('받을 권한: repo (PR·CI 결과 보기, 확인 창을 거친 PR 합치기)', style: TextStyle(fontSize: 13, color: C.muted)),
        if (_waiting) const Text('브라우저에서 [허용]을 기다리는 중이에요', style: TextStyle(fontSize: 13.5, color: C.text2)),
        if (_error case final e?) Text(e, style: TextStyle(fontSize: 13.5, color: C.bad.$2)),
        Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
          Btn('취소', onPressed: _cancel),
          if (!_waiting && _error == null) Btn('코드 복사하고 브라우저 열기', primary: true, onPressed: _start),
        ]),
      ]);
}

/// PR 합치기 확인 창(기획서 §9 확인 창). [취소]가 기본이다.
class _MergeDialog extends StatelessWidget {
  const _MergeDialog({required this.pull});

  final PullCi pull;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = _states[pull.state]!;
    return DialogBody('PR 합치기', [
      Text('#${pull.number} ${pull.title}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: C.text)),
      Text('${pull.head} → ${pull.base}', style: mono.copyWith(fontSize: 13, color: C.text2)),
      Row(spacing: 8, children: [const Text('CI 결과', style: TextStyle(fontSize: 13, color: C.muted)), StatusChip(label, tone)]),
      const Text('GitHub에서 합쳐요. 내 컴퓨터의 저장소는 바꾸지 않아요.', style: TextStyle(fontSize: 13, color: C.text2)),
      Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
        OutlinedButton(autofocus: true, onPressed: () => Navigator.pop(context, false), child: const Text('취소')),
        Btn('합치기', primary: true, onPressed: () => Navigator.pop(context, true)),
      ]),
    ]);
  }
}
