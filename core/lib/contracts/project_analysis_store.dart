import '../models/project_analysis.dart';

/// 프로젝트마다 마지막 분석 결과를 앱 데이터에 둔다(`project-analysis.json`). `popoling.yaml` 에는 넣지 않는다.
///
/// - 진짜 구현: A (`project/`) · 쓰는 곳: 등록 분석, 설정 탭 구조 패널, 프로젝트 화면 머리, 구조가 필요한 다른 기능
abstract interface class ProjectAnalysisStore {
  /// 없으면 null.
  Future<ProjectAnalysis?> get(String projectId);

  Future<void> save(String projectId, ProjectAnalysis analysis);

  /// 저장할 때마다 그 프로젝트 ID 를 보낸다.
  Stream<String> get changes;
}
