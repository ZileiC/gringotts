import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'tokens.dart';

/// Vault-door intro (UI rework P0).
///
/// A 1800ms cinematic: two door halves swing open on Y-axis hinges, a dial
/// turns and fades, ledger lines draw in behind the doors, then the whole
/// scene dollies forward and fades. Skip button appears after 170ms.
/// Reduced-motion shows a static frame for 360ms then fades out in 120ms.
class VaultIntro extends StatefulWidget {
  const VaultIntro({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<VaultIntro> createState() => _VaultIntroState();
}

class _VaultIntroState extends State<VaultIntro>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  bool _done = false;
  bool _skipping = false;
  Timer? _finishTimer;
  Timer? _skipFadeTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_finishTimer != null || _done) return;
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced) {
      _skipFadeTimer = Timer(const Duration(milliseconds: 360), () {
        if (mounted) setState(() => _skipping = true);
      });
      _finishTimer = Timer(const Duration(milliseconds: 480), _finish);
    } else {
      _c.forward();
      _finishTimer = Timer(const Duration(milliseconds: 1450), _finish);
    }
  }

  void _finish() {
    if (_done) return;
    _done = true;
    widget.onDone();
  }

  void _skip() {
    if (_skipping || _done) return;
    _skipping = true;
    _finishTimer?.cancel();
    _finishTimer = Timer(const Duration(milliseconds: 170), _finish);
  }

  @override
  void dispose() {
    _finishTimer?.cancel();
    _skipFadeTimer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return GestureDetector(
      onTap: _skip,
      child: AnimatedOpacity(
        opacity: _skipping ? 0 : 1,
        duration: Duration(milliseconds: _skipping ? 170 : 0),
        child: Container(
          color: AppColors.canvas,
          child: reduced
              ? const SizedBox.expand(child: _StaticFrame())
              : AnimatedBuilder(
                  animation: _c,
                  builder: (context, _) => _buildScene(_c.value),
                ),
        ),
      ),
    );
  }

  Widget _buildScene(double t) {
    final shellOpacity = t < 0.72
        ? 1.0
        : (1.0 - (t - 0.72) / 0.08).clamp(0.0, 1.0);
    return Opacity(
      opacity: shellOpacity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // background pages (ledger lines behind the doors)
          ..._pages(t),
          // door assembly
          Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.001)
              ..translateByDouble(0.0, 0.0, _dolly(t) * 420, 1),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // dial
                Center(
                  child: Opacity(
                    opacity: _dialOpacity(t),
                    child: Transform.rotate(
                      angle: _dialAngle(t),
                      child: const SizedBox(
                        width: 88,
                        height: 88,
                        child: CustomPaint(painter: _DialPainter()),
                      ),
                    ),
                  ),
                ),
                // door halves
                Center(
                  child: Opacity(
                    opacity: _doorOpacity(t),
                    child: SizedBox(
                      width: 304,
                      height: 304,
                      child: Stack(
                        children: [
                          // left half
                          Positioned.fill(
                            child: ClipRect(
                              clipper: const _HalfClipper(isLeft: true),
                              child: Transform(
                                alignment: Alignment.centerLeft,
                                transform: Matrix4.identity()
                                  ..setEntry(3, 2, 0.001)
                                  ..rotateY(_doorLeft(t)),
                                child: const CustomPaint(
                                  painter: _DoorFacePainter(),
                                ),
                              ),
                            ),
                          ),
                          // right half
                          Positioned.fill(
                            child: ClipRect(
                              clipper: const _HalfClipper(isLeft: false),
                              child: Transform(
                                alignment: Alignment.centerRight,
                                transform: Matrix4.identity()
                                  ..setEntry(3, 2, 0.001)
                                  ..rotateY(_doorRight(t)),
                                child: const CustomPaint(
                                  painter: _DoorFacePainter(),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // skip button
          if (!_skipping)
            Positioned(right: 24, bottom: 24, child: _SkipButton(onTap: _skip)),
        ],
      ),
    );
  }

  List<Widget> _pages(double t) {
    final page1Opacity = _interval(t, 0.12, 0.22);
    final page2Opacity = t < 0.55
        ? _interval(t, 0.12, 0.22)
        : 1.0 - _interval(t, 0.55, 0.70);
    final lineScale = _interval(t, 0.38, 0.55);
    return [
      // page 2 (further back)
      Opacity(
        opacity: page2Opacity,
        child: _LedgerPage(lineScale: lineScale),
      ),
      // page 1 (closer)
      Opacity(
        opacity: page1Opacity,
        child: _LedgerPage(lineScale: lineScale),
      ),
    ];
  }

  double _interval(double t, double a, double b) =>
      ((t - a) / (b - a)).clamp(0.0, 1.0);

  double _dolly(double t) => _interval(t, 0.20, 0.69);

  double _doorLeft(double t) {
    final p = _interval(t, 0.067, 0.344);
    return -78.0 * (math.pi / 180) * Curves.easeOutBack.transform(p);
  }

  double _doorRight(double t) {
    final p = _interval(t, 0.067, 0.344);
    return 78.0 * (math.pi / 180) * Curves.easeOutBack.transform(p);
  }

  double _doorOpacity(double t) => 1.0 - _interval(t, 0.344, 0.422);

  double _dialAngle(double t) {
    final p = _interval(t, 0.0, 0.30);
    return -24.0 * (math.pi / 180) * (1 - p);
  }

  double _dialOpacity(double t) => 1.0 - _interval(t, 0.30, 0.36);
}

class _StaticFrame extends StatelessWidget {
  const _StaticFrame();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: SizedBox(
        width: 304,
        height: 304,
        child: CustomPaint(painter: _DoorFacePainter()),
      ),
    );
  }
}

class _HalfClipper extends CustomClipper<Rect> {
  const _HalfClipper({required this.isLeft});

  final bool isLeft;

  @override
  Rect getClip(Size size) => isLeft
      ? Rect.fromLTWH(0, 0, size.width / 2, size.height)
      : Rect.fromLTWH(size.width / 2, 0, size.width / 2, size.height);

  @override
  bool shouldReclip(_HalfClipper oldClipper) => oldClipper.isLeft != isLeft;
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: AppColors.canvas.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.hairline),
        ),
        child: const Center(
          child: Text(
            '跳过',
            style: TextStyle(
              fontFamily: AppFont.sansFamily,
              fontSize: 13,
              color: AppColors.inkSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Two ledger pages behind the doors: a gold line + hairline rows.
class _LedgerPage extends StatelessWidget {
  const _LedgerPage({required this.lineScale});

  final double lineScale;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.infinite,
      painter: _LedgerPagePainter(lineScale: lineScale),
    );
  }
}

class _LedgerPagePainter extends CustomPainter {
  _LedgerPagePainter({required this.lineScale});

  final double lineScale;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..strokeWidth = 1;
    // gold header line
    final goldPaint = Paint()
      ..color = const Color(0x8CE3C36B)
      ..strokeWidth = 1.25;
    final headerY = size.height * 0.12;
    canvas.drawLine(
      Offset(24, headerY),
      Offset(24 + (size.width - 48) * lineScale, headerY),
      goldPaint,
    );
    // hairline rows
    paint.color = AppColors.hairline;
    for (var i = 0; i < 13; i++) {
      final y = headerY + 28.0 + i * 28;
      if (y > size.height - 40) break;
      canvas.drawLine(Offset(24, y), Offset(size.width - 24, y), paint);
    }
  }

  @override
  bool shouldRepaint(_LedgerPagePainter old) => old.lineScale != lineScale;
}

/// Vault door face: outer circle, inner circle, 12 spokes, center dot.
class _DoorFacePainter extends CustomPainter {
  const _DoorFacePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final gold = const Color(0xFFE3C36B);
    final goldFaint = const Color(0x57E3C36B);

    // outer circle
    canvas.drawCircle(
      Offset(cx, cy),
      size.width / 2 - 1,
      Paint()
        ..color = const Color(0xFF100E0B)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      Offset(cx, cy),
      size.width / 2 - 1,
      Paint()
        ..color = gold
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25,
    );
    // inner circle
    canvas.drawCircle(
      Offset(cx, cy),
      size.width / 2 * 0.9,
      Paint()
        ..color = gold
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25,
    );
    // spokes
    final spokePaint = Paint()
      ..color = goldFaint
      ..strokeWidth = 1.25;
    for (var i = 0; i < 12; i++) {
      final a = i * math.pi / 6;
      canvas.drawLine(
        Offset(
          cx + math.cos(a) * size.width / 2 * 0.58,
          cy + math.sin(a) * size.width / 2 * 0.58,
        ),
        Offset(
          cx + math.cos(a) * size.width / 2 * 0.9,
          cy + math.sin(a) * size.width / 2 * 0.9,
        ),
        spokePaint,
      );
    }
    // center dot
    canvas.drawCircle(Offset(cx, cy), 4, Paint()..color = gold);
  }

  @override
  bool shouldRepaint(_DoorFacePainter old) => false;
}

/// Vault dial: cross-hair circle with a center dot.
class _DialPainter extends CustomPainter {
  const _DialPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final gold = const Color(0xFFE3C36B);
    final goldMid = const Color(0x73E3C36B);

    canvas.drawCircle(
      Offset(cx, cy),
      size.width / 2 - 1,
      Paint()
        ..color = AppColors.surface
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      Offset(cx, cy),
      size.width / 2 - 1,
      Paint()
        ..color = gold
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25,
    );
    canvas.drawCircle(
      Offset(cx, cy),
      size.width / 2 * 0.68,
      Paint()
        ..color = goldMid
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25,
    );
    // cross
    final crossPaint = Paint()
      ..color = gold
      ..strokeWidth = 1.25;
    canvas.drawLine(
      Offset(cx, cy - size.height / 2 + 2),
      Offset(cx, cy + size.height / 2 - 2),
      crossPaint,
    );
    canvas.drawLine(
      Offset(cx - size.width / 2 + 2, cy),
      Offset(cx + size.width / 2 - 2, cy),
      crossPaint,
    );
    // center dot
    canvas.drawCircle(Offset(cx, cy), 4, Paint()..color = gold);
  }

  @override
  bool shouldRepaint(_DialPainter old) => false;
}
