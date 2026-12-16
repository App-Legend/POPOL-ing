import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/ui.dart';

/// 시작 로딩(화면 0, 목업 v2 `v2_00_splash`). [child](개발 홈) 위에 덮어 두고,
/// [load] 가 끝나고 애니메이션을 한 번 보여 준 뒤([minShow]) 사라진다. [건너뛰기] 는 바로 닫는다.
/// 불러오기가 [maxShow] 보다 오래 걸려도 닫는다(목업 3.5초, 홈까지 3초 목표에 가깝게).
class SplashGate extends StatefulWidget {
  const SplashGate({super.key, required this.load, required this.child, this.minShow = const Duration(milliseconds: 1800), this.maxShow = const Duration(milliseconds: 3500)});

  final Future<void> Function() load;
  final Widget child;
  final Duration minShow;
  final Duration maxShow;

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> with TickerProviderStateMixin {
  // 0~1.3초: 로고 등장 → 다리·눈이 생기며 캐릭터로. 그 뒤로 달리기를 반복한다.
  late final _intro = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))..forward();
  late final _run = AnimationController(vsync: this, duration: const Duration(milliseconds: 360));
  late final _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _intro.addStatusListener((s) {
      if (s == AnimationStatus.completed) _run.repeat();
    });
    // 불러오기에 실패해도 홈은 열어야 한다(오류 안내는 홈이 보여 준다).
    final loaded = Future.wait([widget.load().catchError((_) {}), Future.delayed(widget.minShow)]);
    Future.any([loaded, Future.delayed(widget.maxShow)]).then((_) => _close());
  }

  Future<void> _close() async {
    if (!mounted || _fade.isAnimating || _done) return;
    await _fade.forward();
    if (mounted) setState(() => _done = true);
    _run.stop(); // 로딩이 닫힌 뒤에도 달리기가 돌면 화면이 그대로여도 앱이 CPU 를 계속 쓴다(#47)
  }

  @override
  void dispose() {
    _intro.dispose();
    _run.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 끝나도 같은 Stack 에 둔다. 자리를 바꾸면 뒤의 화면 틀을 새로 만들어, 열려 있던 화면의 오른쪽 띠가 옛 아이콘 자리를 붙잡는다(사용량 아이콘이 빠짐).
    if (_done) return Stack(children: [widget.child]);
    final still = MediaQuery.disableAnimationsOf(context);
    if (still && _intro.isAnimating) {
      _intro.value = 1;
      _run.stop();
    }
    return Stack(children: [
      widget.child,
      FadeTransition(
        opacity: ReverseAnimation(_fade),
        child: _Splash(intro: _intro, run: _run, onSkip: _close),
      ),
    ]);
  }
}

class _Splash extends StatelessWidget {
  const _Splash({required this.intro, required this.run, required this.onSkip});

  final AnimationController intro;
  final AnimationController run;
  final VoidCallback onSkip;

  static const _bg = Color(0xFF1C1E24);
  static const _sub = Color(0xFF9AA1AD);

  @override
  Widget build(BuildContext context) {
    final text = CurvedAnimation(parent: intro, curve: const Interval(0.9, 1, curve: Curves.easeOut));
    return Material(
      color: _bg,
      child: Stack(children: [
        Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Semantics(
              label: '포폴링 로고가 달리는 캐릭터로 바뀌어요',
              child: AnimatedBuilder(animation: Listenable.merge([intro, run]), builder: (_, _) => _Runner(intro.value, run.value)),
            ),
            const SizedBox(height: 28),
            FadeTransition(
              opacity: text,
              child: Column(children: [
                const Text('포폴링', style: TextStyle(fontFamily: bodyFont, fontSize: 22, fontWeight: FontWeight.w700, color: Colors.white)),
                const SizedBox(height: 14),
                const Text('프로젝트를 불러오고 있어요', style: TextStyle(fontFamily: bodyFont, fontSize: 14, color: _sub)),
                const SizedBox(height: 14),
                Semantics(
                  label: '불러오는 중',
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: const SizedBox(
                      width: 220,
                      height: 4,
                      child: LinearProgressIndicator(backgroundColor: Color(0xFF2E323C), color: C.logo),
                    ),
                  ),
                ),
              ]),
            ),
          ]),
        ),
        Positioned(
          right: 28,
          bottom: 24,
          child: TextButton(
            onPressed: onSkip,
            style: TextButton.styleFrom(foregroundColor: _sub, textStyle: const TextStyle(fontFamily: bodyFont, fontSize: 13)),
            child: const Text('건너뛰기'),
          ),
        ),
      ]),
    );
  }
}

/// 목업 SVG(viewBox 64, 화면 200px)를 옮긴 달리는 로고. [t] 는 등장(0~1), [step] 은 달리기 한 걸음(0~1).
class _Runner extends StatelessWidget {
  const _Runner(this.t, this.step);

  final double t;
  final double step;

  static const _k = 200 / 64; // viewBox 한 칸 = 화면 픽셀
  static double _seg(double t, double from, double to) => ((t - from) / (to - from)).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final logoIn = _seg(t, 0, 0.54); // 0~0.7초
    final legsIn = Curves.easeOut.transform(_seg(t, 0.77, 1)); // 1.0~1.3초
    final eyeIn = Curves.easeOutBack.transform(_seg(t, 0.88, 1));
    final lean = Curves.easeOut.transform(_seg(t, 0.96, 1)) * 12 * math.pi / 180;
    final running = t >= 1;
    final swing = running ? math.sin(step * 2 * math.pi) : 0.0;
    return Opacity(
      opacity: logoIn,
      child: Transform.scale(
        scale: 0.6 + 0.4 * Curves.easeOutBack.transform(logoIn),
        child: Transform.translate(
          offset: Offset(0, running ? -3 * _k * swing.abs() : 0),
          child: SizedBox.square(
            dimension: 200,
            child: Stack(children: [
              if (running) CustomPaint(size: const Size.square(200), painter: _SpeedPainter(step)),
              Transform.rotate(
                angle: lean,
                origin: const Offset(22 * _k - 100, 46 * _k - 100), // 발 쪽(22,46)을 중심으로 기울인다
                child: CustomPaint(
                  painter: _LegsPainter(legsIn, swing),
                  foregroundPainter: _EyePainter(eyeIn),
                  // 목업: translate(6 2) scale(.2) 로 256 칸 로고를 놓는다
                  child: const Padding(
                    padding: EdgeInsets.only(left: 6 * _k, top: 2 * _k),
                    child: Align(alignment: Alignment.topLeft, child: Logo(size: 256 * 0.2 * _k)),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _SpeedPainter extends CustomPainter {
  const _SpeedPainter(this.step);
  final double step;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64);
    final paint = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (final (y, x1, x2, phase) in const [(24.0, 1.0, 8.0, 0.0), (32.0, 0.0, 9.0, 0.33), (40.0, 3.0, 6.0, 0.66)]) {
      final p = (step + phase) % 1;
      final dx = 6 - 14 * p;
      paint.color = const Color(0xFF5B6270).withValues(alpha: p < 0.3 ? p / 0.3 : 1 - p);
      canvas.drawLine(Offset(x1 + dx, y), Offset(x2 + dx, y), paint);
    }
  }

  @override
  bool shouldRepaint(_SpeedPainter old) => old.step != step;
}

class _LegsPainter extends CustomPainter {
  const _LegsPainter(this.grow, this.swing);
  final double grow;
  final double swing;

  @override
  void paint(Canvas canvas, Size size) {
    if (grow == 0) return;
    canvas.scale(size.width / 64);
    final leg = Paint()
      ..color = C.logo
      ..strokeWidth = 3.4
      ..strokeCap = StrokeCap.round;
    for (final (hip, foot, dir) in const [(Offset(18, 46), Offset(13, 56), -1.0), (Offset(23, 46), Offset(30, 55), 1.0)]) {
      canvas.save();
      canvas.translate(hip.dx, hip.dy);
      canvas.rotate(dir * 14 * math.pi / 180 * swing);
      canvas.drawLine(Offset.zero, (foot - hip) * grow, leg);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_LegsPainter old) => old.grow != grow || old.swing != swing;
}

class _EyePainter extends CustomPainter {
  const _EyePainter(this.pop);
  final double pop;

  @override
  void paint(Canvas canvas, Size size) {
    if (pop <= 0) return;
    canvas.scale(size.width / 64);
    canvas.drawCircle(const Offset(39, 14), 2.6 * pop, Paint()..color = Colors.white);
    canvas.drawCircle(const Offset(39.9, 14), 1.3 * pop, Paint()..color = const Color(0xFF16181D));
  }

  @override
  bool shouldRepaint(_EyePainter old) => old.pop != pop;
}
