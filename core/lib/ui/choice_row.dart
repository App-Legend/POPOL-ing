import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// 고르는 목록의 한 줄(#308). 마우스를 올리면 살짝 밀리고, 고른 줄은 밝은 회색 바탕이다.
/// 감지 목록과 입력 창의 선택 목록이 같이 쓴다. [onTap] 이 없으면 고를 수 없는 줄이라 흐리게 보인다.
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
