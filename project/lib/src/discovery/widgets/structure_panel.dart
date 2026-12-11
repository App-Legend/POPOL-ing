import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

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

  /// 외부 서버 하나에 [확인할 주소]를 더한다. 이름은 서비스 이름으로 미리 채운다. 저장만 하고 검사는 헬스체크 탭에서 한다.
  Future<void> _addCheck(String service) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    void say(String m) => messenger?.showSnackBar(SnackBar(content: Text(m)));
    final Project project;
    try {
      project = await widget.controller.projects.getProject(widget.project.id);
    } catch (_) {
      say('프로젝트를 찾지 못했어요');
      return;
    }
    if (!mounted) return;
    if (project.configIssues.isNotEmpty) {
      say('설정 파일(popoling.yaml)에 고칠 곳이 있어 저장할 수 없어요');
      return;
    }
    final config = project.config ?? const ProjectConfig();
    final check = await showAddCheckDialog(context, suggestedName: service, takenNames: {for (final c in config.checks) c.name});
    if (check == null) return;
    try {
      await widget.controller.projects.updateProject(project.copyWith(config: config.copyWith(checks: [...config.checks, check])));
      say('${check.name} 주소를 저장했어요. 헬스체크에서 [다시 검사]를 눌러 확인해 주세요');
    } catch (_) {
      say('검사할 주소를 저장하지 못했어요');
    }
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _when(DateTime t) => '${t.month}/${t.day} ${_two(t.hour)}:${_two(t.minute)}';
  static String _role(PartRole r) => switch (r) { PartRole.frontend => '프론트엔드', PartRole.backend => '백엔드', PartRole.app => '앱', PartRole.other => '기타' };
  /// 실행할 부분(기타 제외)인데 그 폴더를 실행하는 항목이 없다. Docker 가 빌드하는 폴더는 폴더 이름의 Compose 항목이 있으면 있는 것으로 본다.
  static bool _hasNoService(ProjectAnalysis a, ProjectPart p) =>
      p.role != PartRole.other &&
      !a.services.any((s) => s is ProcessService ? s.cwd == p.path : s is ComposeService && s.id == p.path.split('/').last);
  static String _folder(String path) => path == '.' ? '맨 위 폴더' : '$path/';

  @override
  Widget build(BuildContext context) {
    final a = _a;
    if (!_loaded) return const Loading('구조를 불러오는 중이에요…');
    const small = TextStyle(fontSize: 13.5, color: C.text2);
    const none = Text('찾지 못했어요', style: small);
    Widget lines(List<String> l) => Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [for (final s in l) Text(s, style: small)]);
    String found(FoundThing f) => '${f.name} · 근거 ${f.evidence.join(', ')}';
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
      subtitle: '분석: ${_when(a.analyzedAt)} · $source',
      actions: [
        Btn('다시 분석', small: true, onPressed: () => widget.controller.analyze(widget.project)),
        if (widget.ai != null) _aiBusy ? const AiBusy() : Btn('AI로 더 파악하기', small: true, onPressed: () => _ai(a)),
      ],
      child: KeyValues([
        ('구성', a.parts.isEmpty ? none : lines([for (final p in a.parts) '${_role(p.role)} · ${_folder(p.path)} · ${p.stack.join(', ')} · 근거 ${p.evidence}${_hasNoService(a, p) ? ' · 실행 방법 모름' : ''}'])),
        ('DB', a.databases.isEmpty ? none : lines([for (final d in a.databases) found(d)])),
        if (skippedNote(a) case final note?) ('뺀 항목', Text(note, style: small)),
        (
          '외부 연결',
          a.externals.isEmpty
              ? none
              : Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
                  for (final e in a.externals)
                    Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 4, children: [
                      Text(found(e), style: small),
                      Btn('확인할 주소 추가', small: true, onPressed: () => _addCheck(e.name)),
                    ]),
                ]),
        ),
        (
          'API',
          a.apis.isEmpty
              ? const Text('API 목록은 [AI로 더 파악하기]로 찾을 수 있어요', style: small)
              : lines([
                  for (final r in a.apis.take(StructurePanel.maxApiLines)) '${r.method} ${r.path}',
                  if (a.apis.length > StructurePanel.maxApiLines) '외 ${a.apis.length - StructurePanel.maxApiLines}개',
                  'API ${a.apis.length}개 · 근거 ${{for (final r in a.apis) r.evidence.path}.join(', ')}',
                ]),
        ),
        // 워크플로가 없으면(12/10 이전 분석도) 줄을 두지 않는다. 구조 탭과 같다
        if (a.pipelines.isNotEmpty) ('CI/CD', lines([for (final p in a.pipelines) pipelineLine(p)])),
      ]),
    );
  }
}

/// CI/CD 한 줄. 예: `배포 · CD Backend · 수동 실행 · backend/server → AWS EC2 (SSH) · 근거 .github/workflows/cd-backend.yml`
String pipelineLine(Pipeline p) => [
      p.kind == PipelineKind.deploy ? '배포' : 'CI',
      p.name,
      if (p.triggers.isNotEmpty) p.triggers.join('·'),
      '${p.partPaths.isEmpty ? '저장소 전체' : p.partPaths.join(', ')}${p.targets.isEmpty ? '' : ' → ${p.targets.map((t) => t.name).join(', ')}'}',
      '근거 ${p.file}',
    ].join(' · ');
