import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'widgets.dart';

/// 진행 중임을 알리는 작게 달리는 캐릭터(시작 로딩의 캐릭터). 글자 라벨 옆에 둔다(그림만으로 알리지 않는다).
/// 다른 화면으로 가려지면([TickerMode]) 멈추고, 시스템이 움직임 줄이기를 켰으면 걷는 모습 그대로 선다.
class RunnerLoader extends StatefulWidget {
  const RunnerLoader({super.key, this.size = 20});

  final double size;

  @override
  State<RunnerLoader> createState() => _RunnerLoaderState();
}

class _RunnerLoaderState extends State<RunnerLoader> with SingleTickerProviderStateMixin {
  late final _step = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _step.stop();
    } else if (!_step.isAnimating) {
      _step.repeat();
    }
  }

  @override
  void dispose() {
    _step.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.size / 64; // 시작 화면 그림(64칸)을 줄인 비율
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.size,
          child: AnimatedBuilder(
            animation: _step,
            builder: (_, _) {
              final swing = math.sin(_step.value * 2 * math.pi);
              return Stack(clipBehavior: Clip.none, children: [
                CustomPaint(size: Size.square(widget.size), painter: _SpeedPainter(_step.value)),
                // 한 걸음마다 통통 튀고 앞으로 기운다
                Transform.translate(
                  offset: Offset(0, -4 * k * swing.abs()),
                  child: Transform.rotate(
                    angle: 0.2,
                    origin: Offset(22 * k - widget.size / 2, 46 * k - widget.size / 2),
                    child: Stack(children: [
                      Positioned(left: 6 * k, top: 2 * k, child: Logo(size: 51.2 * k)),
                      CustomPaint(size: Size.square(widget.size), painter: _LegsPainter(swing)),
                    ]),
                  ),
                ),
              ]);
            },
          ),
        ),
      ),
    );
  }
}

/// 몸 뒤로 흐르는 속도선 세 줄.
class _SpeedPainter extends CustomPainter {
  const _SpeedPainter(this.step);
  final double step;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64);
    final paint = Paint()
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    for (final (y, len, phase) in const [(24.0, 8.0, 0.0), (34.0, 10.0, 0.33), (44.0, 6.0, 0.66)]) {
      final p = (step + phase) % 1;
      final x = 8 - 16 * p;
      paint.color = C.logo.withValues(alpha: 0.5 * (p < 0.3 ? p / 0.3 : 1 - p));
      canvas.drawLine(Offset(x, y), Offset(x + len, y), paint);
    }
  }

  @override
  bool shouldRepaint(_SpeedPainter old) => old.step != step;
}

class _LegsPainter extends CustomPainter {
  const _LegsPainter(this.swing);
  final double swing;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64);
    final leg = Paint()
      ..color = C.logo
      ..strokeWidth = 3.4
      ..strokeCap = StrokeCap.round;
    for (final (hip, foot, dir) in const [(Offset(18, 46), Offset(13, 56), -1.0), (Offset(23, 46), Offset(30, 55), 1.0)]) {
      canvas.save();
      canvas.translate(hip.dx, hip.dy);
      canvas.rotate(dir * 34 * math.pi / 180 * swing);
      canvas.drawLine(Offset.zero, foot - hip, leg);
      canvas.restore();
    }
    canvas.drawCircle(const Offset(39, 14), 2.6, Paint()..color = Colors.white);
    canvas.drawCircle(const Offset(39.9, 14), 1.3, Paint()..color = const Color(0xFF16181D));
  }

  @override
  bool shouldRepaint(_LegsPainter old) => old.swing != swing;
}

/// 자리를 채우는 불러오기 표시: 달리는 캐릭터 + 글자 라벨. 줄 모양 진행 막대 대신 쓴다.
class Loading extends StatelessWidget {
  const Loading([this.label = '불러오는 중이에요…', this.size = 28, this.center = false, Key? key]) : super(key: key);

  final String label;
  final double size;
  final bool center;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: center ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: center ? MainAxisAlignment.center : MainAxisAlignment.start,
        spacing: 8,
        children: [RunnerLoader(size: size), Flexible(child: Text(label, style: const TextStyle(fontSize: 13.5, color: C.text2)))],
      );
}
