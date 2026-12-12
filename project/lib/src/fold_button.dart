import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/ui.dart';

/// 패널 제목 줄 오른쪽 끝의 접기·펼치기 버튼. 설정 탭의 패널(프로젝트 구조·소개·실행 항목·필요한 도구)이 같이 쓴다.
class FoldButton extends StatelessWidget {
  const FoldButton({super.key, required this.folded, required this.onPressed});

  final bool folded;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: folded ? '펼치기' : '접기',
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 32, height: 32),
        icon: Icon(folded ? Icons.expand_more : Icons.expand_less, size: 20, color: C.text2),
        onPressed: onPressed,
      );
}

/// 접힌 패널의 본문 자리. 제목 줄 아래 여백만 남긴다.
const foldedBody = SizedBox.shrink();
const foldedPadding = EdgeInsets.only(bottom: 16);
