import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../github/open_url.dart';

/// GitHub 연동(FR-20, 기획서 v1.7). Git 탭·앱 설정·처음 열 때 안내가 같은 창을 쓴다.
const githubNotReady = 'GitHub 연동은 준비 중이에요';
const githubOffline = offlineText;

/// 연동 실패 이유를 화면 문구로.
String loginFailureText(GitHubLoginFailed e) => switch (e.reason) {
      LoginFailure.denied => '연동을 허용하지 않았어요',
      LoginFailure.expired => '코드 시간이 지났어요. 창을 닫고 다시 눌러 주세요',
      LoginFailure.rejected => 'GitHub가 연동 요청을 받지 않았어요 (${e.code ?? '알 수 없음'}). 팀의 OAuth 앱 설정을 확인해 주세요',
      LoginFailure.cancelled => '연동을 취소했어요',
      LoginFailure.offline => githubOffline,
    };

/// 알림 줄 안의 실패 문구. 인터넷 문제면 마스코트와 함께 보인다.
Widget _failureView(String text) => text == githubOffline ? const OfflineNotice(size: 36) : Text(text);

Future<void> _copy(String text) => Clipboard.setData(ClipboardData(text: text));

/// 연동 창을 띄우고, 연동되면 true. 코드를 받지 못하면 알림 줄을 보이고 false.
Future<bool> connectGitHub(BuildContext context, GitHubCi ci,
    {Future<void> Function(Uri) openUrl = openInBrowser, Future<void> Function(String) copy = _copy}) async {
  final DeviceLogin login;
  try {
    login = await ci.startLogin();
  } on GitHubLoginFailed catch (e) {
    if (context.mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: _failureView(loginFailureText(e))));
    return false;
  } on Object {
    if (context.mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: _failureView(githubOffline)));
    return false;
  }
  if (!context.mounted) return false;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => Dialog(child: GitHubLoginDialog(ci: ci, login: login, openUrl: openUrl, copy: copy)),
  );
  return ok ?? false;
}

/// 앱 설정의 'GitHub 연동' 칸: 연동한 계정·[GitHub 연동하기]·[연동 해제].
class GitHubSettings extends StatefulWidget {
  const GitHubSettings({super.key, required this.ci, this.openUrl = openInBrowser, this.copy = _copy});

  final GitHubCi ci;
  final Future<void> Function(Uri) openUrl;
  final Future<void> Function(String) copy;

  @override
  State<GitHubSettings> createState() => _GitHubSettingsState();
}

class _GitHubSettingsState extends State<GitHubSettings> {
  String? _user;
  var _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    String? user;
    try {
      user = await widget.ci.account();
    } on Object {
      user = null;
    }
    if (mounted) {
      setState(() {
        _user = user;
        _loading = false;
      });
    }
  }

  Future<void> _connect() async {
    if (await connectGitHub(context, widget.ci, openUrl: widget.openUrl, copy: widget.copy)) await _load();
  }

  Future<void> _disconnect() async {
    await widget.ci.logout();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    const note = TextStyle(fontSize: 13, color: C.text2, height: 1.6);
    if (_loading) return const Loading('GitHub 연결을 확인하는 중이에요…');
    final user = _user;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
      Row(spacing: 12, children: [
        Expanded(
          child: Text(user == null ? '연동하지 않았어요' : '$user 계정으로 연동했어요',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: C.text)),
        ),
        if (user != null) Btn('연동 해제', small: true, onPressed: _disconnect),
        if (user == null && widget.ci.canLogin) Btn('GitHub 연동하기', primary: true, small: true, onPressed: _connect),
      ]),
      if (user == null && !widget.ci.canLogin) const Text(githubNotReady, style: TextStyle(fontSize: 13, color: C.muted)),
      const Text('연동하면 프로젝트의 Git 탭에서 PR의 CI 결과를 바로 볼 수 있어요. 한 번 연동하면 다시 묻지 않아요.', style: note),
      const Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
        Icon(Icons.lock_outline, size: 16, color: C.muted),
        Expanded(child: Text('받은 권한(토큰)은 이 컴퓨터의 보안 저장소에만 둬요. [연동 해제]를 누르면 토큰을 지우고 GitHub에도 그 토큰을 폐기해 달라고 요청해요(인터넷이 끊겨 있으면 이 컴퓨터에서만 지워요).', style: note)),
      ]),
    ]);
  }
}

/// 앱을 처음 열었을 때 한 번만 GitHub 연동을 권한다(기획서 §9 0-1). 띄우기 전에 [markShown] 으로 남겨 다시 묻지 않는다.
class GitHubIntroGate extends StatefulWidget {
  const GitHubIntroGate({
    super.key,
    required this.ci,
    required this.navigatorKey,
    required this.shown,
    required this.markShown,
    required this.child,
    this.openUrl = openInBrowser,
    this.copy = _copy,
  });

  final GitHubCi ci;
  final GlobalKey<NavigatorState> navigatorKey;
  /// 전에 안내를 띄운 적이 있는가.
  final Future<bool> Function() shown;
  final Future<void> Function() markShown;
  final Widget child;
  final Future<void> Function(Uri) openUrl;
  final Future<void> Function(String) copy;

  @override
  State<GitHubIntroGate> createState() => _GitHubIntroGateState();
}

class _GitHubIntroGateState extends State<GitHubIntroGate> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeAsk());
  }

  Future<void> _maybeAsk() async {
    try {
      if (!widget.ci.canLogin) return;
      if (await widget.shown() || await widget.ci.account() != null) return;
      final context = widget.navigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      await widget.markShown(); // 고르기 전에 남겨, 창을 어떻게 닫아도 다시 묻지 않게
      if (!context.mounted) return;
      final connect = await showDialog<bool>(
        context: context,
        builder: (_) => Dialog(
          child: DialogBody('GitHub 연동', [
            const Text('GitHub를 연동하면 PR의 CI 결과를 Git 탭에서 바로 볼 수 있어요', style: TextStyle(fontSize: 14, color: C.text2)),
            const Text('지금 안 해도 앱 설정에서 언제든 연동할 수 있어요.', style: TextStyle(fontSize: 13, color: C.muted)),
            Builder(
              builder: (c) => Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
                Btn('나중에', onPressed: () => Navigator.pop(c, false)),
                Btn('GitHub 연동하기', primary: true, onPressed: () => Navigator.pop(c, true)),
              ]),
            ),
          ]),
        ),
      );
      if (connect == true && context.mounted) await connectGitHub(context, widget.ci, openUrl: widget.openUrl, copy: widget.copy);
    } on Object {
      // 안내는 덤이다. 저장소·파일 오류로 앱 시작을 막지 않는다
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// GitHub 연동 확인 창(기획서 §9 확인 창). 허용되면 true 로 닫힌다.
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
        _error = loginFailureText(e);      });
    }
  }

  void _cancel() {
    widget.ci.cancelLogin();
    Navigator.pop(context, false);
  }

  @override
  Widget build(BuildContext context) => DialogBody('GitHub 연동', [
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
