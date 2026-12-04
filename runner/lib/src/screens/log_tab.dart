import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/ui.dart';

/// 어두운 로그 상자의 탭 버튼.
class LogTab extends StatelessWidget {
  const LogTab(this.label, {super.key, required this.selected, required this.onPressed});

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected,
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            backgroundColor: selected ? C.darkLine : null,
            foregroundColor: selected ? Colors.white : const Color(0xFFC9CDD4),
            textStyle: const TextStyle(fontFamily: bodyFont, fontSize: 13, fontWeight: FontWeight.w500),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: const BorderSide(color: Color(0xFF3A3E48))),
          ),
          child: Text(label),
        ),
      );
}
