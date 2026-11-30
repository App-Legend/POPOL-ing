import 'package:flutter/widgets.dart';

/// 앱 설정 화면(D, `ai/`) 안의 끼울 자리. 다른 기능의 위젯이라 `app/` 이 채워 `provide` 한다. 없으면 자리를 숨긴다.
class AppSettingsPanels {
  const AppSettingsPanels({this.github});

  /// GitHub 연동(FR-20, A `runner/`): 연동한 계정·[GitHub 연동하기]·[연동 해제].
  final WidgetBuilder? github;
}
