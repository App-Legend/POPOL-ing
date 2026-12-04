import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../usage/usage_tracker.dart';
import 'usage_panel.dart';

/// 제목 줄 오른쪽에 `[아이콘] 사용량` 을 한 번 넣는다. 어느 화면에서든 누르면 포폴링 전체 사용량 카드가 뜬다(FR-21).
/// 제목 줄이 없는 조립(화면 테스트 등)이면 아무것도 넣지 않는다.
class UsageTitle extends StatefulWidget {
  const UsageTitle({super.key, required this.usage, required this.projects, required this.navigatorKey, required this.child});

  final UsageTracker usage;
  final ProjectRepository projects;

  /// 카드를 띄울 앱의 Navigator. 제목 줄은 Navigator 밖에 있다.
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  State<UsageTitle> createState() => _UsageTitleState();
}

class _UsageTitleState extends State<UsageTitle> {
  final _open = ValueNotifier(false);
  TitleBarScope? _bar;
  Widget? _button;

  /// 떠 있는 카드. 화면을 막지 않게 창(dialog)이 아니라 Navigator 의 Overlay 맨 위에 얹는다.
  OverlayEntry? _card;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_button != null) return;
    final bar = _bar = TitleBarScope.of(context);
    if (bar == null) return;
    final button = _button = TapRegion(groupId: _UsageTitleState, child: _UsageButton(open: _open, onTap: _toggle));
    // 그리는 중에 제목 줄을 바꾸면 안 되니 다음 프레임에 넣는다
    WidgetsBinding.instance.addPostFrameCallback((_) => bar.action.value = button);
  }

  @override
  void dispose() {
    final bar = _bar;
    final button = _button;
    if (bar != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (identical(bar.action.value, button)) bar.action.value = null;
      });
    }
    _close();
    _open.dispose();
    super.dispose();
  }

  void _close() {
    _card?.remove();
    _card = null;
    _open.value = false;
  }

  void _toggle() {
    // 누르는 즉시 열림을 기록해 두 번 눌러도 카드가 한 장만 뜬다
    if (_open.value) return _close();
    final overlay = widget.navigatorKey.currentState?.overlay;
    if (overlay == null) return;
    _open.value = true;
    final current = widget.usage.viewing?.call();
    final card = _card = OverlayEntry(
      // 목업 v2: 제목 줄 바로 아래 오른쪽에 뜬다. 화면은 그대로 누를 수 있고, 카드 바깥을 누르면 닫힌다
      builder: (_) => Positioned(
        top: 6,
        right: 12,
        width: 400,
        child: TapRegion(
          groupId: _UsageTitleState,
          onTapOutside: (_) => _close(),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height - 80),
            child: UsagePanel(usage: widget.usage, projects: widget.projects, current: current),
          ),
        ),
      ),
    );
    overlay.insert(card);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 어두운 제목 줄 위의 `[아이콘] 사용량`. 카드가 떠 있으면 밝게 칠한다.
class _UsageButton extends StatelessWidget {
  const _UsageButton({required this.open, required this.onTap});

  final ValueNotifier<bool> open;
  final VoidCallback onTap;

  // 제목 줄은 Navigator 밖이라 Overlay 가 필요한 Tooltip 을 쓸 수 없다. 이름은 글자와 Semantics 로 알린다.
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: open,
        builder: (_, on, _) {
          final color = on ? Colors.white : C.navText;
          return Semantics(
            label: on ? '사용량 닫기' : '사용량 보기',
            button: true,
            selected: on,
            excludeSemantics: true,
            child: InkWell(
              key: const ValueKey('usage-icon'),
              onTap: onTap,
              child: Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                color: on ? C.navActive : Colors.transparent,
                child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                  Icon(Icons.speed, size: 17, color: color),
                  Text('사용량', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color)),
                ]),
              ),
            ),
          );
        },
      );
}
