import 'dart:async';

import 'package:flutter/material.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

/// 프로젝트 화면 머리의 구조 한 줄 요약(`ProjectSetupPanels.headline`). 분석이 없으면 아무것도 그리지 않는다.
class AnalysisHeadline extends StatefulWidget {
  const AnalysisHeadline({super.key, required this.project, required this.store});

  final Project project;
  final ProjectAnalysisStore store;

  @override
  State<AnalysisHeadline> createState() => _AnalysisHeadlineState();
}

class _AnalysisHeadlineState extends State<AnalysisHeadline> {
  String? _text;
  late final StreamSubscription<String> _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = widget.store.changes.where((id) => id == widget.project.id).listen((_) => _load());
  }

  Future<void> _load() async {
    final a = await widget.store.get(widget.project.id);
    if (mounted) setState(() => _text = a?.headline);
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = _text;
    return t == null || t.isEmpty ? const SizedBox.shrink() : Text(t, style: const TextStyle(fontSize: 13.5, color: C.text2));
  }
}
