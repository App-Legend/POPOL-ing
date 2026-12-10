/// 포폴링 밖(터미널 등)에서 이미 켜 둔 항목을 다시 찾는다. 프로세스 항목은 포트가 없는 것만, macOS 만 찾고,
/// Docker 항목은 같은 compose 파일로 켠 것을 찾는다(#265).
///
/// - 진짜 구현: A (`runner/`). `Orchestrator` 구현이 함께 구현한다.
/// - 쓰는 곳: 개발 홈 새로고침(`Ctrl R`·`F5`, macOS `Cmd R`). 받은 `Orchestrator` 가 `is OutsideRunCheck` 일 때만 부른다.
///
/// `Orchestrator` 에 넣지 않고 따로 둔 이유: 그 계약을 구현한 다른 기능의 코드(테스트 대역 등)가 깨지지 않게.
/// 약속: 찾은 항목은 `ItemState.ready` 로, 그사이 꺼진 항목은 `ItemState.stopped` 로 `Orchestrator.events` 에 알린다.
/// 찾은 프로세스를 끄지 않는다. 예외를 던지지 않는다.
abstract interface class OutsideRunCheck {
  /// 모든 프로젝트를 다시 본다.
  Future<void> recheckOutside();
}
