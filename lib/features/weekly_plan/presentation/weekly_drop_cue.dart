import 'package:flutter/material.dart';

/// A persistent destination pulse that never changes layout or hit regions.
class WeeklyDropCue extends StatefulWidget {
  const WeeklyDropCue({
    super.key,
    required this.enabled,
    required this.color,
    required this.child,
    this.radius = 12,
  });
  final bool enabled;
  final Color color;
  final Widget child;
  final double radius;

  @override
  State<WeeklyDropCue> createState() => _WeeklyDropCueState();
}

class _WeeklyDropCueState extends State<WeeklyDropCue>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );

  void _sync() {
    if (widget.enabled && !MediaQuery.disableAnimationsOf(context)) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant WeeklyDropCue oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return AnimatedBuilder(
      animation: _pulse,
      child: widget.child,
      builder: (_, child) => CustomPaint(
        foregroundPainter: WeeklyDropOutline(
          color: widget.color,
          radius: widget.radius,
          intensity: Curves.easeInOutSine.transform(_pulse.value),
        ),
        child: child,
      ),
    );
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }
}

class WeeklyDropOutline extends CustomPainter {
  const WeeklyDropOutline({
    required this.color,
    required this.radius,
    required this.intensity,
  });
  final Color color;
  final double radius, intensity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.shortestSide < 8) return;
    final rect = Offset.zero & size;
    final outer = RRect.fromRectAndRadius(
      rect.deflate(1.5),
      Radius.circular(radius),
    );
    canvas.drawRRect(
      outer,
      Paint()
        ..color = color.withValues(alpha: .55 + .45 * intensity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5 + intensity,
    );
    canvas.drawRRect(
      outer.deflate(2),
      Paint()
        ..color = Colors.white.withValues(alpha: .25 + .55 * intensity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(WeeklyDropOutline oldDelegate) =>
      color != oldDelegate.color ||
      radius != oldDelegate.radius ||
      intensity != oldDelegate.intensity;
}
