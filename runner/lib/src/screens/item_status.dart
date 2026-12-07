import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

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

/// 떠 있거나 뜨는 중이라 [중지] 를 보여 줄 상태.
bool isUp(ItemState s) => s == ItemState.starting || s == ItemState.running || s == ItemState.ready;

/// 항목 유형 이름.
String kindOf(ServiceConfig s) => switch (s) {
      ProcessService() => '프로세스',
      ComposeService() => 'Docker',
      RemoteService() => '원격 연결',
    };

/// 카드·사용량 줄의 유형 한 줄. 예: `Docker · 포트 8000`, `프로세스 · 포트 5173`, `원격 · 연결만 확인`.
String kindLine(ServiceConfig s) => switch (s) {
      ProcessService(:final ports) || ComposeService(:final ports) when ports.isNotEmpty => '${kindOf(s)} · 포트 ${ports.join(', ')}',
      RemoteService() => '원격 · 연결만 확인',
      _ => kindOf(s),
    };

/// 준비 조건을 한 줄로.
String readyText(ReadyCondition r) => switch (r) {
      PortReady(:final host, :final port) => '포트 ${host ?? 'localhost'}:$port 열림',
      HttpReady(:final url, :final expectStatus) => 'HTTP $url${expectStatus == null ? '' : ' → $expectStatus'}',
      LogReady(:final pattern) => '로그에 "$pattern"',
      ComposeHealthyReady() => 'Compose healthcheck',
      NoneReady() => '없음(시작하면 준비 완료)',
    };

/// 결과 칩(성공·실패·건너뜀).
StatusChip outcomeChip(ItemOutcome o) => switch (o) {
      ItemOutcome.ok => const StatusChip('성공', C.ok, dot: false),
      ItemOutcome.failed => const StatusChip('실패', C.bad, dot: false),
      ItemOutcome.skipped => const StatusChip('건너뜀', C.idle, dot: false),
    };

/// 오케스트레이터 호출이 던진 예외를 화면 문장으로.
String errorText(Object e) => switch (e) {
      PopolingException(:final message) => message,
      ArgumentError(:final message) => '$message',
      _ => '처리하지 못했어요: $e',
    };

/// 화면 아래에 잠깐 알린다.
void toast(BuildContext context, String message) =>
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));

/// Docker 항목 표시. 공식 로고(상표)가 아니라 직접 그린 작은 고래라 OS 마다 같게 보인다. 옆에 항상 "Docker" 글자를 함께 쓴다.
class Whale extends StatelessWidget {
  const Whale({super.key, this.size = 15});

  final double size;

  static const ink = Color(0xFF1F6FD1);

  @override
  Widget build(BuildContext context) =>
      ExcludeSemantics(child: CustomPaint(size: Size(size, size * 0.75), painter: const _WhalePainter()));
}

class _WhalePainter extends CustomPainter {
  const _WhalePainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 18); // 24×18 칸에 그린다
    final body = Path()
      ..moveTo(1, 9)
      ..lineTo(18, 9)
      ..lineTo(22.5, 4.5)
      ..quadraticBezierTo(23, 8.5, 20.5, 10.5)
      ..cubicTo(19, 15, 15, 17, 10, 17)
      ..cubicTo(4, 17, 1, 13.5, 1, 9)
      ..close();
    canvas.drawPath(body, Paint()..color = Whale.ink);
    canvas.drawCircle(const Offset(5.5, 12), 1.1, Paint()..color = const Color(0xFFFFFFFF));
    final spout = Paint()
      ..color = Whale.ink
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(7, 6.5), const Offset(5.5, 2.5), spout);
    canvas.drawLine(const Offset(8.5, 6.5), const Offset(10, 2.5), spout);
  }

  @override
  bool shouldRepaint(_WhalePainter old) => false;
}
