import 'package:popoling_core/contracts.dart';

/// Docker 항목의 [다시 빌드하고 시작](기획서 v1.8 FR-08, #178). 실행기와 화면이 모두 `runner/` 라 `core/` 계약에 두지 않는다.
/// 프로젝트 화면은 받은 실행기가 `is ComposeRebuild` 일 때만 버튼을 보인다.
abstract interface class ComposeRebuild {
  /// 이미지를 다시 만든 뒤 시작하고 준비를 기다린다. 켜져 있어도 다시 만든다. Docker 항목이 아니면 실패 결과.
  Future<ItemResult> rebuildAndStart(ItemRef item);
}
