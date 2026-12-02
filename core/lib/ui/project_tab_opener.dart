import 'package:flutter/widgets.dart';

/// 프로젝트 화면 안의 위젯이 다른 탭을 열게 해 준다. 예: 실패 안내 카드(D)의 [환경 점검 탭 열기].
///
/// 프로젝트 화면(대시보드, A)이 감싸고, 그 안에 끼운 다른 기능의 위젯이 [maybeOf] 로 찾아 부른다.
/// 기능끼리 서로 import 하지 않고 탭 id(`ProjectTab.id`, 예: `env`·`settings`)로만 주고받는다.
/// 감싼 곳이 없으면 null 이니, 그때는 탭을 여는 버튼을 두지 않는다(눌러도 아무 일 없는 버튼이 되지 않게).
class ProjectTabOpener extends InheritedWidget {
  const ProjectTabOpener({super.key, required this.open, required super.child});

  /// `ProjectTab.id` 로 탭을 연다. 없는 id 면 아무 일도 하지 않는다.
  final void Function(String tabId) open;

  static ProjectTabOpener? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ProjectTabOpener>();

  @override
  bool updateShouldNotify(ProjectTabOpener oldWidget) => oldWidget.open != open;
}
