import 'package:flutter/material.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../git/git_adapter.dart';
import '../github/open_url.dart';
import 'branch_graph.dart';
import 'ci_panel.dart';

/// 원격을 마지막으로 확인한 때를 `방금 확인`·`5분 전 확인`·`3시간 전 확인`·`12월 1일 확인` 으로.
String fetchedLabel(DateTime at, DateTime now) {
  final d = now.difference(at);
  if (d.inMinutes < 1) return '방금 확인';
  if (d.inHours < 1) return '${d.inMinutes}분 전 확인';
  if (d.inDays < 1) return '${d.inHours}시간 전 확인';
  return '${at.month}월 ${at.day}일 확인';
}

/// 프로젝트 화면 Git 탭(FR-19·20, 목업 v2 6-1·6-2). "원격과 비교"와 [최신 코드 받기](#84), 브랜치 흐름·PR·CI.
class GitTab extends StatefulWidget {
  const GitTab({super.key, required this.projectId, required this.projects, required this.git, this.pull, this.ci, this.ciFailure, this.openFolder = openFolderInFileManager});

  /// [폴더 열기]. 폴더를 OS 파일 관리자로 연다. 열지 못하면 예외를 던진다.
  final Future<void> Function(String folder) openFolder;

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
  List<IncomingCommit> _incoming = const [];
  Set<String> _incomingFiles = const {};
  DateTime? _fetchedAt;
  var _showIncoming = false;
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
      final (s, h, incoming, incomingFiles, fetchedAt) = await (
        widget.git.status(p.folderPath),
        widget.git.history(p.folderPath),
        widget.git.incoming(p.folderPath),
        widget.git.incomingFiles(p.folderPath),
        widget.git.fetchedAt(p.folderPath),
      ).wait;
      if (mounted) {
        setState(() {
          _status = s;
          _history = h;
          _incoming = incoming;
          _incomingFiles = incomingFiles;
          _fetchedAt = fetchedAt;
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
    if (!_loaded) return const Loading('Git 정보를 불러오는 중이에요…');
    final s = _status;
    if (s == null) return const Text('이 폴더는 Git 저장소가 아니에요', style: TextStyle(color: C.muted));
    const strong = TextStyle(fontWeight: FontWeight.w700, color: C.text);
    const small = TextStyle(fontSize: 13.5, color: C.text2);
    final compare = s.upstream == null
        ? const TextSpan(text: '비교할 원격 브랜치가 없어요.')
        : s.behind > 0
            ? TextSpan(children: [TextSpan(text: '원격(${s.upstream})보다 '), TextSpan(text: '${s.behind}커밋 뒤처져 있어요', style: strong)])
            : TextSpan(text: '원격(${s.upstream})과 같아요 · 최신이에요');
    final fetchedAt = _fetchedAt;
    final overlap = [for (final f in s.files) if (_incomingFiles.contains(f)) f];
    Widget row(Widget child, {Widget? trailing}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.divider))),
          child: trailing == null ? child : Row(spacing: 12, children: [Expanded(child: child), trailing]),
        );
    final comparePanel = Panel(
      title: '원격과 비교',
      titleAction: _BranchTag(s.branch ?? '브랜치 없음'),
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
          child: Text.rich(
            TextSpan(children: [
              compare,
              if (s.changed > 0) TextSpan(text: ' · 커밋 안 한 변경 ${s.changed}개'),
              if (fetchedAt != null) TextSpan(text: ' · ${fetchedLabel(fetchedAt, DateTime.now())}'),
            ]),
            style: const TextStyle(fontSize: 14, color: C.text2),
          ),
        ),
        if (s.behind > 0 && _incoming.isNotEmpty)
          row(
            Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
              Text.rich(
                TextSpan(children: [
                  const TextSpan(text: '받을 커밋 '),
                  TextSpan(text: '${s.behind}개', style: strong),
                  TextSpan(text: ' · ${_incoming.first.subject}${s.behind > 1 ? ' 외 ${s.behind - 1}개' : ''}'),
                  TextSpan(text: ' · ${_authors(_incoming)}'),
                ]),
                style: small,
              ),
              if (_showIncoming) ...[
                for (final c in _incoming) Text('${c.subject}  ·  ${c.author}', style: const TextStyle(fontSize: 13, color: C.muted)),
                if (_incoming.length < s.behind) Text('… 그 밖에 ${s.behind - _incoming.length}개', style: const TextStyle(fontSize: 13, color: C.muted)),
              ],
            ]),
            trailing: Btn(_showIncoming ? '접기' : '펼치기', small: true, ghost: true, onPressed: () => setState(() => _showIncoming = !_showIncoming)),
          ),
        if (s.changed > 0)
          row(Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
            Text.rich(
              TextSpan(children: [
                const TextSpan(text: '커밋 안 한 변경 '),
                TextSpan(text: '${s.changed}개', style: strong),
                if (s.files.isNotEmpty) TextSpan(text: ' · ${_names(s.files, s.changed)}', style: mono.copyWith(fontSize: 12.5)),
              ]),
              style: small,
            ),
            if (overlap.isNotEmpty)
              Text('받을 커밋과 같은 파일이 겹쳐요: ${overlap.take(3).join(', ')}${overlap.length > 3 ? ' 외 ${overlap.length - 3}개' : ''}',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.text)),
            const Text('커밋하지 않은 변경이 있으면 최신 코드를 받지 않아요. 커밋하거나 되돌린 뒤 눌러 주세요.', style: TextStyle(fontSize: 13, color: C.muted)),
          ])),
        if (widget.pull != null || _folder != null)
          row(Row(children: [
            if (widget.pull != null) Btn(_pulling ? '받는 중…' : '최신 코드 받기', onPressed: _pulling ? null : _pull),
            if (_folder != null) ...[
              if (widget.pull != null) const SizedBox(width: 8),
              Btn('폴더 열기', ghost: true, onPressed: _openFolder),
            ],
            const SizedBox(width: 14),
            if (_pulled case final r? when !_pulling)
              Expanded(
                child: Text(
                  r.outcome == ItemOutcome.ok ? r.message : '받지 않았어요 · ${r.message}',
                  style: TextStyle(fontSize: 13.5, color: r.outcome == ItemOutcome.ok ? C.text2 : C.muted),
                ),
              ),
          ])),
      ]),
    );
    final h = _history;
    final ci = widget.ci;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      comparePanel,
      const SizedBox(height: 16),
      // PR·CI 를 읽을 수 있으면 그래프와 한 칸으로 합친다(목업 6-1). 읽을 수 없으면 그래프만 둔다.
      if (ci != null && _folder != null)
        CiPanel(
          ci: ci,
          folder: _folder!,
          history: h,
          analysis: widget.ciFailure == null ? null : (c, p) => widget.ciFailure!(c, widget.projectId, _folder!, p),
        )
      else if (h != null)
        Panel(title: '브랜치 흐름', child: BranchGraph(history: h)),
    ]);
  }

  Future<void> _openFolder() async {
    try {
      await widget.openFolder(_folder!);
    } catch (_) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('폴더를 열지 못했어요')));
    }
  }

  /// 받을 커밋 작성자들. 처음 세 명까지, 더 있으면 `외 N명`.
  static String _authors(List<IncomingCommit> commits) {
    final names = {for (final c in commits) c.author}.toList();
    return names.length <= 3 ? names.join(', ') : '${names.take(3).join(', ')} 외 ${names.length - 3}명';
  }

  /// 변경 파일 이름 처음 세 개, 더 있으면 `외 N개`([total] 은 전체 변경 수).
  static String _names(List<String> files, int total) {
    final shown = files.take(3).join(', ');
    return total > 3 ? '$shown 외 ${total - 3}개' : shown;
  }
}

/// 제목 옆 브랜치 이름표. 이름이 길어도(`feature/…`) 머리 줄을 밀어내지 않게 폭을 제한하고 말줄임표를 붙인다.
class _BranchTag extends StatelessWidget {
  const _BranchTag(this.name);

  final String name;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 240),
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(color: C.headBg, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(6)),
          child: Center(widthFactor: 1, child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: C.text2))),
        ),
      );
}
