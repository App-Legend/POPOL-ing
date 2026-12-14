import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// 아이콘 버튼으로 열리는 메뉴. #301 — [ChoiceDropdown] 과 같은 모양(둥근 모서리·얇은 테두리·연한 그림자·체크 표시)을 쓴다.
///
/// [items] 는 (값, 화면에 보이는 글) 짝. [value] 가 지금 고른 것이면 그 항목에 체크 표시가 난다.
class ChoiceIconMenuButton<T> extends StatelessWidget {
  const ChoiceIconMenuButton({
    super.key,
    required this.icon,
    required this.items,
    required this.value,
    required this.onChanged,
    this.tooltip,
  });

  final IconData icon;
  final List<(T, String)> items;
  final T? value;
  final ValueChanged<T> onChanged;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<T>(
      onSelected: onChanged,
      tooltip: tooltip,
      // icon 경로를 쓴다. child 를 주면 PopupMenuButton 가 스스로 Tooltip 을 덧씌워 tooltip 이 두 개가 된다.
      icon: Icon(icon, size: 16, color: C.muted),
      iconSize: 16,
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.over,
      color: C.surface,
      elevation: 8,
      shadowColor: const Color(0x1F000000),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: C.border),
      ),
      offset: const Offset(0, 4),
      itemBuilder: (_) => [
        for (final (v, text) in items)
          PopupMenuItem<T>(
            value: v,
            height: 38,
            child: Row(children: [
              SizedBox(
                width: 20,
                child: Icon(Icons.check, size: 15, color: v == value ? C.primary : Colors.transparent),
              ),
              Expanded(child: Text(text, style: const TextStyle(fontFamily: bodyFont, fontSize: 14, color: C.text))),
            ]),
          ),
      ],
    );
  }
}
