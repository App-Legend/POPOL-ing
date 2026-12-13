import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import 'ai_request.dart';
import 'analysis_history.dart';
import 'api_key_dialog.dart';
import 'api_key_status.dart';
import 'api_key_store.dart';
import 'code_check.dart';
import 'redact.dart';

/// 8. AI 검사 = 프로젝트별 코드 점검(AI-04, 목업 v2 7-1~7-5, #108).
///
/// 왼쪽 프로젝트 목록에서 고르면, 기준 6개마다 `좋음`·`주의`·`위험`(볼 것이 없으면 `확인 못 함`)과 이유·고칠 방법·"앱이 확인" 줄·근거를 보여 준다.
/// 점수는 쓰지 않는다. 결과는 [store] 에 프로젝트마다 마지막 하나만 둔다.
class CodeCheckScreen extends StatefulWidget {
  const CodeCheckScreen({
    super.key,
    required this.projects,
    required this.keys,
    required this.client,
    required this.store,
    this.source,
    this.checkKey,
    this.history,
    this.envSecrets,
    this.clock,
  });

  final ProjectRepository projects;
  final ApiKeyStore keys;
  final LlmClient client;
  final CodeCheckStore store;

  /// 보낼 파일·"앱이 확인" 줄. C 의 규칙 검사(#107)가 붙기 전에는 null 이고, 그동안은 검사를 시작할 수 없다.
  final CodeCheckSource? source;
  final ApiKeyCheck? checkKey;

  /// AI 분석 기록(원인 분석·AI 요약·CI 원인). [검사 기록 지우기]가 그 프로젝트의 기록도 함께 지운다(#222). 없으면 검사 결과만.
  final AnalysisHistory? history;

  /// 그 프로젝트 `.env` 값(#225). 값이 든 줄을 가린다. 없으면 API 키와 줄 모양으로만 가린다.
  final ProjectSecrets? envSecrets;

  final DateTime Function()? clock;

  @override
  State<CodeCheckScreen> createState() => _CodeCheckScreenState();
}

enum _Filter {
  all('전체'),
  checked('검사함'),
  unchecked('검사 전');

  const _Filter(this.label);

  final String label;
}

const _notSent = '.env처럼 비밀값만 담은 파일, API 키, node_modules·build 폴더, 고르지 않은 나머지 파일, 도구 설치 경로, 커밋 작성자 이름·이메일';
const _sendNote = '코드 파일은 앱이 규칙으로 최대 5개까지 골라요. README·앱이 아는 실행 정보·최근 커밋 제목(30개까지)도 함께 보내요. 비밀값처럼 보이는 줄은 ●●●로 바꿔 보내요.';
const _working = '보통 20초 안에 끝나요. 그동안 다른 일을 해도 돼요.';

class _CodeCheckScreenState extends State<CodeCheckScreen> {
  List<Project>? _projects;
  Map<String, CodeCheckResult> _results = const {};
  var _filter = _Filter.all;
  String? _selected;

  /// 목록 높이를 오른쪽 상세와 맞추려고 잰다. 목록은 그 안에서 스크롤한다.
  final _listScroll = ScrollController();

  /// 손으로 펴거나 접은 기준. 없으면 `위험`만 펴 둔다.
  final _opened = <CheckCriterion, bool>{};
  late final StreamSubscription<List<Project>> _sub;

  /// 고른 프로젝트의 "앱이 확인" 줄.
  Future<Map<CheckCriterion, List<AppFinding>>>? _findings;

  /// 고른 프로젝트에서 보낼 파일. 하나도 없으면 [AI 검사 시작] 대신 안내를 보여 준다.
  Future<List<CodeCheckFile>>? _files;

  /// 마지막으로 보낸 글. 답을 읽을 때 보낸 파일 목록을 같이 남긴다.
  /// 프로젝트마다 마지막으로 보낼 내용. 검사 중에 다른 프로젝트를 눌러도 답을 제 프로젝트 것으로 읽는다.
  final _sentFor = <String, PreparedCheck>{};

  /// 지금 AI 가 검사하고 있는 프로젝트. 다른 프로젝트를 눌러도 검사는 이어서 하고, 돌아오면 검사 중으로 보인다.
  /// 값은 그 검사를 보낸 카드([_cardOf]). 카드가 새로 만들어진 뒤 예전 카드의 검사가 끝나도 새 검사를 끝난 것으로 보지 않는다(#346).
  final _running = <String, String>{};

  /// 지금 화면에 떠 있으면서 직접 검사를 보낸 카드([_cardOf]). 다른 프로젝트를 누르면 비운다.
  String? _sender;

  /// 프로젝트마다 기록을 지운 횟수. 검사 화면([AiRequestView])을 처음 상태로 다시 만들고, 지우기 전에 보낸 검사의 답을 버리는 데 쓴다.
  final _cleared = <String, int>{};

  /// 키를 저장하거나 지울 때마다 올려, 검사 카드가 키 상태를 처음부터 다시 읽게 한다.
  var _keyEpoch = 0;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  /// 프로젝트 [id] 의 검사 카드 이름. 기록을 지우거나 키를 바꾸면 새 카드가 된다.
  String _cardOf(String id) => '$id-${_cleared[id] ?? 0}-$_keyEpoch';

  @override
  void initState() {
    super.initState();
    _sub = widget.projects.watchProjects().listen((p) => setState(() {
          _projects = p;
          if (_selected == null || !p.any((x) => x.id == _selected)) _select(p.isEmpty ? null : p.first.id);
        }));
    widget.store.load().then((r) {
      if (mounted) setState(() => _results = r);
    });
  }

  @override
  void dispose() {
    _sub.cancel();
    _listScroll.dispose();
    super.dispose();
  }

  void _select(String? id) {
    _selected = id;
    _sender = null;
    _opened.clear();
    // 고를 때마다 새로 훑는다(그사이 파일이 바뀌었을 수 있어서). 보여 준 줄·보낼 파일은 같은 한 번의 결과다.
    if (id != null) widget.source?.forget(id);
    _findings = id == null ? null : widget.source?.appFindings(id).catchError((Object _) => <CheckCriterion, List<AppFinding>>{});
    _files = id == null ? null : widget.source?.filesToSend(id).catchError((Object _) => <CodeCheckFile>[]);
  }

  Future<String> _content(String projectId) async {
    final source = widget.source!;
    final extras = await source.extras(projectId).catchError((Object _) => const CheckExtras());
    final prepared = prepareCodeCheck(
      await source.filesToSend(projectId),
      await (_findings ?? Future.value(const <CheckCriterion, List<AppFinding>>{})),
      readme: extras.readme,
      runInfo: extras.runInfo,
      commits: extras.commits,
      secrets: [?await widget.keys.read(), ...await envValuesOf(widget.envSecrets, projectId)],
      hideLines: await source.hiddenLines(projectId),
    );
    _sentFor[projectId] = prepared;
    // 확인 창 미리보기 맨 위에 보낼 것과 가린 곳을 보여 준다(기획서 §9 "AI 검사 보내기 확인").
    return [
      '[보낼 파일 ${prepared.files.length}개] ${prepared.files.join(', ')}',
      '[README] ${prepared.readme ?? '없음'}',
      '[커밋 ${prepared.commits.length}개]',
      '[가린 비밀값 ${prepared.hiddenAt.length}곳] ${prepared.hiddenAt.isEmpty ? '없음' : prepared.hiddenAt.join(', ')}',
      prepared.prompt,
    ].join('\n');
  }

  Future<void> _saved(CodeCheckResult result) async {
    if (mounted) setState(() => _results = {..._results, result.projectId: result});
    await widget.store.save(result);
  }

  /// [검사 기록 지우기](#222): 지울 것과 그대로 둘 것을 보여 주고 확인받은 뒤 지운다. 프로젝트 폴더는 건드리지 않는다.
  Future<void> _clear(Project p, CodeCheckResult r) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final history = widget.history;
    var analyses = 0;
    try {
      analyses = await history?.count(p.id) ?? 0;
    } on Object {
      // 기록 파일을 못 읽으면 개수 없이 묻는다
    }
    if (!mounted || !await _confirmClear(p, r, analyses)) return;
    // 검사 중이면 [검사 취소]와 같게 그 답은 버린다. 지운 뒤에 온 답이 저장돼 기록이 되살아나지 않게(#346).
    setState(() {
      _results = {..._results}..remove(p.id);
      _cleared[p.id] = (_cleared[p.id] ?? 0) + 1;
      _running.remove(p.id);
    });
    await widget.store.remove(p.id);
    if (!mounted) return;
    try {
      await history?.removeProject(p.id);
    } on Object {
      messenger?.showSnackBar(const SnackBar(content: Text('AI 검사 결과는 지웠지만 분석 기록은 지우지 못했어요. 다시 시도해 주세요.')));
      return;
    }
    messenger?.showSnackBar(const SnackBar(content: Text('기록을 지웠어요.')));
  }

  Future<bool> _confirmClear(Project p, CodeCheckResult r, int analyses) async {
    const body = TextStyle(fontSize: 14, color: C.text2, height: 1.6);
    const head = TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.text2);
    return await showDialog<bool>(
          context: context,
          builder: (c) => Dialog(
            child: DialogBody('${p.name}의 AI 검사 기록을 지울까요?', [
              const Text('지우는 것', style: head),
              Text('· AI 검사 결과(${_when(r.at)} · ${r.countsLabel})', style: body),
              if (analyses > 0) Text('· 이 프로젝트의 AI 분석 기록 $analyses건(원인 분석·AI 요약·CI 원인)', style: body),
              const Text('그대로 두는 것', style: head),
              const Text('· 프로젝트 폴더와 설정 파일은 그대로예요. 다른 프로젝트의 기록도 그대로예요.', style: body),
              Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
                // 기본(Enter) 포커스는 [취소]. 기록을 실수로 지우지 않게 한다.
                OutlinedButton(autofocus: true, onPressed: () => closeDialog(c, false), child: const Text('취소')),
                FilledButton(onPressed: () => closeDialog(c, true), child: const Text('기록 지우기')),
              ]),
            ]),
          ),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    final projects = _projects;
    return AppPage(
      crumbs: const [('AI 검사', null)],
      children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 16, children: [
          const Expanded(
            flex: 2,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
              Text('AI 검사', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
            ]),
          ),
          Expanded(flex: 3, child: ApiKeyStatus(keys: widget.keys, client: widget.client, checkKey: widget.checkKey, alignEnd: true, onChanged: () => setState(() => _keyEpoch++))),
        ]),
        if (projects == null)
          const Loading('프로젝트를 불러오는 중이에요…', 36, true)
        else if (projects.isEmpty)
          Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const Text('등록한 프로젝트가 없어요. 내 프로젝트에서 먼저 추가해 주세요.', style: TextStyle(fontSize: 14, color: C.muted)),
            Btn('내 프로젝트로 가기', small: true, onPressed: () => go(context, '/home')),
          ])
        else
          Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 20, children: [
            SizedBox(width: 280, child: _list(projects)),
            Expanded(child: _detail(projects.firstWhere((p) => p.id == _selected, orElse: () => projects.first))),
          ]),
      ],
    );
  }

  Widget _list(List<Project> projects) {
    final shown = [
      for (final p in projects)
        if (switch (_filter) {
          _Filter.all => true,
          _Filter.checked => _results.containsKey(p.id),
          _Filter.unchecked => !_results.containsKey(p.id),
        })
          p,
    ];
    // 왼쪽 목록은 창 높이로 정한 고정 높이다. 오른쪽 상세가 펼쳐지거나 접혀도 따라 변하지 않는다.
    final listHeight = (MediaQuery.sizeOf(context).height - 320).clamp(300.0, 720.0);
    return Panel(
      title: '프로젝트',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
        Wrap(spacing: 6, children: [
          for (final f in _Filter.values) ChoiceChip(label: Text(f.label), selected: _filter == f, showCheckmark: false, onSelected: (_) => setState(() => _filter = f)),
        ]),
        if (shown.isEmpty)
          const Text('조건에 맞는 프로젝트가 없어요.', style: TextStyle(fontSize: 13, color: C.muted))
        else
          SizedBox(
            height: listHeight,
            child: Scrollbar(
              controller: _listScroll,
              thumbVisibility: true,
              child: ListView.separated(
                controller: _listScroll,
                key: const Key('check-list'),
                padding: const EdgeInsets.only(right: 10),
                itemCount: shown.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (_, i) => _row(shown[i]),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _row(Project p) {
    final r = _results[p.id];
    final on = p.id == _selected;
    return Material(
      color: on ? const Color(0xFFECF1FF) : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        key: ValueKey('check-row-${p.id}'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _select(p.id)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
            Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            Text(r == null ? '검사 기록 없음 · 검사 전' : '${_when(r.at)} · ${r.countsLabel}', style: const TextStyle(fontSize: 12, color: C.text2)),
            if (r != null) Text(r.mostUrgent, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: C.muted)),
          ]),
        ),
      ),
    );
  }

  Widget _detail(Project p) {
    final r = _results[p.id];
    const muted = TextStyle(fontSize: 13, color: C.muted, height: 1.6);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Flexible(child: Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
        const SizedBox(width: 14),
        Btn('프로젝트 열기', key: const Key('open-project'), primary: true, icon: Icons.play_arrow, onPressed: () => Navigator.pushNamed(context, '/dashboard', arguments: p.id)),
      ]),
      if (widget.source == null)
        Notice(
          bg: C.headBg,
          border: C.border,
          icon: Icons.hourglass_empty,
          iconColor: C.muted,
          child: const Text('보낼 파일을 고르는 규칙 검사가 아직 준비 중이라 AI 검사를 시작할 수 없어요. 준비되면 이 자리에 [AI 검사 시작]이 생겨요.', style: TextStyle(fontSize: 14, height: 1.6)),
        )
      else
        FutureBuilder<List<CodeCheckFile>>(
          future: _files,
          builder: (context, snap) => switch (snap.data) {
            null => const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('보낼 파일을 고르는 중이에요…', style: muted)),
            [] => Notice(
                bg: C.headBg,
                border: C.border,
                icon: Icons.folder_off_outlined,
                iconColor: C.muted,
                child: const Text('보낼 코드 파일을 찾지 못해 AI 검사를 할 수 없어요. 프로젝트 폴더가 그대로 있는지 확인해 주세요.', style: TextStyle(fontSize: 14, height: 1.6)),
              ),
            _ => const SizedBox.shrink(), // 시작·다시 검사는 맨 아래 오른쪽
          },
        ),
      FutureBuilder<Map<CheckCriterion, List<AppFinding>>>(
        future: _findings,
        builder: (context, snap) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
          for (final c in CheckCriterion.values)
            _criterion(c, r?.results.where((x) => x.criterion == c).firstOrNull, snap.data?[c] ?? const []),
        ]),
      ),
      if (r != null) Text('${_when(r.at)} 검사', key: const Key('check-time'), style: const TextStyle(fontSize: 13, color: C.text2)),
      if (r != null && !r.legacy) Text('보낸 것: ${r.sentLabel}', style: mono.copyWith(fontSize: 12, color: C.text2)),
      // [검사 기록 지우기]는 왼쪽, [AI 검사 시작]·[다시 검사]는 오른쪽
      Row(crossAxisAlignment: CrossAxisAlignment.end, spacing: 16, children: [
        if (r != null) Btn('검사 기록 지우기', onPressed: () => _clear(p, r)),
        Expanded(
          child: widget.source == null
              ? const SizedBox.shrink()
              : FutureBuilder<List<CodeCheckFile>>(
                  future: _files,
                  builder: (context, snap) => (snap.data?.isNotEmpty ?? false) ? _startOrWait(p, r) : const SizedBox.shrink(),
                ),
        ),
      ]),
    ]);
  }

  /// 검사는 한 번에 한 프로젝트만. 다른 프로젝트를 검사하는 중이면 시작 버튼을 막고 무엇을 기다리는지 알린다.
  Widget _startOrWait(Project p, CodeCheckResult? r) {
    final other = _running.keys.where((id) => id != p.id).firstOrNull;
    if (other == null) return _requestView(p, r);
    final name = _projects?.where((x) => x.id == other).firstOrNull?.name ?? '다른 프로젝트';
    return Column(crossAxisAlignment: CrossAxisAlignment.end, spacing: 8, children: [
      Text('$name 검사가 끝나면 검사할 수 있어요.', key: const Key('check-busy'), style: const TextStyle(fontSize: 13, color: C.text2)),
      Btn(r == null || r.legacy ? 'AI 검사 시작' : '다시 검사', primary: true, onPressed: null),
    ]);
  }

  /// [AI 검사 시작] → 확인 창 → 검사 중 → 결과.
  Widget _requestView(Project p, CodeCheckResult? r) {
    final card = _cardOf(p.id);
    final cleared = _cleared[p.id];
    final elsewhere = _running.containsKey(p.id) && _sender != card; // 이 카드가 보낸 것이 아닌 검사가 돌고 있다
    return AiRequestView<CodeCheckResult>(
          key: ValueKey('check-$card-$elsewhere'),
          alreadyRunning: elsewhere,
          client: widget.client,
          keys: widget.keys,
          requestName: 'AI 코드 점검',
          content: () => _content(p.id),
          parse: (reply) => parseCodeCheck(reply, projectId: p.id, at: _now(), model: widget.client.modelName, sent: _sentFor[p.id]!),
          done: (context, result, again) => Align(alignment: Alignment.centerRight, child: Btn('다시 검사', onPressed: again)),
          startLabel: r == null || r.legacy ? 'AI 검사 시작' : '다시 검사',
          againLabel: r == null || r.legacy ? 'AI 검사 시작' : '다시 검사', // 저장된 결과가 없거나 예전 방식이면 다시가 아니라 처음 시작
          system: codeCheckSystem,
          notes: const [_sendNote],
          notSent: _notSent,
          workingText: _working,
          cancelLabel: '검사 취소',
          checkKey: widget.checkKey,
          warnMissingKeyOnStart: true,
          keepAfterLeave: true,
          onSent: () {
            _running[p.id] = card;
            _sender = card;
          },
          onFinished: () {
            if (_running[p.id] == card) _running.remove(p.id);
            if (mounted) setState(() {});
          },
          onDone: (result) {
            if (_cleared[p.id] == cleared) _saved(result); // 그 사이 기록을 지웠으면 버린다
          },
        );
  }

  /// 기준 하나. 이유가 `있음` 질문에서 왔으면 그 질문 줄에만 쓰고 머리에는 다시 쓰지 않는다. 질문 답이 없는 예전 결과는 이유·고칠 방법·근거를 그대로 보인다.
  Widget _criterion(CheckCriterion c, CriterionResult? r, List<AppFinding> findings) {
    const small = TextStyle(fontSize: 13, color: C.text2, height: 1.5);
    final evidenceStyle = mono.copyWith(fontSize: 12, color: C.text2);
    final found = [for (final a in r?.answers ?? const <QuestionResult>[]) if (a.answer == QuestionAnswer.found) a];
    final fromAnswer = r != null && found.any((a) => (a.reason ?? a.question.text) == r.reason);
    Widget answer(QuestionResult a) => Column(
          key: ValueKey('answer-${a.question.name}'),
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 2,
          children: [
            Text(a.reason ?? a.question.text, style: const TextStyle(fontSize: 14, height: 1.5)),
            Text('${a.question.ifFound == CheckLevel.danger ? '왜 위험한가요' : '왜 문제인가요'} · ${a.question.risk}', style: small),
            if (a.fix case final fix?) Text('고칠 방법 · $fix', style: small),
            Text('근거 · ${a.evidence.join(', ')}', style: evidenceStyle),
          ],
        );
    final (label, tone) = switch (r?.level) {
      null => ('검사 전', C.idle),
      CheckLevel.danger => ('위험', C.bad),
      CheckLevel.caution => ('주의', C.warn),
      CheckLevel.good => ('좋음', C.ok),
      CheckLevel.unchecked => ('확인 못 함', C.idle),
    };
    final open = _opened[c] ?? r?.level == CheckLevel.danger;
    return Container(
      key: ValueKey('criterion-${c.name}'),
      decoration: BoxDecoration(color: C.surface, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          button: true,
          expanded: open,
          label: '${c.label} $label ${open ? '접기' : '펼치기'}',
          excludeSemantics: true,
          child: InkWell(
            key: ValueKey('criterion-head-${c.name}'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _opened[c] = !open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(spacing: 10, children: [
                Expanded(child: Text(c.label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700))),
                StatusChip(label, tone),
                Icon(open ? Icons.expand_less : Icons.expand_more, size: 20, color: C.muted),
              ]),
            ),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
              if (r != null && !fromAnswer) ...[
                Text(r.reason, style: const TextStyle(fontSize: 14, height: 1.5)),
                if (r.fix case final fix?) Text('고칠 방법 · $fix', style: small),
              ],
              for (final a in found) answer(a),
              if (c.appChecks)
                Text(findings.isEmpty ? '앱이 확인 · 아직 규칙 검사 결과가 없어요' : '앱이 확인 · ${findings.map((f) => f.text).join(' · ')}', style: small),
              for (final f in findings)
                if (f.level != CheckLevel.good && f.why != null) Text('${f.level == CheckLevel.danger ? '왜 위험한가요' : '왜 문제인가요'} · ${f.text} — ${f.why}', style: small),
              if (r != null && !fromAnswer && r.evidence.isNotEmpty) Text('근거 · ${r.evidence.join(', ')}', style: evidenceStyle),
              // 확인 못 함 상태면 이유가 이미 같은 말이라 개수 줄을 또 쓰지 않는다
              if (r != null && r.level != CheckLevel.unchecked && r.uncheckedCount > 0) Text('보낸 파일에서 볼 곳이 없어 확인 못 한 질문 ${r.uncheckedCount}개', style: small),
              if (r == null && !c.appChecks) const Text('AI 검사를 하면 여기에 이유와 근거가 나와요.', style: small),
            ]),
          ),
      ]),
    );
  }

  static String _when(DateTime t) => '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}
