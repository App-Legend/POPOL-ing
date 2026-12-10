import '../contracts.dart';
import 'theme.dart';
import 'widgets.dart';

/// 상태 칩. 색만으로 구분하지 않게 라벨을 함께 쓴다(기획서 §6 라벨).
StatusChip stateChip(ItemState state) => switch (state) {
      ItemState.stopped => const StatusChip('중지', C.idle),
      ItemState.starting => const StatusChip('시작 중', C.warn, loading: true),
      ItemState.running => const StatusChip('실행 중 · 준비 대기', C.warn, loading: true),
      ItemState.ready => const StatusChip('준비 완료', C.ok),
      ItemState.stopping => const StatusChip('종료 중', C.warn, loading: true),
      ItemState.failed => const StatusChip('실패', C.bad),
      ItemState.connected => const StatusChip('연결됨', C.ok),
      ItemState.disconnected => const StatusChip('연결 안 됨', C.bad),
      ItemState.portBusy => const StatusChip('포트 사용 중', C.port),
      ItemState.unknown => const StatusChip('확인 불가', C.idle),
      ItemState.waiting => const StatusChip('대기 중', C.idle),
      ItemState.skipped => const StatusChip('건너뜀', C.idle),
      ItemState.startFailed => const StatusChip('시작 실패', C.bad),
      ItemState.readyTimeout => const StatusChip('준비 시간 초과', C.bad),
      ItemState.crashed => const StatusChip('멈춤', C.bad),
    };
