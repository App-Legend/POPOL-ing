import 'package:flutter/widgets.dart';

import '../models/run.dart';

/// 화면에서 [전체 실행]을 누른 뒤의 흐름을 한 곳에서 한다: 바뀐 실행 명령 확인 → 실행 → 확인 뒤 다시 실행.
///
/// - 진짜 구현: A (`runner/`). `app.provide<RunFlow>` 로 등록한다.
/// - 쓰는 곳: 프로젝트 화면과 개발 홈 카드. 둘이 같은 순서로 실행해야 해서 이 계약으로 묶는다.
///   등록이 없으면 쓰는 쪽은 [Orchestrator.runAll] 을 바로 부른다.
abstract interface class RunFlow {
  /// 전체 실행. 실행 명령을 확인받아야 하는데 사용자가 [취소]하면 아무것도 띄우지 않고 null.
  Future<RunSummary?> runAll(BuildContext context, String projectId);
}
