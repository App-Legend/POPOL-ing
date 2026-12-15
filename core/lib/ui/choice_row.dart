import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// 고르는 목록의 한 줄(#308). 마우스를 올리면 살짝 밀리고, 고른 줄은 밝은 회색 바탕에 체크 칸이 채워진다(#350: 색만으로 구분하지 않는다).
/// 지금은 감지 목록이 쓴다. [onTap] 이 없으면 고를 수 없는 줄이라 흐리게 보이고 체크 칸 자리만 비워 둔다.
class ChoiceRow extends StatefulWidget {
  const ChoiceRow({super.key, required this.child, this.trailing, this.selected = false, this.onTap});

  final Widget child;
  final Widget? trailing;
  final bool selected;
  final VoidCallback? onTap;

  @override
  State<ChoiceRow> createState() => _ChoiceRowState();
}

class _ChoiceRowState extends State<ChoiceRow> {
  var _hover = false;

  @override
  Widget build(BuildContext context) {
    final time = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180);
    final hover = _hover && widget.onTap != null;
    return Semantics(
      button: widget.onTap != null,
      selected: widget.selected,
      child: InkWell(
        onTap: widget.onTap,
        onHover: (v) => setState(() => _hover = v),
        hoverColor: Colors.transparent,
        child: AnimatedContainer(
          duration: time,
          color: widget.selected ? C.divider : (hover ? C.headBg : C.surface),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Opacity(
            opacity: widget.onTap == null ? 0.55 : 1,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 10, children: [
              SizedBox(
                width: 20,
                child: widget.onTap == null
                    ? null
                    : Icon(widget.selected ? Icons.check_box : Icons.check_box_outline_blank, size: 20, color: widget.selected ? C.primary : C.muted),
              ),
              Expanded(
                child: AnimatedPadding(
                  duration: time,
                  padding: EdgeInsets.only(left: hover ? 4 : 0, right: hover ? 0 : 4),
                  child: widget.child,
                ),
              ),
              ?widget.trailing,
            ]),
          ),
        ),
      ),
    );
  }
}
