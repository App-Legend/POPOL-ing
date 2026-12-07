import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../usage/usage_tracker.dart';
import 'usage_panel.dart';

/// 오른쪽 띠(운동장 위)에 사용량 아이콘을 한 번 넣는다. 누르면 띠 왼쪽에 포폴링 전체 사용량 패널이 열린다(FR-21).
/// 운동장·파일과 같은 자리라 하나를 열면 나머지는 닫힌다.
class UsageTitle extends StatefulWidget {
  const UsageTitle({super.key, required this.usage, required this.projects, required this.child});

  final UsageTracker usage;
  final ProjectRepository projects;
  final Widget child;

  @override
  State<UsageTitle> createState() => _UsageTitleState();
}

class _UsageTitleState extends State<UsageTitle> {
  final _open = ValueNotifier(false);
  TitleBarScope? _bar;
  Widget? _button;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_button != null) return;
    final bar = _bar = TitleBarScope.of(context);
    if (bar == null) return;
    bar.panel.addListener(_sync);
    final button = _button = _UsageButton(open: _open, onTap: _toggle);
    // 그리는 중에 자리를 바꾸면 안 되니 다음 프레임에 넣는다
    WidgetsBinding.instance.addPostFrameCallback((_) => bar.action.value = button);
  }

  /// 운동장·파일을 열면 패널이 비워지니 아이콘도 꺼진 모양으로 돌린다.
  void _sync() => _open.value = _bar?.panel.value != null;

  @override
  void dispose() {
    final bar = _bar;
    final button = _button;
    if (bar != null) {
      bar.panel.removeListener(_sync);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (identical(bar.action.value, button)) bar.action.value = null;
      });
    }
    _open.dispose();
    super.dispose();
  }

  void _toggle() {
    final panel = _bar!.panel;
    panel.value = panel.value != null ? null : _panel(widget.usage.viewing?.call());
  }

  Widget _panel(String? current) => Material(
        color: const Color(0xFF1C1E24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            height: 44,
            padding: const EdgeInsets.only(left: 16, right: 6),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF2E323C)))),
            child: Row(children: [
              const Expanded(child: Text('사용량', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFFE6E8EC)))),
              IconButton(tooltip: '사용량 접기', onPressed: () => _bar!.panel.value = null, icon: const Icon(Icons.chevron_right, size: 18, color: C.navMuted)),
            ]),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(padding: const EdgeInsets.all(8), child: UsagePanel(usage: widget.usage, projects: widget.projects, current: current)),
            ),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 어두운 오른쪽 띠 위의 사용량 아이콘. 카드가 떠 있으면 밝게 칠한다.
class _UsageButton extends StatelessWidget {
  const _UsageButton({required this.open, required this.onTap});

  final ValueNotifier<bool> open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: open,
        builder: (_, on, _) => IconButton(
          key: const ValueKey('usage-icon'),
          tooltip: on ? '사용량 닫기' : '사용량 보기',
          isSelected: on,
          onPressed: onTap,
          icon: Icon(Icons.speed, size: 20, color: on ? Colors.white : C.navMuted),
        ),
      );
}
