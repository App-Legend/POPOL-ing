import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/ui.dart';

/// 개발 홈 카드의 고정 핀(#302). 색 없는 선 아이콘이다.
///
/// 글꼴 아이콘(`push_pin_outlined`)은 Windows 에서 글자("푸")로 그려져서, 선으로 직접 그린다.
/// 고정했다고 강조색을 쓰지 않는다. 모양은 같고 선이 굵고 진해서 구분하고, 읽어 주는 이름과 툴팁·'고정' 묶음 제목으로도 알 수 있다.
class PinIcon extends StatelessWidget {
  const PinIcon({super.key, required this.pinned, this.size = 15});

  final bool pinned;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
        label: pinned ? '고정됨' : '고정 안 됨',
        excludeSemantics: true,
        child: SizedBox(
          width: size,
          height: size,
          child: CustomPaint(painter: PinPainter(color: pinned ? C.text : C.muted, strokeWidth: pinned ? 1.7 : 1.3)),
        ),
      );
}

/// 위가 납작한 모자, 목, 넓은 몸통, 아래로 뻗은 바늘 모양을 24×24 칸에 맞춰 선으로 그린다.
class PinPainter extends CustomPainter {
  const PinPainter({required this.color, required this.strokeWidth});

  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    Offset p(double x, double y) => Offset(x * k, y * k);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final body = Path()
      ..moveTo(9 * k, 3 * k)
      ..lineTo(15 * k, 3 * k) // 모자
      ..lineTo(15 * k, 9.5 * k)
      ..lineTo(18.5 * k, 14 * k) // 몸통 오른쪽 어깨
      ..lineTo(5.5 * k, 14 * k)
      ..lineTo(9 * k, 9.5 * k) // 몸통 왼쪽 어깨
      ..close();
    canvas.drawPath(body, paint);
    canvas.drawLine(p(12, 14), p(12, 21), paint); // 바늘
  }

  @override
  bool shouldRepaint(PinPainter old) => old.color != color || old.strokeWidth != strokeWidth;
}
