import '../models/discovered_project.dart';

/// 이 PC에서 프로젝트로 보이는 폴더를 찾는다(FR-22).
///
/// - 진짜 구현: A (`project/`) · 쓰는 곳: 프로젝트 추가 화면
///
/// 지켜야 할 약속.
/// 1. 읽기만 한다. 명령을 실행하지 않고, 아무 데도 보내지 않는다.
/// 2. [discover] 의 roots 밖은 읽지 않고, 링크는 따라가지 않는다.
/// 3. 프로젝트 폴더를 찾으면 그 안으로는 더 내려가지 않는다.
/// 4. 찾는 대로 하나씩 내보내고, 구독을 취소하면 멈춘다. 읽을 수 없는 폴더는 건너뛴다.
abstract interface class ProjectDiscovery {
  Stream<DiscoveredProject> discover(List<String> roots);
}
