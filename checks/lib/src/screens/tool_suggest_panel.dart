import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/ui.dart';

import '../env/tool_finder.dart';
import 'env_change_view.dart';

/// 환경 점검 탭 "프로젝트에서 더 찾은 도구" 칸(#306). 프로젝트 파일에서 찾았지만 아직 `requires` 에 없는 도구를
/// 근거와 함께 보여 준다. [추가]를 눌러야 `popoling.yaml` 에 들어간다(누르기 전에는 아무것도 쓰지 않는다).
class ToolSuggestPanel extends StatefulWidget {
  const ToolSuggestPanel({super.key, required this.found, required this.onAdd});

  final List<FoundTool> found;

  /// 고른 도구를 `requires` 에 넣고 다시 점검한다.
  final Future<void> Function(List<FoundTool> tools) onAdd;

  @override
  State<ToolSuggestPanel> createState() => _ToolSuggestPanelState();
}

class _ToolSuggestPanelState extends State<ToolSuggestPanel> {
  final _adding = <String>{};

  Future<void> _add(List<FoundTool> tools) async {
    setState(() => _adding.addAll(tools.map((t) => t.cli)));
    try {
      await widget.onAdd(tools);
    } finally {
      if (mounted) setState(() => _adding.removeAll(tools.map((t) => t.cli)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final found = widget.found;
    final busy = _adding.isNotEmpty;
    return Panel(
      title: '프로젝트에서 더 찾은 도구',
      subtitle: '프로젝트 파일에 적혀 있는 도구예요. 추가하면 위 버전 확인에 들어가요',
      titleAction: found.length > 1 ? Btn('모두 추가', key: const ValueKey('tool-add-all'), small: true, onPressed: busy ? null : () => _add(found)) : null,
      child: SimpleTable(
        minWidth: 640,
        columns: const ['도구', '필요 버전', '찾은 곳', '동작'],
        rows: [
          for (final t in found)
            [
              Text(t.cli, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(t.requirement.version == null ? '설치돼 있으면 돼요' : versionLabel(t.requirement.version!)),
              Text(t.evidence, style: const TextStyle(fontSize: 12.5, color: C.muted)),
              Btn(_adding.contains(t.cli) ? '추가 중…' : '추가', key: ValueKey('tool-add-${t.cli}'), small: true, onPressed: busy ? null : () => _add([t])),
            ],
        ],
      ),
    );
  }
}
