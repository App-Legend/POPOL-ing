import 'package:flutter/widgets.dart';

/// 왼쪽 메뉴 아래 "지금 상태" 자리. `app/` 이 앱 맨 위에서 채운다(실패·오래된 프로젝트 목록).
class ShellScope extends InheritedWidget {
  const ShellScope({super.key, required this.status, required super.child});

  final Widget? status;

  static Widget? statusOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ShellScope>()?.status;

  @override
  bool updateShouldNotify(ShellScope oldWidget) => status != oldWidget.status;
}

/// 창 맨 위 제목 줄(목업 v2 `.tb`)과, 앱 어디서나 쓰는 아이콘 자리.
///
/// `app/` 이 [AppShell.titleBar] 로 켠다. 아이콘은 제목 줄이 아니라 [TitleBarAction] 이 있는 곳(오른쪽 띠)에 보인다. 넣는 쪽은 [TitleBarScope.of] 의 [TitleBarScope.action] 에
/// 아이콘을 넣고, 화면이 사라질 때 자기 것이면 비운다(예: 프로젝트 화면의 사용량 아이콘).
class TitleBarScope extends InheritedWidget {
  const TitleBarScope({super.key, required this.action, required this.panel, required super.child});

  /// 오른쪽 띠 왼쪽에 펼칠 패널(사용량). null 이면 닫혀 있다. 다른 패널(운동장·파일)은 이게 열리면 접고, 자기를 열 때 null 로 둔다.
  final ValueNotifier<Widget?> panel;

  /// [TitleBarAction] 자리에 보일 위젯. 비어 있으면 아무것도 없다.
  final ValueNotifier<Widget?> action;

  /// 제목 줄이 없는 조립(화면 테스트 등)이면 null.
  static TitleBarScope? of(BuildContext context) => context.getInheritedWidgetOfExactType<TitleBarScope>();

  @override
  bool updateShouldNotify(TitleBarScope oldWidget) => action != oldWidget.action;
}

/// [AppShell] 맨 위 제목 줄의 모양. 창 단추(macOS 신호등)가 겹치지 않게 [inset] 만큼 비우고,
/// 빈 곳을 끌면 [onDrag], 두 번 누르면 [onDoubleTap] 을 부른다(창 옮기기·키우기는 `app/` 이 OS 에 맡긴다).
class TitleBarStyle {
  const TitleBarStyle({this.height = 36, this.inset = 0, this.onDrag, this.onDoubleTap});

  final double height;
  final double inset;
  final VoidCallback? onDrag;
  final VoidCallback? onDoubleTap;
}

/// [TitleBarScope.action] 에 들어온 아이콘을 여기에 그린다. 없으면 자리를 차지하지 않는다.
class TitleBarAction extends StatelessWidget {
  const TitleBarAction({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = TitleBarScope.of(context);
    if (scope == null) return const SizedBox.shrink();
    return ValueListenableBuilder(valueListenable: scope.action, builder: (_, w, _) => w ?? const SizedBox.shrink());
  }
}

/// 오른쪽 패널(운동장·파일·사용량)이 함께 쓰는 폭. 운동장에서 끌어 정한 값이다.
final sidePanelWidth = ValueNotifier<double>(300);

/// 화면 맨 오른쪽의 좁은 검은 띠. 옆 패널(운동장·파일)을 펼쳐도 남는다. 맨 위는 [TitleBarAction](사용량).
class SideStrip extends StatelessWidget {
  const SideStrip({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final strip = Container(
      width: 40,
      padding: const EdgeInsets.only(top: 6),
      alignment: Alignment.topCenter,
      decoration: const BoxDecoration(color: Color(0xFF1C1E24), border: Border(left: BorderSide(color: Color(0xFF2E323C)))),
      child: Column(mainAxisSize: MainAxisSize.min, spacing: 4, children: [const TitleBarAction(), ...children]),
    );
    final scope = TitleBarScope.of(context);
    if (scope == null) return strip;
    return ValueListenableBuilder(
      valueListenable: scope.panel,
      builder: (_, panel, _) => panel == null
          ? strip
          : Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ValueListenableBuilder(valueListenable: sidePanelWidth, builder: (_, width, _) => SizedBox(width: width, child: panel)),
              strip,
            ]),
    );
  }
}
