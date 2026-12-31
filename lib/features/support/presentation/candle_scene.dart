import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

const _sceneHeight = 270.0;
const _minSceneWidth = 340.0;
const _maxLit = 10;
const _candleWidth = 22.0;
const _riseMs = 500.0;
const _igniteDelayMs = 400.0;
const _igniteMs = 600.0;
const _brightenMs = 900.0;
const _flareMs = 1100.0;

int candleSlot(int index) => index.isOdd ? (index + 1) ~/ 2 : -(index ~/ 2);

class CandleFrame {
  const CandleFrame({
    required this.slot,
    required this.rise,
    required this.ignite,
    required this.flicker,
  });

  final int slot;
  final double rise;
  final double ignite;
  final double flicker;
}

class CandleSceneFrame {
  const CandleSceneFrame({
    required this.brightness,
    required this.flare,
    required this.candles,
  });

  final double brightness;
  final double? flare;
  final List<CandleFrame> candles;
}

class CandleScene extends StatefulWidget {
  const CandleScene({super.key, required this.lit});

  final int lit;

  @override
  State<CandleScene> createState() => _CandleSceneState();
}

class _CandleSceneState extends State<CandleScene>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(
    (elapsed) => _now.value = _base + elapsed.inMicroseconds / 1000,
  );
  final _now = ValueNotifier<double>(0);
  final _litAt = <int, double>{};
  double _base = 0;
  double? _flareAt;
  double _brightenFrom = 0;
  double _brightenAt = double.negativeInfinity;
  bool _still = false;

  double get _target => math.min(widget.lit, _maxLit) / _maxLit;

  double get _brightness {
    final progress = ((_now.value - _brightenAt) / _brightenMs).clamp(0.0, 1.0);
    if (progress == 1) return _target;
    return _brightenFrom + (_target - _brightenFrom) * progress;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    if (_still && _ticker.isActive) {
      _ticker.stop();
      _base = _now.value;
      _finishEffects();
    } else if (!_still && !_ticker.isActive) {
      _ticker.start();
    }
  }

  @override
  void didUpdateWidget(CandleScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.lit <= oldWidget.lit || _still) {
      if (widget.lit != oldWidget.lit) _finishEffects();
      return;
    }
    final oldTarget = math.min(oldWidget.lit, _maxLit) / _maxLit;
    final progress = ((_now.value - _brightenAt) / _brightenMs).clamp(0.0, 1.0);
    _brightenFrom += (oldTarget - _brightenFrom) * progress;
    _brightenAt = _now.value;
    _flareAt = _now.value;
    for (var i = oldWidget.lit + 1; i <= math.min(widget.lit, _maxLit); i++) {
      _litAt[i] = _now.value;
    }
  }

  void _finishEffects() {
    _litAt.clear();
    _flareAt = null;
    _brightenAt = double.negativeInfinity;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _now.dispose();
    super.dispose();
  }

  CandleSceneFrame _frame() {
    final flareProgress = _flareAt == null
        ? 1.0
        : (_now.value - _flareAt!) / _flareMs;
    return CandleSceneFrame(
      brightness: _brightness,
      flare: flareProgress < 1 ? flareProgress : null,
      candles: [
        for (var i = 0; i <= math.min(widget.lit, _maxLit); i++)
          _candleFrame(i),
      ],
    );
  }

  CandleFrame _candleFrame(int index) {
    final litFor = _now.value - (_litAt[index] ?? double.negativeInfinity);
    final flickerPeriod = 2200 + index % 4 * 350;
    return CandleFrame(
      slot: candleSlot(index),
      rise: Curves.easeOut.transform((litFor / _riseMs).clamp(0.0, 1.0)),
      ignite: Curves.easeOut.transform(
        ((litFor - _igniteDelayMs) / _igniteMs).clamp(0.0, 1.0),
      ),
      flicker: _still
          ? 0
          : (1 - math.cos(2 * math.pi * _now.value / flickerPeriod)) / 2,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      image: true,
      label: '달력이 켜 둔 촛불 1개와 내가 켠 촛불 ${widget.lit}개',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final scale = math.min(1.0, width / _minSceneWidth);
          return RepaintBoundary(
            child: CustomPaint(
              size: Size(width, (_sceneHeight * scale).roundToDouble()),
              painter: CandleScenePainter(
                frame: _frame,
                scale: scale,
                repaint: _now,
              ),
            ),
          );
        },
      ),
    );
  }
}

class CandleScenePainter extends CustomPainter {
  CandleScenePainter({
    required this.frame,
    required this.scale,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final CandleSceneFrame Function() frame;
  final double scale;

  static const _outerColors = [
    Color(0xFF1B251A),
    Color(0xFF543A1C),
    Color(0xFFECAC46),
  ];
  static const _innerColors = [
    Color(0xFF424224),
    Color(0xFFD08C32),
    Color(0xFFFFF6D6),
  ];
  static final _flameOuter = Path()
    ..moveTo(9, 1)
    ..relativeCubicTo(4, 6.5, 7, 10.5, 7, 16)
    ..relativeArcToPoint(const Offset(-14, 0), radius: const Radius.circular(7))
    ..cubicTo(2, 11.5, 5, 7.5, 9, 1)
    ..close();
  static final _flameInner = Path()
    ..moveTo(9, 10)
    ..relativeCubicTo(2.2, 3.6, 3.7, 5.8, 3.7, 8.6)
    ..relativeArcToPoint(
      const Offset(-7.4, 0),
      radius: const Radius.circular(3.7),
    )
    ..cubicTo(5.3, 15.8, 6.8, 13.6, 9, 10)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final current = frame();
    canvas
      ..clipRect(Offset.zero & size)
      ..scale(scale);
    final width = size.width / scale;

    _paintBackground(canvas, width, current.brightness);
    if (current.flare case final flare?) _paintFlare(canvas, width, flare);
    for (final candle in current.candles) {
      _paintCandle(canvas, width, candle);
    }
    canvas.drawRect(
      Rect.fromLTWH(0, _sceneHeight - 30, width, 31),
      Paint()..color = const Color(0xFF3A2A1B),
    );
  }

  void _paintBackground(Canvas canvas, double width, double brightness) {
    final inner = _mix(_innerColors, brightness);
    final outer = _mix(_outerColors, brightness);
    final radiusX = width * (0.38 + brightness * 0.62);
    final radiusY = _sceneHeight * (0.5 + brightness * 0.5);
    final center = Offset(width / 2, _sceneHeight * 0.48);

    canvas
      ..drawRect(
        Rect.fromLTWH(0, 0, width, _sceneHeight),
        Paint()..color = outer,
      )
      ..save()
      ..translate(center.dx, center.dy)
      ..scale(radiusX, radiusY)
      ..drawCircle(Offset.zero, 1, _glow(Offset.zero, 1, inner, outer))
      ..restore();
  }

  void _paintFlare(Canvas canvas, double width, double progress) {
    final eased = Curves.easeOut.transform(progress);
    final opacity = 0.9 * (1 - eased);
    final radius = 180 * (0.2 + 1.3 * eased) * 0.68;
    final center = Offset(width / 2, 120);
    canvas.drawCircle(
      center,
      radius,
      _glow(
        center,
        radius,
        const Color(0xFFFFFAE1).withValues(alpha: 0.95 * opacity),
        const Color(0x00FFE296),
      ),
    );
  }

  void _paintCandle(Canvas canvas, double width, CandleFrame candle) {
    final height = 104.0 - candle.slot.abs() * 11;
    final left = width / 2 + candle.slot * 30 - _candleWidth / 2;
    final top = _sceneHeight - 26 - height - 34 + 60 * (1 - candle.rise);

    canvas
      ..save()
      ..translate(left, top);
    _paintWax(canvas, height, candle);
    if (candle.ignite > 0) {
      const center = Offset(11, 16);
      canvas.drawCircle(
        center,
        27,
        _glow(
          center,
          27,
          const Color(0xFFFFD678).withValues(alpha: 0.55 * candle.ignite),
          const Color(0x00FFD678),
        ),
      );
    }
    canvas
      ..translate(2, 0)
      ..drawLine(
        const Offset(9, 23),
        const Offset(9, 34),
        Paint()
          ..color = const Color(0xFF4A3A28).withValues(alpha: candle.rise)
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round,
      );
    if (candle.ignite > 0) _paintFlame(canvas, candle);
    canvas.restore();
  }

  void _paintWax(Canvas canvas, double height, CandleFrame candle) {
    final body = RRect.fromRectAndCorners(
      Rect.fromLTWH(0, 33, _candleWidth, height),
      topLeft: const Radius.circular(5),
      topRight: const Radius.circular(5),
      bottomLeft: const Radius.circular(2),
      bottomRight: const Radius.circular(2),
    );
    final color = candle.slot == 0
        ? const Color(0xFFFFF6DF)
        : const Color(0xFFF6E3BD);
    canvas
      ..drawRRect(body, Paint()..color = color.withValues(alpha: candle.rise))
      ..save()
      ..clipRRect(body)
      ..drawRect(
        Rect.fromLTWH(_candleWidth - 5, 33, 5, height),
        Paint()
          ..color = const Color(
            0xFF966028,
          ).withValues(alpha: 0.18 * candle.rise),
      )
      ..restore()
      ..drawRRect(
        body.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = const Color(
            0xFF966028,
          ).withValues(alpha: 0.3 * candle.rise),
      );
  }

  void _paintFlame(Canvas canvas, CandleFrame candle) {
    final size = 0.05 + 0.95 * candle.ignite;
    canvas
      ..save()
      ..translate(9, 28)
      ..scale(
        size * (1 - 0.05 * candle.flicker),
        size * (1 + 0.05 * candle.flicker),
      )
      ..translate(-9, -28)
      ..drawPath(
        _flameOuter,
        Paint()
          ..color = const Color(0xFFF28C28).withValues(alpha: candle.ignite),
      )
      ..drawPath(
        _flameInner,
        Paint()
          ..color = const Color(0xFFFFF0B8).withValues(alpha: candle.ignite),
      )
      ..restore();
  }

  Paint _glow(Offset center, double radius, Color inner, Color outer) => Paint()
    ..shader = RadialGradient(
      colors: [inner, outer],
    ).createShader(Rect.fromCircle(center: center, radius: radius));

  Color _mix(List<Color> stops, double t) => t < 0.5
      ? Color.lerp(stops[0], stops[1], t * 2)!
      : Color.lerp(stops[1], stops[2], t * 2 - 1)!;

  @override
  bool shouldRepaint(CandleScenePainter oldDelegate) => true;
}
