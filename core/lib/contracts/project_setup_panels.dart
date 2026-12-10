import 'package:flutter/widgets.dart';

import '../models/project.dart';

/// 등록 분석(FR-23) 위젯을 끼울 자리. `project/` 가 채워 `provide` 한다. 없으면 자리를 숨기고 지금 화면 그대로.
class ProjectSetupPanels {
  const ProjectSetupPanels({this.setup, this.cardSetup, this.headline, this.aiMore});

  /// 실행 항목이 없는 프로젝트의 카드·대시보드 빈 자리: 분석 상태와 [실행 방법 확인] 등.
  final Widget Function(BuildContext context, Project project)? setup;

  /// 개발 홈 카드 자리. [setup] 과 달리 다시 분석·AI 파악 같은 버튼이 없다(카드에는 상태만 보여 준다).
  /// 없으면 [setup] 을 그대로 쓴다.
  final Widget Function(BuildContext context, Project project)? cardSetup;

  /// 프로젝트 화면 머리의 구조 한 줄 요약. 예: `React · Spring Boot · MySQL · API 12개`
  final Widget Function(BuildContext context, Project project)? headline;

  /// [AI로 더 파악하기]를 누른 것과 같이 처리한다: 보내기 전 확인 창 → AI-01 → 분석 결과 저장. 끝나거나 취소하면 돌아온다.
  /// 설정 탭의 같은 버튼과 같은 길이라, 구조 탭(`catalog`)이 `project` 를 직접 부르지 않고 쓴다. 없으면 버튼을 숨긴다.
  final Future<void> Function(BuildContext context, Project project)? aiMore;
}
