import '../models/item_ref.dart';
import '../models/run.dart';
import 'orchestrator.dart';

/// 전체 실행 [시작 취소](AT-27)와 `준비 시간 초과` 항목의 [더 기다리기](AT-05). 정책은 기획서 §6.
///
/// - 진짜 구현: A (`runner/`). [Orchestrator] 구현이 함께 구현한다.
/// - 쓰는 곳: 프로젝트 화면. 받은 [Orchestrator] 가 `is RunControl` 일 때만 두 버튼을 보인다.
///
/// [Orchestrator] 에 넣지 않고 따로 둔 이유: 그 계약을 구현한 다른 기능의 코드(테스트 대역 등)가 깨지지 않게.
/// 약속: [cancelRun] 은 이번 전체 실행이 새로 시작한 항목도 멈춘다(실행 전에 떠 있던 항목은 그대로). [waitLonger] 는 프로세스를 끄지 않는다.
abstract interface class RunControl {
  /// 진행 중인 전체 실행을 끊는다([시작 취소], AT-27). [Orchestrator.runAll] 은 기다리지 않고 바로 끝난다.
  /// 아직 시작하지 않은 항목은 시작하지 않고(결과 [ItemOutcome.skipped], `대기 중`이던 항목은 [ItemState.stopped]),
  /// 이번 실행이 새로 시작한 항목은 거꾸로 멈춘다(실패가 아니라 `중지`). 실행 전에 이미 떠 있던 항목은 그대로 둔다.
  /// 진행 중인 전체 실행이 없으면 아무것도 하지 않는다.
  Future<void> cancelRun(String projectId);

  /// `준비 시간 초과` 항목을 켜 둔 채 같은 제한 시간만큼 한 번 더 기다린다([더 기다리기], AT-05). 그동안 상태는 `실행 중`.
  /// 준비되면 `준비 완료`가 되고, 이 항목 때문에 `건너뜀`이던 항목을 의존 순서대로 이어서 시작한다.
  /// 또 넘기면 다시 `준비 시간 초과`. [ItemState.readyTimeout] 이 아니면 아무것도 하지 않고 실패 결과를 돌려준다.
  Future<ItemResult> waitLonger(ItemRef item);
}
