import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// 고르는 목록(드롭다운). #301 — 모양을 여기서 한 가지로 정해 화면마다 달라지지 않게 한다.
/// Cupertino 스타일로 정했다: 둥근 모서리, 얇은 테두리, 연한 그림자, 짧은 화살표, 고른 항목에 체크 표시.
///
/// [items] 는 (값, 화면에 보이는 글) 짝. [value] 가 null 이면 [hint] 을 보여 준다.
/// 고르지 못하게 하려면 [onChanged] 를 null 로 둔다.
///
/// [width] 를 주면 목록이 trigger 만큼 넓어진다(입력 칸처럼 보이게 쓸 때).
/// [itemStyle] 을 주면 목록 한 줄의 글자 모양을 바꾼다(코드처럼 보여야 하는 주소 등).
/// [tooltip] 을 주면 마우스를 올렸을 때 그 글을 보여 준다(없으면 Flutter 기본 문구가 나온다).
class ChoiceDropdown<T> extends StatelessWidget {
  const ChoiceDropdown({
    super.key,
    required this.value,
    required this.items,
    this.onChanged,
    this.hint,
    this.width,
    this.itemStyle,
    this.tooltip,
  });

  final T? value;
  final List<(T, String)> items;
  final ValueChanged<T>? onChanged;
  final String? hint;

  /// 목록이 차지할 폭. null 이면 trigger 만큼.
  final double? width;

  /// 목록 한 줄의 글자 모양.
  final TextStyle? itemStyle;

  /// 마우스를 올렸을 때 보여 주는 설명.
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final on = onChanged;
    final label = [for (final (v, text) in items) if (v == value) text];
    final text = label.isEmpty ? (hint ?? '') : label.first;
    final textStyle = itemStyle ?? const TextStyle(fontFamily: bodyFont, fontSize: 14, color: C.text);
    final trigger = Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: C.surface,
        border: Border.all(color: C.borderStrong),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: (width ?? 220) - 32),
          child: Text(text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontFamily: bodyFont, fontSize: 13.5, color: C.text)),
        ),
        const SizedBox(width: 4),
        const Icon(Icons.expand_more, size: 16, color: C.muted),
      ]),
    );
    return PopupMenuButton<T>(
      // 고르지 못하게 한 dropdown 은 메뉴가 뜨지 않는다.
      enabled: on != null,
      onSelected: on == null ? null : (v) => on(v),
      // child 를 주면 Flutter 가 알아서 Tooltip 을 덧씌운다. 주지 않으면 'Show menu' 가 나온다.
      tooltip: tooltip,
      // Cupertino 는 고른 항목을 체크 표시로 알려 준다.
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
              Expanded(child: Text(text, style: textStyle)),
            ]),
          ),
      ],
      position: PopupMenuPosition.over,
      color: C.surface,
      elevation: 8,
      shadowColor: const Color(0x1F000000),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: C.border),
      ),
      offset: const Offset(0, 4),
      constraints: width == null ? null : BoxConstraints(minWidth: width!, maxWidth: width!),
      child: trigger,
    );
  }
}
