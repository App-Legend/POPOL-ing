/// AI 프로젝트 검사(D). `app/` 은 [register] 하나만 부른다.
/// `import 'package:popoling_ai/ai.dart' as ai;`
///
/// Gemini API 는 이 패키지의 [GeminiLlmClient] 한 곳에서만 부른다.
/// 보낼 때는 [AiSender] 로 비밀값을 가리고 보내기 전 확인 창을 거친다.
library;

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:popoling_core/contracts.dart';

import 'src/check_extras.dart';
import 'src/project_scan_source.dart';
import 'src/project_understanding.dart';
import 'src/code_check.dart';
import 'src/code_check_screen.dart';
import 'src/app_settings_screen.dart';
import 'src/analysis_history.dart';
import 'src/api_key_dialog.dart';
import 'src/api_key_store.dart';
import 'src/gemini_client.dart';

export 'src/ai_sender.dart' show AiSender;
export 'src/analysis_history.dart' show AnalysisHistory, AnalysisHistoryCorrupt, AnalysisKind, AnalysisOutcome, AnalysisRecord;
export 'src/api_key_dialog.dart' show ApiKeyChange, ApiKeyCheck, ApiKeyDialog, apiKeyPage, showApiKeyDialog;
export 'src/api_key_store.dart' show ApiKeyStore, MemoryApiKeyStore, SecureApiKeyStore;
export 'src/ci_failure_analysis_panel.dart' show CiFailureAnalysisPanel, ciFailureRequestName;
export 'src/failure_analysis_panel.dart' show FailureAnalysisPanel, failureAnalysisDescription, failureAnalysisRequestName;
export 'src/failure_guide.dart' show FailureGuideCard;
export 'src/gemini_client.dart' show GeminiFetch, GeminiHttpResponse, GeminiLlmClient, GeminiTransport;
export 'src/messages.dart' show LlmErrorText, llmErrorText;
export 'src/qa_summary_panel.dart' show QaSummaryPanel, qaSummaryRequestName;
export 'src/send_confirm_dialog.dart' show SendConfirmDialog;

/// AI 프로젝트 검사의 화면과 구현을 앱에 등록한다.
///
/// API 키는 사용자가 앱에서 넣고 이 컴퓨터의 보안 저장소에만 둔다. 앱 빌드에는 키를 넣지 않는다.
/// AI 검사(`/ai`) 화면은 프로젝트별 코드 점검(AI-04, #108)이다. 결과는 `ai-checks.json` 에 프로젝트마다 마지막 하나만 둔다.
/// 보낼 파일과 "앱이 확인" 줄은 C 의 규칙 검사([ProjectScan], #107)로 고른다. 분석 기록([AnalysisHistory])도 등록해,
/// 프로젝트 화면의 패널이 결과를 남길 수 있게 한다(`app/` 이 패널의 `onRecord` 에 연결).
void register(AppRegistry app, {Future<void> Function(Uri url)? openUrl}) {
  openApiKeyPage = openUrl; // 키 창의 [키 발급 사이트 열기]
  final keys = SecureApiKeyStore();
  final gemini = GeminiLlmClient(keys: keys);
  final history = AnalysisHistory(() async => File('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}ai-history.json'));
  app.provide<LlmClient>(gemini);
  app.provide<AnalysisHistory>(history);
  // AI-01 프로젝트 파악(#157). 누를 때 등록된 것을 읽는다(데모 모드 등에서 나중에 바꿔 끼운 것을 쓰게).
  app.provide<AiProjectAnalyzer>(_AppProjectAnalyzer(app, keys));
  // 키는 늘 Gemini 키라, 나중에 LlmClient 를 바꿔 끼워도 [연결 확인]은 Gemini 로 한다.
  final checks = CodeCheckStore(() async => File('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}ai-checks.json'));
  app.route(
    '/ai',
    (_) => CodeCheckScreen(
      projects: app.read<ProjectRepository>(),
      keys: keys,
      client: app.read<LlmClient>(),
      store: checks,
      // README·앱이 아는 실행 정보는 누를 때 등록된 계약으로 만든다(기획서 §2). 커밋 기록은 규칙 검사에 칸이 생긴 뒤에 잇는다.
      source: ProjectScanSource(app.read<ProjectScan>(), extras: (id) => CheckExtrasBuilder.fromRegistry(app).build(id)),
      checkKey: gemini.checkKey,
      envSecrets: _tryRead<ProjectSecrets>(app), // .env 값도 가린다(#225). 실행기가 없으면 API 키와 줄 모양으로만
      history: app.read<AnalysisHistory>(), // [검사 기록 지우기]가 이 프로젝트의 분석 기록도 지운다(#222). 데모 모드에서 바꿔 끼운 것을 쓰게 그릴 때 꺼낸다
    ),
  );
  // 왼쪽 메뉴 [앱 설정](#105). API 키와 GitHub 연동.
  app.route('/app-settings', (_) {
    AppSettingsPanels panels;
    try {
      panels = app.read<AppSettingsPanels>(); // GitHub 연동 칸(A). app/ 이 채운다
    } on Object {
      panels = const AppSettingsPanels();
    }
    return AppSettingsScreen(keys: keys, client: app.read<LlmClient>(), checkKey: gemini.checkKey, panels: panels);
  });
}

/// [GeminiProjectAnalyzer] 를 누를 때마다 앱에 등록된 LLM·프로젝트·규칙 검사로 만든다.
class _AppProjectAnalyzer implements AiProjectAnalyzer {
  _AppProjectAnalyzer(this._app, this._keys);

  final AppRegistry _app;
  final ApiKeyStore _keys;

  @override
  Future<ProjectAnalysis?> analyze(BuildContext context, String folderPath, ProjectAnalysis base) => GeminiProjectAnalyzer(
        client: _app.read<LlmClient>(),
        projects: _app.read<ProjectRepository>(),
        scan: _app.read<ProjectScan>(),
        keys: _keys,
        envSecrets: _tryRead<ProjectSecrets>(_app), // .env 값도 가린다(#225)
      ).analyze(context, folderPath, base);
}

T? _tryRead<T extends Object>(AppRegistry app) {
  try {
    return app.read<T>();
  } on StateError {
    return null;
  }
}
