import 'package:flutter/widgets.dart';

/// 프로젝트 화면 오른쪽 띠에 끼울 운동장. `catalog/` 가 채워 `provide` 한다. 없으면 폴더 아이콘만 있는 좁은 띠로 둔다.
class ProjectRail {
  const ProjectRail({required this.field});

  /// 운동장 패널. 맨 오른쪽 띠의 운동장 아이콘 아래에 [extraActions](예: 폴더 아이콘)를 놓는다. 띠는 펼쳐도 남는다.
  /// [open] 이 true 면 펼친 채로 보인다(false 면 접힌 채 시작).
  final Widget Function(BuildContext context, List<Widget> extraActions, {bool open}) field;
}
