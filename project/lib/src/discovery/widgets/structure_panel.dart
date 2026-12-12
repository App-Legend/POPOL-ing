import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../../fold_button.dart';
import '../setup_controller.dart';
import '../skipped_note.dart';
import 'ai_busy.dart';

/// 설정 탭 맨 위 "프로젝트 구조" 패널(FR-23). 구성·DB·외부 연결·API·CI/CD 를 근거와 함께 보여 준다.
class StructurePanel extends StatefulWidget {
  const StructurePanel({super.key, required this.project, required this.store, required this.controller, this.ai});

  final Project project;
  final ProjectAnalysisStore store;
  final SetupController controller;

  /// AI-01. 없으면 [AI로 더 파악하기] 를 숨긴다.
  final AiProjectAnalyzer? ai;

  /// 한 번에 보여 줄 API 줄 수.
  static const maxApiLines = 20;

  @override
  State<StructurePanel> createState() => _StructurePanelState();
}

class _StructurePanelState extends State<StructurePanel> {
  ProjectAnalysis? _a;
  var _loaded = false;
  late final StreamSubscription<String> _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = widget.store.changes.where((id) => id == widget.project.id).listen((_) => _load());
  }

  Future<void> _load() async {
    final a = await widget.store.get(widget.project.id);
    if (mounted) {
      setState(() {
        _a = a;
        _loaded = true;
      });
    }
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  /// AI 가 도는 동안 버튼 자리에 로딩을 보인다.
  bool _aiBusy = false;

  Future<void> _ai(ProjectAnalysis base) async {
    if (_aiBusy) return;
    setState(() => _aiBusy = true);
    try {
      final r = await widget.ai!.analyze(context, widget.project.folderPath, base);
      if (r != null) await widget.controller.merge(widget.project, r);
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  /// 접었는지. 접으면 제목 줄과 버튼만 보인다.
  bool _folded = false;

  /// [다시 분석]을 누른 뒤 무엇이 바뀌었는지. 분석 시각 옆에 붙인다. 분석 결과는 누르면 바로 저장돼서 따로 저장 버튼이 없다.
  String? _changeNote;
  bool _reanalyzing = false;

  Future<void> _reanalyze() async {
    if (_reanalyzing) return;
    final before = _a;
    setState(() => _reanalyzing = true);
    try {
      await widget.controller.analyze(widget.project);
      final after = await widget.store.get(widget.project.id);
      // 분석 시각이 그대로면 분석하지 못한 것(실패 안내는 컨트롤러가 띄운다)이라 "바뀐 것 없음"으로 보이지 않는다
      if (mounted && before != null && after != null && after.analyzedAt != before.analyzedAt) setState(() => _changeNote = changeNote(before, after));
    } finally {
      if (mounted) setState(() => _reanalyzing = false);
    }
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _when(DateTime t) => '${t.month}/${t.day} ${_two(t.hour)}:${_two(t.minute)}';
  static String _role(PartRole r) => switch (r) { PartRole.frontend => '프론트엔드', PartRole.backend => '백엔드', PartRole.app => '앱', PartRole.other => '기타' };
  /// 실행할 부분(기타 제외)인데 그 폴더를 실행하는 항목이 없다. Docker 가 빌드하는 폴더는 폴더 이름의 Compose 항목이 있으면 있는 것으로 본다.
  /// 분석이 찾은 항목뿐 아니라 popoling.yaml 에 직접 적은 항목도 본다(분석이 못 찾는 일반 스크립트를 사용자가 직접 더한 경우).
  bool _hasNoService(ProjectAnalysis a, ProjectPart p) {
    String norm(String path) => path.replaceFirst(RegExp(r'^\./'), '').replaceFirst(RegExp(r'/$'), '');
    bool runs(ServiceConfig s) => s is ProcessService ? norm(s.cwd) == norm(p.path) : s is ComposeService && s.id == p.path.split('/').last;
    return p.role != PartRole.other && !a.services.any(runs) && !(widget.project.config?.services.any(runs) ?? false);
  }
  static String _folder(String path) => path == '.' ? '맨 위 폴더' : '$path/';

  @override
  Widget build(BuildContext context) {
    final a = _a;
    if (!_loaded) return const Loading('구조를 불러오는 중이에요…');
    const small = TextStyle(fontSize: 13.5, color: C.text2);
    const none = Text('찾지 못했어요', style: small);
    Widget lines(List<String> l) => Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [for (final s in l) Text(s, style: small)]);
    // 찾은 것은 진하게, 근거 파일은 아래 줄에 칩으로 따로 빼서 "무엇을"과 "어디서 보고"가 한눈에 나뉘게 한다
    Widget item(String head, {Iterable<String> evidence = const []}) => Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 5, children: [
          Text(head, style: const TextStyle(fontSize: 13.5, color: C.text, fontWeight: FontWeight.w500)),
          if (evidence.isNotEmpty)
            Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              const Text('근거', style: TextStyle(fontSize: 12, color: C.muted)),
              for (final e in evidence) _Chip(e, icon: Icons.description_outlined, tooltip: '이 파일을 보고 찾았어요'),
            ]),
        ]);
    Widget items(List<Widget> l) => Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: l);
    Widget found(FoundThing f) => item(f.name, evidence: [for (final e in f.evidence) '$e']);
    if (a == null) {
      return Panel(
        title: '프로젝트 구조',
        actions: [Btn('분석하기', small: true, onPressed: () => widget.controller.analyze(widget.project))],
        child: const Text('아직 분석하지 않았어요. [분석하기]를 누르면 구조와 실행 방법을 찾아봐요', style: small),
      );
    }
    final source = a.sources.contains(AnalysisSource.ai) ? (a.sources.contains(AnalysisSource.rules) ? '규칙 + AI' : 'AI') : '규칙';
    return Panel(
      title: '프로젝트 구조',
      subtitle: ['분석: ${_when(a.analyzedAt)}', source, ?_changeNote].join(' · '),
      actions: [
        Btn('다시 분석', small: true, onPressed: _reanalyzing ? null : _reanalyze),
        if (widget.ai != null) _aiBusy ? const AiBusy() : Btn('AI로 더 파악하기', small: true, primary: true, onPressed: () => _ai(a)),
        FoldButton(key: const ValueKey('fold-structure'), folded: _folded, onPressed: () => setState(() => _folded = !_folded)),
      ],
      padding: _folded ? foldedPadding : const EdgeInsets.all(20),
      // 넓으면 2단(왼쪽 구성·DB·외부 연결, 오른쪽 API·CI/CD)으로 둬서 왼쪽에만 몰리지 않게 한다. 설정 탭 소개 패널과 같은 기준 폭
      child: _folded ? foldedBody : LayoutBuilder(builder: (context, box) {
        final others = [for (final p in a.parts) if (p.role == PartRole.other) p];
        final left = <(String, Widget)>[
          (
            '구성',
            a.parts.isEmpty
                ? none
                : items([
                    for (final p in a.parts.where((p) => p.role != PartRole.other || others.length < 2))
                      item([_role(p.role), _folder(p.path), if (p.stack.isNotEmpty) p.stack.join(', '), if (_hasNoService(a, p)) '실행 방법 모름'].join(' · '),
                          evidence: ['${p.evidence}']),
                    // 여러 패키지로 나눈 저장소는 실행하지 않는 폴더(라이브러리 등)가 많아 한 줄씩 두면 길어진다. 폴더 칩으로 묶고 근거는 칩에 마우스를 올리면 보인다
                    if (others.length >= 2)
                      Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 5, children: [
                        Text('기타 ${others.length}개 · 실행하지 않는 폴더(라이브러리 등)',
                            style: const TextStyle(fontSize: 13.5, color: C.text, fontWeight: FontWeight.w500)),
                        Wrap(spacing: 6, runSpacing: 4, children: [
                          for (final p in others) _Chip(_folder(p.path), icon: Icons.folder_outlined, tooltip: '근거 ${p.evidence}'),
                        ]),
                      ]),
                  ]),
          ),
          ('DB', a.databases.isEmpty ? none : items([for (final d in a.databases) found(d)])),
          if (skippedNote(a) case final note?) ('뺀 항목', Text(note, style: small)),
          ('외부 연결', a.externals.isEmpty ? none : items([for (final e in a.externals) found(e)])),
        ];
        final right = <(String, Widget)>[
          (
            'API',
            a.apis.isEmpty
                ? const Text('API 목록은 [AI로 더 파악하기]로 찾을 수 있어요', style: small)
                : items([
                    lines([
                      for (final r in a.apis.take(StructurePanel.maxApiLines)) '${r.method} ${r.path}',
                      if (a.apis.length > StructurePanel.maxApiLines) '외 ${a.apis.length - StructurePanel.maxApiLines}개',
                    ]),
                    item('API ${a.apis.length}개', evidence: {for (final r in a.apis) r.evidence.path}),
                  ]),
          ),
          // 워크플로가 없으면(12/10 이전 분석도) 줄을 두지 않는다. 구조 탭과 같다
          if (a.pipelines.isNotEmpty) ('CI/CD', items([for (final p in a.pipelines) item(pipelineLine(p), evidence: [p.file])])),
        ];
        if (box.maxWidth < 900) return KeyValues([...left, ...right]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 32, children: [
          Expanded(child: KeyValues(left)),
          Expanded(child: KeyValues(right)),
        ]);
      }),
    );
  }
}

/// 근거 파일 칩. 기술 스택 [Tag] 와 헷갈리지 않게 아이콘을 붙이고 코드 글씨로 쓴다.
class _Chip extends StatelessWidget {
  const _Chip(this.label, {required this.icon, required this.tooltip});
  final String label;
  final IconData icon;
  final String tooltip;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(color: C.headBg, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(5)),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
            Icon(icon, size: 13, color: C.muted),
            Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: mono.copyWith(fontSize: 11.5, color: C.text2))),
          ]),
        ),
      );
}

/// 다시 분석한 결과를 앞 결과와 비교한 한 줄. 예: `바뀐 것 없음`, `바뀐 것: 구성 1개 추가, API 2개 추가·1개 빠짐`
String changeNote(ProjectAnalysis before, ProjectAnalysis after) {
  Map<String, Set<String>> keys(ProjectAnalysis a) => {
        '구성': {for (final p in a.parts) '${p.role}|${p.path}|${p.stack.join(',')}'},
        'DB': {for (final d in a.databases) d.name},
        '외부 연결': {for (final e in a.externals) e.name},
        'API': {for (final r in a.apis) '${r.method} ${r.path}'},
        'CI/CD': {for (final p in a.pipelines) pipelineLine(p)},
      };
  final b = keys(before), n = keys(after);
  final changes = <String>[];
  for (final k in n.keys) {
    final added = n[k]!.difference(b[k]!).length, gone = b[k]!.difference(n[k]!).length;
    if (added + gone > 0) changes.add('$k ${[if (added > 0) '$added개 추가', if (gone > 0) '$gone개 빠짐'].join('·')}');
  }
  return changes.isEmpty ? '바뀐 것 없음' : '바뀐 것: ${changes.join(', ')}';
}

/// CI/CD 한 줄(근거 파일은 아래 줄에 따로 보인다). 예: `배포 · CD Backend · 수동 실행 · backend/server → AWS EC2 (SSH)`
String pipelineLine(Pipeline p) => [
      p.kind == PipelineKind.deploy ? '배포' : 'CI',
      p.name,
      if (p.triggers.isNotEmpty) p.triggers.join('·'),
      '${p.partPaths.isEmpty ? '저장소 전체' : p.partPaths.join(', ')}${p.targets.isEmpty ? '' : ' → ${p.targets.map((t) => t.name).join(', ')}'}',
    ].join(' · ');
