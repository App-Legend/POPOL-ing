import '../models/project_analysis.dart';

/// 폴더 하나의 구조(스택·구성·DB·외부 연결·API)와 실행 방법 초안을 파악한다(FR-23).
///
/// - 진짜 구현: A (`project/`, 규칙) · 쓰는 곳: 등록 분석, 설정 탭 구조 패널
///
/// 지켜야 할 약속.
/// 1. 읽기만 한다. 명령을 실행하지 않고, 아무 데도 보내지 않는다. 폴더 밖은 읽지 않는다.
/// 2. `.env`·`.env.*` 는 읽지 않는다. `.env.example`·`.env.sample` 은 변수 이름만 쓴다.
/// 3. 깨진 파일이 있어도 예외를 내지 않고 그 파일만 건너뛴 결과를 준다.
/// 4. [analyze] 의 onStep 은 stack → structure → services → done 순서로 부른다.
abstract interface class ProjectAnalyzer {
  Future<ProjectAnalysis> analyze(String folderPath, {void Function(AnalysisStep step)? onStep});
}
