import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import 'api_key_dialog.dart';
import 'api_key_status.dart';
import 'api_key_store.dart';

/// 앱 설정(왼쪽 메뉴 [앱 설정], `/app-settings`, #105). Gemini API 키와, 다른 기능이 [panels] 로 끼우는 GitHub 연동(기획서 v1.7 §9).
///
/// 다른 항목은 팀에 제안하고 기획서에 적은 뒤에 넣는다.
class AppSettingsScreen extends StatelessWidget {
  const AppSettingsScreen({super.key, required this.keys, required this.client, this.checkKey, this.panels = const AppSettingsPanels()});

  final ApiKeyStore keys;

  /// 모델 이름(`modelName`)을 보여 준다.
  final LlmClient client;

  /// 키 입력 창의 [연결 확인]. null 이면 버튼이 없다.
  final ApiKeyCheck? checkKey;

  /// 다른 기능이 끼우는 자리. 비어 있으면 숨긴다.
  final AppSettingsPanels panels;

  @override
  Widget build(BuildContext context) {
    return AppPage(
      crumbs: const [('앱 설정', null)],
      children: [
        const Text('앱 설정', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
        Panel(
          title: 'Gemini API 키',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
            ApiKeyStatus(keys: keys, client: client, checkKey: checkKey),
          ]),
        ),
        if (panels.github case final github?) Panel(title: 'GitHub 연동', child: github(context)),
      ],
    );
  }
}
