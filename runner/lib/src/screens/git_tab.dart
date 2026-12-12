import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../git/git_adapter.dart';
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
  List<IncomingCommit> _incoming = const [];
  Set<String> _incomingFiles = const {};
  DateTime? _fetchedAt;
  var _showIncoming = false;
  String? _folder;
  var _loaded = false;
  var _pulling = false;
  var _refreshing = false;

  /// 마지막 새로고침에서 원격 확인(fetch)이 실패했다. 오프라인이면 숫자가 옛것일 수 있다.
  var _fetchFailed = false;

  /// PR·CI 패널에 다시 읽으라고 알리는 신호.
  final _refreshCi = ValueNotifier<int>(0);

  /// 터미널·편집기에 다녀오면 브랜치·커밋을 다시 읽는다(원격 접속 없이, #268).
  late final AppLifecycleListener _lifecycle;
  var _read = 0;

  @override
  void dispose() {
    _lifecycle.dispose();
    _refreshCi.dispose();
    super.dispose();
  }
  PullResult? _pulled;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _load);
    _load();
  }

  Future<void> _load() async {
    final read = ++_read;
    try {
      final p = await widget.projects.getProject(widget.projectId);
      final folder = GitAdapter.repositoryFolder(p.folderPath); // 프로젝트 폴더 바로 아래 저장소일 수 있다
      final (s, h, incoming, incomingFiles, fetchedAt) = await (
        widget.git.status(folder),
        widget.git.history(folder),
        widget.git.incoming(folder),
        widget.git.incomingFiles(folder),
        widget.git.fetchedAt(folder),
      ).wait;
      if (mounted && read == _read) { // 늦게 끝난 옛 확인이 새 결과를 덮지 않게
        setState(() {
          _status = s;
          _history = h;
          _incoming = incoming;
          _incomingFiles = incomingFiles;
          _fetchedAt = fetchedAt;
          _folder = folder;
        });
      }
    } catch (_) {
      // 읽지 못하면 저장소가 아닌 것처럼 보인다
    }
    if (mounted) setState(() => _loaded = true);
  }

  /// 원격을 한 번 확인(fetch)하고 다시 읽는다. 작업 중인 파일은 바뀌지 않는다.
  Future<void> _refresh() async {
    final folder = _folder;
    if (folder == null || _refreshing) return;
    setState(() => _refreshing = true);
    final fetched = await widget.git.fetch(folder);
    await _load();
    if (!mounted) return; // 새로고침 중 탭을 벗어나면 버려진 위젯의 신호를 건드리지 않는다
    _refreshCi.value++;
    setState(() {
      _refreshing = false;
      _fetchFailed = !fetched;
    });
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
        _pulled = r ?? const PullResult(outcome: ItemOutcome.skipped, message: 'Git 저장소 아님');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const Loading('Git 정보를 불러오는 중이에요…');
    final s = _status;
    if (s == null) return const Text('Git 저장소 아님', style: TextStyle(color: C.muted));
    const strong = TextStyle(fontWeight: FontWeight.w700, color: C.text);
    const small = TextStyle(fontSize: 13.5, color: C.text2);
    final compare = s.upstream == null
        ? const TextSpan(text: '비교할 원격 브랜치 없음')
        : s.behind > 0
            ? TextSpan(children: [TextSpan(text: '원격(${s.upstream})보다 '), TextSpan(text: '${s.behind}커밋 뒤처짐', style: strong)])
            : TextSpan(text: '원격(${s.upstream})과 동일');
    final fetchedAt = _fetchedAt;
    final overlap = [for (final f in s.files) if (_incomingFiles.contains(f)) f];
    // 받을 수 없는 이유(없으면 받을 수 있다). 버튼 왼쪽에 짧게 보인다.
    final pullBlock = s.upstream == null
        ? '비교할 원격 브랜치 없음'
        : s.changed > 0
            ? '커밋 안 한 변경 ${s.changed}건${overlap.isNotEmpty ? ' · 받을 커밋과 파일 ${overlap.length}개 겹침(충돌 가능)' : ''}'
            : s.behind == 0
                ? '받을 커밋 없음'
                : null;
    Widget row(Widget child, {Widget? trailing, bool top = false}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.divider))),
          child: trailing == null ? child : Row(spacing: 12, crossAxisAlignment: top ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [Expanded(child: child), trailing]),
        );
    final comparePanel = Panel(
      title: '원격과 비교',
      titleAction: _BranchTag(s.branch ?? '브랜치 없음'),
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // 한눈에 보이게: 큰 숫자 칸 3개, 아래에 한 줄 요약
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
            Row(spacing: 10, children: [
              _Stat('받을 커밋', s.upstream == null ? '-' : '${s.behind}', hot: s.behind > 0),
              _Stat('커밋 안 한 변경', '${s.changed}', hot: s.changed > 0),
              _Stat(
                '마지막 확인',
                fetchedAt == null ? '확인 전' : fetchedLabel(fetchedAt, DateTime.now()).replaceAll(' 확인', ''),
                small: true,
              ),
            ]),
            Text.rich(compare, style: const TextStyle(fontSize: 14.5, color: C.text2)),
            if (_fetchFailed) const OfflineNotice(size: 44, detail: '원격 확인 실패 · 위 숫자는 이전 확인 기준'),
          ]),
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
            top: true, // 펼치면 목록이 길어져, 가운데에 두면 버튼이 목록 중간에 떠 보인다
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
              Text('받을 커밋과 겹치는 파일: ${overlap.take(3).join(', ')}${overlap.length > 3 ? ' 외 ${overlap.length - 3}개' : ''}',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.text)),
          ])),
        if (widget.pull != null)
          row(Row(children: [
            if (_pulled case final r? when !_pulling)
              Expanded(
                child: Text(
                  r.outcome == ItemOutcome.ok ? r.message : '받지 않음 · ${r.message}',
                  style: TextStyle(fontSize: 13.5, color: r.outcome == ItemOutcome.ok ? C.text2 : C.muted),
                ),
              )
            else if (pullBlock != null)
              Expanded(child: Text(pullBlock, style: const TextStyle(fontSize: 13.5, color: C.muted)))
            else
              const Spacer(),
            const SizedBox(width: 14),
            Btn(_pulling ? '받는 중…' : '최신 코드 받기', primary: true, onPressed: _pulling || pullBlock != null ? null : _pull),
          ])),
      ]),
    );
    final h = _history;
    final ci = widget.ci;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // 패널 밖 맨 위 오른쪽: Git 탭 전체(원격 확인·상태·브랜치·PR·CI)를 다시 읽는다. 패널 안에 두면 그 패널만 새로고침되는 것처럼 보인다
      Align(
        alignment: Alignment.centerRight,
        child: _refreshing
            ? const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [RunnerLoader(size: 28), Text('새로고침 중', style: TextStyle(fontSize: 13.5, color: C.text2))]),
              )
            : Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Btn('새로고침', key: const ValueKey('git-refresh'), small: true, icon: Icons.refresh, onPressed: _folder == null ? null : _refresh),
              ),
      ),
      comparePanel,
      const SizedBox(height: 16),
      // PR·CI 를 읽을 수 있으면 그래프와 한 칸으로 합친다(목업 6-1). 읽을 수 없으면 그래프만 둔다.
      if (ci != null && _folder != null)
        CiPanel(
          ci: ci,
          folder: _folder!,
          history: h,
          refresh: _refreshCi,
          analysis: widget.ciFailure == null ? null : (c, p) => widget.ciFailure!(c, widget.projectId, _folder!, p),
        )
      else if (h != null)
        Panel(title: '브랜치 흐름', child: BranchGraph(history: h)),
    ]);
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

/// 원격과 비교 카드의 숫자 칸: 큰 숫자(또는 [small] 이면 짧은 글)와 아래 이름. [hot] 이면 눈에 띄게(색만이 아니라 굵기로도).
class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, {this.hot = false, this.small = false});

  final String label;
  final String value;
  final bool hot;
  final bool small;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(color: hot ? C.warn.$1 : C.headBg, border: Border.all(color: hot ? C.warn.$1 : C.border), borderRadius: BorderRadius.circular(10)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
            Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: small ? 17 : 26, height: 1.2, fontWeight: FontWeight.w800, color: hot ? C.warn.$2 : C.text)),
            Text(label, style: const TextStyle(fontSize: 12.5, color: C.text2)),
          ]),
        ),
      );
}
