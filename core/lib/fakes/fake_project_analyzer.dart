import '../contracts/project_analyzer.dart';
import '../models/project_analysis.dart';

/// [ProjectAnalyzer] 의 가짜. 폴더를 읽지 않고 [byFolder] 에 넣어 둔 결과를, 없으면 빈 분석을 준다.
class FakeProjectAnalyzer implements ProjectAnalyzer {
  FakeProjectAnalyzer({Map<String, ProjectAnalysis> byFolder = const {}, DateTime Function()? clock})
      : byFolder = {...byFolder},
        _clock = clock ?? DateTime.now;

  /// 폴더 경로 → 결과. 테스트 중에 바꿔도 된다.
  final Map<String, ProjectAnalysis> byFolder;
  final DateTime Function() _clock;

  @override
  Future<ProjectAnalysis> analyze(String folderPath, {void Function(AnalysisStep step)? onStep}) async {
    for (final s in AnalysisStep.values) {
      onStep?.call(s);
    }
    return byFolder[folderPath] ?? ProjectAnalysis(sources: const {AnalysisSource.rules}, analyzedAt: _clock());
  }
}
