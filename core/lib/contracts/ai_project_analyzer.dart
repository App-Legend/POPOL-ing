import 'package:flutter/widgets.dart';

import '../models/project_analysis.dart';

/// AI-01 프로젝트 파악. 규칙 결과에 빠진 구조·API 목록·실행 방법을 AI 로 더한다.
///
/// - 진짜 구현: D (`ai/`) · 쓰는 곳: A 의 카드 [AI로 파악하기]·설정 탭 [AI로 더 파악하기]
///
/// 지켜야 할 약속.
/// 1. 보낼 파일(최대 5개)과 가린 비밀값 수를 확인 창으로 보여 주고 [보내기] 를 누른 뒤에만 보낸다. 그래서 context 를 받는다.
/// 2. `.env`·`.env.*`(예시 빼고)·`.gitignore` 대상은 보내지 않고, 비밀값처럼 보이는 줄은 가린다.
/// 3. 취소하면 null. 아니면 [base] 에 AI 결과를 합친 것(`sources` 에 ai 포함).
/// 4. 실행 방법은 돌려주기만 한다. 저장은 부르는 쪽이 사용자 확인을 받은 뒤 한다.
abstract interface class AiProjectAnalyzer {
  Future<ProjectAnalysis?> analyze(BuildContext context, String folderPath, ProjectAnalysis base);
}
