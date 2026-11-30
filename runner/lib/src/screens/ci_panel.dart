import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../github/open_url.dart';
import 'github_connect.dart';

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
  CiUnavailableReason.loggedOut: 'PR의 CI 결과를 보려면 GitHub를 연동해 주세요',
  CiUnavailableReason.noAccess: '이 저장소의 PR을 볼 수 없어요. GitHub를 다시 연동해 주세요',
  CiUnavailableReason.offline: '인터넷에 연결되지 않아 CI 결과를 읽지 못했어요',
  CiUnavailableReason.rateLimited: 'GitHub 요청 한도를 넘었어요. 잠시 뒤 [새로고침]을 눌러 주세요',
};

const _states = {
  CiState.passed: ('통과', C.ok),
  CiState.failed: ('실패', C.bad),
  CiState.running: ('도는 중', C.warn),
  CiState.none: ('CI 없음', C.idle),
};

/// `3분 12초`, 1분 미만은 `42초`.
String ciDuration(Duration d) => d.inMinutes == 0 ? '${d.inSeconds}초' : '${d.inMinutes}분 ${d.inSeconds % 60}초';

class _CiPanelState extends State<CiPanel> {
  String? _user;
  CiReport? _report;
  var _loading = true;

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
    if (await connectGitHub(context, widget.ci, openUrl: widget.openUrl, copy: widget.copy)) await _load();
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
        if (_user != null) Btn('연동 해제', small: true, ghost: true, onPressed: _loading ? null : _logout),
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
      if (needsLogin && widget.ci.canLogin) Btn('GitHub 연동하기', primary: true, onPressed: _login),
      if (needsLogin && !widget.ci.canLogin) const Text(githubNotReady, style: TextStyle(fontSize: 13, color: C.muted)),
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
          Btn('GitHub에서 보기', small: true, onPressed: () => widget.openUrl(Uri.parse(p.url))),
        ]),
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
