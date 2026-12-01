import '../models/project.dart';

/// popoling.yaml 동기화(FR-13)와 실행할 명령 확인(§8).
///
/// - 진짜 구현: B (`project/` 의 `FileProjectRepository`, [ProjectRepository] 와 같은 객체)
/// - 쓰는 곳: B(설정 탭), A(전체 실행 전 최신 코드를 받은 뒤 설정 다시 읽기·pull 뒤 바뀐 명령 확인 창, #103)
///
/// 따로 등록하지 않는다. 쓰는 쪽은 `ProjectRepository` 가 이것도 구현했는지(`is ConfigFileSync`) 보고 쓴다.
/// 가짜 저장소(데모 모드)는 구현하지 않으니, 없으면 다시 읽기·확인 없이 지금처럼 동작해야 한다.
abstract interface class ConfigFileSync {
  /// 앱 밖에서 popoling.yaml 이 바뀌어 지금 불러온 설정과 달라지면, 새로 읽은 프로젝트를 알린다.
  Stream<Project> watchOutsideChanges(String id);

  /// popoling.yaml 을 다시 읽어 목록에 반영한다. 실행 중인 항목은 다음 시작 때부터 새 설정을 쓴다.
  /// 확인받은 명령과 달라졌으면 결과의 [Project.configIssues] 에 `ConfigIssue.unconfirmedCommands` 가 붙는다.
  Future<Project> reloadConfig(String id);

  /// 사용자가 [seen] 의 명령을 보고 확인했다고 기록한다. 명령이 바뀌기 전까지 다시 묻지 않는다.
  /// 그사이 명령이 바뀌었으면 기록하지 않고 `PopolingException`.
  Future<Project> confirmCommands(Project seen);
}
