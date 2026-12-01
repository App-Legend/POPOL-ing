import 'package:flutter/widgets.dart';

/// 왼쪽 메뉴 아래 "지금 상태" 자리. `app/` 이 앱 맨 위에서 채운다(실패·오래된 프로젝트 목록).
class ShellScope extends InheritedWidget {
  const ShellScope({super.key, required this.status, required super.child});

  final Widget? status;

  static Widget? statusOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ShellScope>()?.status;

  @override
  bool updateShouldNotify(ShellScope oldWidget) => status != oldWidget.status;
}

/// 창 맨 위 제목 줄(목업 v2 `.tb`): 로고·앱 이름과 화면이 끼우는 오른쪽 아이콘 자리.
///
/// `app/` 이 [AppShell.titleBar] 로 켠다. 화면은 [TitleBarScope.of] 의 [TitleBarScope.action] 에
/// 아이콘을 넣고, 화면이 사라질 때 자기 것이면 비운다(예: 프로젝트 화면의 사용량 아이콘).
class TitleBarScope extends InheritedWidget {
  const TitleBarScope({super.key, required this.action, required super.child});

  /// 제목 줄 오른쪽에 보일 위젯. 비어 있으면 아무것도 없다.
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
