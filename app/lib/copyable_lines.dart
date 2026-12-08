import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:material_ui/material_ui.dart';

/// [SelectionArea] 인데 글 조각마다 줄을 바꿔 복사한다. 기본은 [Text] 사이를 붙여 버려 오류 내용을 읽을 수 없다.
///
/// 위에서 아래로 쌓인 글에만 쓴다. 한 줄에 나란히 놓인 글도 줄이 나뉜다.
class CopyableLines extends StatefulWidget {
  const CopyableLines({super.key, required this.child});

  final Widget child;

  @override
  State<CopyableLines> createState() => _CopyableLinesState();
}

class _CopyableLinesState extends State<CopyableLines> {
  final _lines = _LineDelegate();

  @override
  void dispose() {
    _lines.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SelectionArea(child: SelectionContainer(delegate: _lines, child: widget.child));
}

class _LineDelegate extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final lines = [
      for (final s in selectables)
        if (s.getSelectedContent() case final content? when content.plainText.isNotEmpty) content.plainText,
    ];
    return lines.isEmpty ? null : SelectedContent(plainText: lines.join('\n'));
  }
}
