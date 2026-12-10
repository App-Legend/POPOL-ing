import 'dart:math' show max;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../git/git_adapter.dart';
import '../github/open_url.dart';
import 'branch_graph.dart';
import 'ci_style.dart';
import 'github_connect.dart';

/// Git 탭 '브랜치 흐름'과 PR·CI 패널(FR-20, 목업 v2 6-1·6-2). 탭을 열 때 한 번, Git 탭 맨 위 새로고침([refresh])이 알리면 다시 읽는다.
///
/// [history] 를 주면 위에 브랜치 그래프를 그리고, PR 이 있는 줄을 눌러 아래에 그 PR 의 단계별 결과를 본다.
/// 없으면 'PR과 CI' 패널로 PR 을 칩으로 골라 본다.
class CiPanel extends StatefulWidget {
  const CiPanel({super.key, required this.ci, required this.folder, this.history, this.openUrl = openInBrowser, this.copy = _copy, this.analysis, this.refresh});

  final GitHubCi ci;
  final String folder;

  /// 브랜치 흐름 그래프에 그릴 기록. 없으면 그래프 없이 PR 만 보인다.
  final BranchHistory? history;

  /// CI 가 실패한 PR 아래 [원인 분석] 자리(AI-05). `app/` 이 채운다. 없으면 그리지 않는다.
  final Widget Function(BuildContext context, PullCi pull)? analysis;

  /// 바깥(Git 탭의 새로고침)이 알리면 PR·CI 를 다시 읽는다.
  final Listenable? refresh;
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
  CiUnavailableReason.offline: offlineText,
  CiUnavailableReason.rateLimited: 'GitHub 요청 한도를 넘었어요. 잠시 뒤 오른쪽 위 새로고침을 눌러 주세요',
};

/// CI 가 통과하지 않아 [합치기]를 둘 수 없는 이유(AT-32).
const _mergeBlocked = {
  CiState.failed: 'CI가 실패해서 합칠 수 없어요',
  CiState.running: 'CI가 끝나면 합칠 수 있어요',
  CiState.none: 'CI 결과가 없어 합칠 수 없어요',
};

class _CiPanelState extends State<CiPanel> {
  String? _user;
  CiReport? _report;
  var _loading = true;
  var _merging = false;

  /// 아래에 상세를 보는 PR 번호. 없거나 사라졌으면 실패한 PR → 도는 중인 PR → 첫 PR 순으로 고른다.
  int? _selected;

  /// 카드와 전체 화면 창이 같이 쓰는 그래프 상태(목록에서 올린 브랜치, 목록 펼침).
  final _graph = GraphController();

  /// 고른 PR 이 바뀔 때마다 올라가는 번호. 전체 화면 창이 다시 그리는 데 쓴다.
  final _tick = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _graph.addListener(_onGraph);
    widget.refresh?.addListener(_reload);
    _load();
  }

  @override
  void dispose() {
    widget.refresh?.removeListener(_reload);
    _graph.removeListener(_onGraph);
    _graph.dispose();
    _tick.dispose();
    super.dispose();
  }

  void _reload() {
    if (mounted) _load();
  }

  /// 올린 브랜치가 바뀌면 `그래프에 없는 PR` 칩도 다시 계산한다.
  void _onGraph() {
    if (mounted) setState(() {});
  }

  void _select(int? number) {
    setState(() => _selected = number);
    _tick.value++;
  }

  /// 그래프 영역 높이 상한. 작은 화면(창 높이가 낮을 때)에서는 줄여 아래 내용이 밀려나지 않게 한다.
  double _cardMax(BuildContext context) => (MediaQuery.sizeOf(context).height * .6).clamp(240.0, 460.0);

  /// 그래프를 창 전체로 크게 본다(사이드바가 아니라 전체 화면). 닫으면 카드로 돌아오고, 올린 브랜치는 그대로다.
  Future<void> _openFullscreen(BranchHistory h, List<PullCi> pulls, Map<String, PullCi> byHead) => showDialog<void>(
        context: context,
        useSafeArea: false,
        builder: (dialogContext) => Dialog.fullscreen(
          child: ValueListenableBuilder<int>(
            valueListenable: _tick,
            builder: (context, _, _) {
              final current = _current(pulls);
              return SafeArea(
                child: Stack(children: [
                  Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Padding(
                    // 오른쪽 끝은 아래 닫기 버튼 자리
                    padding: const EdgeInsets.fromLTRB(20, 14, 64, 6),
                    child: Row(spacing: 10, children: [
                      const Text('브랜치 흐름', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: C.text)),
                      if (_user != null) Flexible(child: Text('GitHub: $_user', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: C.muted))),
                    ]),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
                        BranchGraph(
                          history: h,
                          pulls: byHead,
                          selected: current?.head,
                          onSelect: (head) => _select(byHead[head]?.number),
                          controller: _graph,
                          maxHeight: max(240.0, MediaQuery.sizeOf(context).height - 260),
                        ),
                        const GraphLegend(),
                        if (current != null)
                          Text('고른 PR · #${current.number} ${current.title} · ${current.head} → ${current.base} · CI ${ciStates[current.state]!.$1}',
                              style: const TextStyle(fontSize: 13, color: C.text2)),
                      ]),
                    ),
                  ),
                  ]),
                  // 창 오른쪽 위 구석에 고정
                  Positioned(
                    top: 8,
                    right: 12,
                    child: IconButton.filledTonal(key: const ValueKey('graph-close'), tooltip: '닫기', icon: const Icon(Icons.close), onPressed: () => Navigator.pop(dialogContext)),
                  ),
                ]),
              );
            },
          ),
        ),
      );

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

  PullCi? _current(List<PullCi> pulls) {
    if (pulls.isEmpty) return null;
    return pulls.where((p) => p.number == _selected).firstOrNull ??
        pulls.where((p) => p.state == CiState.failed).firstOrNull ??
        pulls.where((p) => p.state == CiState.running).firstOrNull ??
        pulls.first;
  }

  @override
  Widget build(BuildContext context) {
    final r = _report;
    final h = widget.history;
    // GitHub 저장소가 아니면 PR 이야기는 없으니 그래프만 둔다(그래프도 없으면 패널을 숨긴다)
    if (r case CiUnavailable(reason: CiUnavailableReason.notGitHub)) {
      return h == null
          ? const SizedBox.shrink()
          : Panel(
              title: '브랜치 흐름',
              child: BranchGraph(history: h, controller: _graph, maxHeight: _cardMax(context), onFullscreen: () => _openFullscreen(h, const [], const {})),
            );
    }
    final pulls = r is CiPulls ? r.pulls : const <PullCi>[];
    final current = _current(pulls);
    final byHead = {for (final p in pulls) p.head: p};
    final lanes = h == null ? <String>{} : graphLaneNames(h, byHead, pinned: _graph.pinned).toSet();
    // 그래프에서 고를 수 없는 PR(그래프에 없는 브랜치, 또는 그래프가 없을 때 전부)은 칩으로 고른다
    final chips = [for (final p in pulls) if (h == null || byHead[p.head]?.number != p.number || !lanes.contains(p.head)) p];
    final counts = {for (final s in [CiState.failed, CiState.running, CiState.passed]) s: pulls.where((p) => p.state == s).length};
    // 좁으면(작은 창) 제목 줄에 칩·버튼이 다 못 들어가니, 그것들은 본문 맨 위로 내리고 제목 줄에는 전체 화면 아이콘만 둔다
    return LayoutBuilder(builder: (context, box) {
      final compact = box.maxWidth < 780;
      final controls = <Widget>[
        for (final MapEntry(key: state, value: n) in counts.entries)
          if (n > 0) _CountChip(state, n),
        if (_user != null) Btn('연동 해제', small: true, ghost: true, onPressed: _loading ? null : _logout),
      ];
        return Panel(
          title: h == null ? 'PR과 CI' : '브랜치 흐름',
          subtitle: _user == null ? null : 'GitHub: $_user',
          padding: EdgeInsets.zero,
          actions: [
            if (!compact) ...controls,
          ],
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [
              // 좁으면 칩·버튼을 제목 줄 대신 여기에 줄바꿈으로 둔다
              if (compact) Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: controls),
              if (h != null) ...[
                BranchGraph(
                  history: h,
                  pulls: byHead,
                  selected: current?.head,
                  onSelect: (head) => _select(byHead[head]?.number),
                  controller: _graph,
                  maxHeight: _cardMax(context),
                  onFullscreen: () => _openFullscreen(h, pulls, byHead),
                ),
                const GraphLegend(),
              ],
              switch (r) {
                null => const Loading('PR과 CI를 불러오는 중이에요…'),
                CiUnavailable(:final reason) => _unavailable(reason),
                CiPulls() when pulls.isEmpty => const Text('열린 PR이 없어요', style: TextStyle(color: C.muted)),
                CiPulls() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
                    if (chips.isNotEmpty && (h != null || pulls.length > 1))
                      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                        Text(h == null ? '열린 PR' : '그래프에 없는 PR', style: const TextStyle(fontSize: 12.5, color: C.muted)),
                        for (final p in chips) _chip(p, selected: p.number == current?.number),
                      ]),
                    // 안 고른 PR 도 만들어 두어, 다른 PR 을 봤다 돌아와도 원인 분석 결과가 그대로 남게 한다
                    for (final p in pulls) Visibility(visible: p.number == current?.number, maintainState: true, child: _pull(p)),
                  ]),
              },
            ]),
          ),
        );
    });
  }

  Widget _chip(PullCi p, {required bool selected}) {
    final (label, tone) = ciStates[p.state]!;
    return InkWell(
      key: ValueKey('pull-${p.number}'),
      borderRadius: BorderRadius.circular(8),
      onTap: () => _select(p.number),
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
        decoration: BoxDecoration(
          color: selected ? C.headBg : null,
          border: Border.all(color: selected ? C.primary : C.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
          StatusChip(label, tone),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Text('#${p.number} ${p.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: C.text)),
          ),
        ]),
      ),
    );
  }

  Widget _unavailable(CiUnavailableReason reason) {
    final needsLogin = reason == CiUnavailableReason.loggedOut || reason == CiUnavailableReason.noAccess;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
      if (reason == CiUnavailableReason.offline) const OfflineNotice() else Text(_reasons[reason]!, style: const TextStyle(fontSize: 14, color: C.text2)),
      if (needsLogin && widget.ci.canLogin) Btn('GitHub 연동하기', primary: true, onPressed: _login),
      if (needsLogin && !widget.ci.canLogin) const Text(githubNotReady, style: TextStyle(fontSize: 13, color: C.muted)),
    ]);
  }

  /// 고른 PR 의 상세: 제목·브랜치, CI 한 줄 요약, 단계별 결과, 원인 분석, 버튼.
  Widget _pull(PullCi p) {
    final (label, tone) = ciStates[p.state]!;
    final failedAt = p.jobs.indexWhere((j) => j.state == CiState.failed);
    final headline = [
      switch (p.state) {
        CiState.failed => failedAt >= 0 ? 'CI 실패 · ${failedAt + 1}단계 ${p.jobs[failedAt].name}에서 멈췄어요' : 'CI 실패',
        CiState.running => 'CI가 도는 중이에요',
        CiState.passed => 'CI 통과',
        CiState.none => 'CI 결과가 없어요',
      },
      if (p.duration case final d?) '전체 ${ciDuration(d)}',
    ].join(' · ');
    return Container(
      // PR·커밋마다 자리를 따로 둔다. 순서가 바뀌어도 분석 결과가 그 PR 을 따라가고, 새 커밋이면 지난 분석을 버린다
      key: ValueKey('${p.number}@${p.headSha}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(border: Border.all(color: C.border), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
        Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('#${p.number} ${p.title}', style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: C.text)),
          Text('${p.head} → ${p.base}', style: mono.copyWith(fontSize: 12.5, color: C.muted)),
        ]),
        Row(spacing: 8, children: [
          StatusChip(label, tone),
          Expanded(child: Text(headline, style: const TextStyle(fontSize: 13.5, color: C.text2))),
        ]),
        if (p.jobs.isNotEmpty)
          Column(children: [for (final (i, j) in p.jobs.indexed) _step(i, j, first: i == 0)]),
        if (p.state == CiState.failed && widget.analysis != null) widget.analysis!(context, p),
        Row(spacing: 8, children: [
          Btn('GitHub에서 보기', small: true, onPressed: () => widget.openUrl(Uri.parse(p.url))),
          const Spacer(),
          // 합치는 중·다시 읽는 중에는 막는다(방금 합친 PR 을 또 누르지 않게). 통과하지 않은 PR 은 누를 수 없고 이유를 적는다
          Btn(_merging ? '합치는 중…' : '${p.base}에 합치기(merge)',
              small: true, onPressed: p.state != CiState.passed || _merging || _loading ? null : () => _merge(p)),
        ]),
        if (_mergeBlocked[p.state] case final why?)
          Align(alignment: Alignment.centerRight, child: Text(why, style: const TextStyle(fontSize: 12.5, color: C.muted))),
      ]),
    );
  }

  /// 단계 한 줄: 번호·이름, 결과 글자, 걸린 시간. 색만으로 구분하지 않게 결과를 글자로도 적는다.
  Widget _step(int i, CiJob j, {required bool first}) {
    final (label, tone) = ciStates[j.state]!;
    final icon = switch (j.state) {
      CiState.passed => Icons.check_circle,
      CiState.failed => Icons.cancel,
      CiState.running => Icons.timelapse,
      CiState.none => Icons.remove_circle_outline,
    };
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: first ? null : const BoxDecoration(border: Border(top: BorderSide(color: C.divider))),
      child: Row(spacing: 10, children: [
        Icon(icon, size: 18, color: tone.$2),
        Expanded(child: Text('${i + 1}. ${j.name}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: C.text))),
        Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: j.state == CiState.failed ? tone.$2 : C.text2)),
        SizedBox(width: 70, child: Text(j.duration == null ? '—' : ciDuration(j.duration!), textAlign: TextAlign.right, style: const TextStyle(fontSize: 13, color: C.muted))),
      ]),
    );
  }
}

/// PR 합치기 확인 창(기획서 §9 확인 창). [취소]가 기본이다.
class _MergeDialog extends StatelessWidget {
  const _MergeDialog({required this.pull});

  final PullCi pull;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = ciStates[pull.state]!;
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

/// 머리의 CI 결과 수 칩(목업 6-1): 동그란 배지와 `CI 실패 1`·`도는 중 1`·`통과 2`.
class _CountChip extends StatelessWidget {
  const _CountChip(this.state, this.count);

  final CiState state;
  final int count;

  @override
  Widget build(BuildContext context) {
    final label = switch (state) {
      CiState.failed => 'CI 실패 $count',
      CiState.running => '도는 중 $count',
      _ => '${ciStates[state]!.$1} $count',
    };
    return Container(
      height: 30,
      padding: const EdgeInsets.fromLTRB(6, 0, 12, 0),
      decoration: BoxDecoration(color: Colors.white, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(15)),
      child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
        CiBadge(state),
        Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.text)),
      ]),
    );
  }
}
