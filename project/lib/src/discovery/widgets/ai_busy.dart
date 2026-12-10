import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/ui.dart';

/// AI 로 파악하는 동안(보낸 뒤 답이 올 때까지 10~20초) 버튼 자리에 보이는 표시: 달리는 캐릭터와 글자.
/// 아무 표시가 없으면 멈춘 줄 알고, 버튼이 그대로면 또 눌러 두 번 보내기 때문이다.
class AiBusy extends StatelessWidget {
  const AiBusy({super.key});

  @override
  Widget build(BuildContext context) => const Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [RunnerLoader(size: 24), Text('AI가 프로젝트를 읽고 있어요…', style: TextStyle(fontSize: 13.5, color: C.text2))],
      );
}
