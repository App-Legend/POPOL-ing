import 'package:flutter/material.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../git/git_adapter.dart';
import 'branch_graph.dart';
import 'ci_panel.dart';

/// 프로젝트 화면 Git 탭(FR-19, 목업 v2 G 위쪽 "원격과 비교"). 상태와 [최신 코드 받기](#84).
class GitTab extends StatefulWidget {
  const GitTab({super.key, required this.projectId, required this.projects, required this.git, this.pull, this.ci, this.ciFailure});

  final String projectId;
  final ProjectRepository projects;
  final GitAdapter git;

  /// [최신 코드 받기]. 없으면 버튼을 그리지 않는다.
  final Future<PullResult?> Function()? pull;

  /// PR의 CI 결과(FR-20). 없으면 'PR과 CI' 패널을 그리지 않는다.
  final GitHubCi? ci;

  /// CI 가 실패한 PR 의 [원인 분석] 자리(AI-05, `ProjectPanels.ciFailure`). 없으면 그리지 않는다.
  final Widget Function(BuildContext context, String projectId, String folder, PullCi pull)? ciFailure;

  @override
  State<GitTab> createState() => _GitTabState();
}

class _GitTabState extends State<GitTab> {
  GitStatus? _status;
  BranchHistory? _history;
  String? _folder;
  var _loaded = false;
  var _pulling = false;
  PullResult? _pulled;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await widget.projects.getProject(widget.projectId);
      final (s, h) = await (widget.git.status(p.folderPath), widget.git.history(p.folderPath)).wait;
      if (mounted) {
        setState(() {
          _status = s;
          _history = h;
          _folder = p.folderPath;
        });
      }
    } catch (_) {
      // 읽지 못하면 저장소가 아닌 것처럼 보인다
    }
    if (mounted) setState(() => _loaded = true);
  }

  Future<void> _pull() async {
    setState(() => _pulling = true);
    PullResult? r;
    try {
      r = await widget.pull!();
    } catch (_) {
      r = const PullResult(outcome: ItemOutcome.skipped, message: '프로젝트를 읽지 못했어요.');
    }
    await _load();
    if (mounted) {
      setState(() {
        _pulling = false;
        _pulled = r ?? const PullResult(outcome: ItemOutcome.skipped, message: '이 폴더는 Git 저장소가 아니에요.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const LinearProgressIndicator();
    final s = _status;
    if (s == null) return const Text('이 폴더는 Git 저장소가 아니에요', style: TextStyle(color: C.muted));
    const strong = TextStyle(fontWeight: FontWeight.w700, color: C.text);
    final compare = s.upstream == null
        ? const TextSpan(text: '비교할 원격 브랜치가 없어요.')
        : s.behind > 0
            ? TextSpan(children: [TextSpan(text: '원격(${s.upstream})보다 '), TextSpan(text: '${s.behind}커밋 뒤처져 있어요', style: strong)])
            : TextSpan(text: '원격(${s.upstream})과 같아요 · 최신이에요');
    final comparePanel = Panel(
      title: '원격과 비교',
      titleAction: Tag(s.branch ?? '브랜치 없음'),
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
          child: Text.rich(compare, style: const TextStyle(fontSize: 14, color: C.text2)),
        ),
        if (s.changed > 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.divider))),
            child: Text.rich(
              TextSpan(children: [
                const TextSpan(text: '커밋 안 한 변경 '),
                TextSpan(text: '${s.changed}개', style: strong),
                const TextSpan(text: ' · 최신 코드를 받아도 내 변경은 그대로 둬요.'),
              ]),
              style: const TextStyle(fontSize: 13.5, color: C.text2),
            ),
          ),
        if (widget.pull != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.divider))),
            child: Row(children: [
              Btn(_pulling ? '받는 중…' : '최신 코드 받기', onPressed: _pulling ? null : _pull),
              const SizedBox(width: 14),
              if (_pulled case final r? when !_pulling)
                Expanded(
                  child: Text(
                    r.outcome == ItemOutcome.ok ? r.message : '받지 않았어요 · ${r.message}',
                    style: TextStyle(fontSize: 13.5, color: r.outcome == ItemOutcome.ok ? C.text2 : C.muted),
                  ),
                ),
            ]),
          ),
      ]),
    );
    final h = _history;
    final ci = widget.ci;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      comparePanel,
      if (h != null) ...[const SizedBox(height: 16), Panel(title: '브랜치 흐름', child: BranchGraph(history: h))],
      if (ci != null && _folder != null) ...[const SizedBox(height: 16), CiPanel(
            ci: ci,
            folder: _folder!,
            analysis: widget.ciFailure == null ? null : (c, p) => widget.ciFailure!(c, widget.projectId, _folder!, p),
          )],
    ]);
  }
}
