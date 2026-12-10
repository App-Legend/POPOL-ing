import 'package:flutter/widgets.dart';

import '../contracts/ai_project_analyzer.dart';
import '../models/project_analysis.dart';

/// [AiProjectAnalyzer] 의 가짜. 아무것도 보내지 않고 [result] 를 준다. 없으면 null([보내기] 취소와 같다).
class FakeAiProjectAnalyzer implements AiProjectAnalyzer {
  FakeAiProjectAnalyzer({this.result});

  ProjectAnalysis? result;

  @override
  Future<ProjectAnalysis?> analyze(BuildContext context, String folderPath, ProjectAnalysis base) async => result;
}
