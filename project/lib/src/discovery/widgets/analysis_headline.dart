import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

/// 프로젝트 화면 머리의 카테고리 뱃지와 API 개수(`ProjectSetupPanels.headline`). 기술 스택은 머리 뱃지에 이미 있어 뺀다. 분석이 없으면 아무것도 그리지 않는다.
class AnalysisHeadline extends StatefulWidget {
  const AnalysisHeadline({super.key, required this.project, required this.store});

  final Project project;
  final ProjectAnalysisStore store;

  @override
  State<AnalysisHeadline> createState() => _AnalysisHeadlineState();
}

class _AnalysisHeadlineState extends State<AnalysisHeadline> {
  ProjectAnalysis? _analysis;
  late final StreamSubscription<String> _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = widget.store.changes.where((id) => id == widget.project.id).listen((_) => _load());
  }

  Future<void> _load() async {
    final a = await widget.store.get(widget.project.id);
    if (mounted) setState(() => _analysis = a);
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = _analysis;
    if (a == null || (a.platforms.isEmpty && a.apis.isEmpty)) return const SizedBox.shrink();
    return Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      for (final t in a.platforms) Tag(t, tone: (C.primarySoft, C.primary)),
      if (a.apis.isNotEmpty) Text('API ${a.apis.length}개', style: const TextStyle(fontSize: 13.5, color: C.text2)),
    ]);
  }
}
