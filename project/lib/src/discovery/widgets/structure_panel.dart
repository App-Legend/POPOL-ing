import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../setup_controller.dart';

/// 설정 탭 맨 위 "프로젝트 구조" 패널(FR-23). 구성·DB·외부 연결·API 를 근거와 함께 보여 준다.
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

  Future<void> _ai(ProjectAnalysis base) async {
    final r = await widget.ai!.analyze(context, widget.project.folderPath, base);
    if (r != null) await widget.controller.merge(widget.project, r);
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _when(DateTime t) => '${t.month}/${t.day} ${_two(t.hour)}:${_two(t.minute)}';
  static String _role(PartRole r) => switch (r) { PartRole.frontend => '프론트엔드', PartRole.backend => '백엔드', PartRole.app => '앱', PartRole.other => '기타' };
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
        if (widget.ai != null) Btn('AI로 더 파악하기', small: true, onPressed: () => _ai(a)),
      ],
      child: KeyValues([
        ('구성', a.parts.isEmpty ? none : lines([for (final p in a.parts) '${_role(p.role)} · ${_folder(p.path)} · ${p.stack.join(', ')} · 근거 ${p.evidence}'])),
        ('DB', a.databases.isEmpty ? none : lines([for (final d in a.databases) found(d)])),
        ('외부 연결', a.externals.isEmpty ? none : lines([for (final e in a.externals) found(e)])),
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
      ]),
    );
  }
}
