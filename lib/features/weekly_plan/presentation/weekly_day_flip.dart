import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/theme/app_motion.dart';

/// Keeps both faces alive and keeps an invisible face out of input/semantics.
class WeeklyDayFlip extends StatefulWidget {
  const WeeklyDayFlip({
    super.key,
    required this.deadlines,
    required this.plan,
    required this.deadline,
    required this.animate,
  });
  final bool deadlines, animate;
  final Widget plan, deadline;
  @override
  State<WeeklyDayFlip> createState() => WeeklyDayFlipState();
}

class WeeklyDayFlipState extends State<WeeklyDayFlip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rotation = AnimationController(
    vsync: this,
    value: widget.deadlines ? 1 : 0,
  );
  bool get acceptsPlanDrop => !_rotation.isAnimating && _rotation.value == 0;
  @override
  void didUpdateWidget(covariant WeeklyDayFlip oldWidget) {
    super.didUpdateWidget(oldWidget);
    final target = widget.deadlines ? 1.0 : 0.0;
    if (_rotation.value == target && !_rotation.isAnimating) return;
    final duration = AppMotion.duration(
      context,
      const Duration(milliseconds: 260),
    );
    if (!widget.animate || duration == Duration.zero) {
      _rotation.value = target;
    } else {
      _rotation.animateTo(
        target,
        duration: duration,
        curve: Curves.easeInOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _rotation,
    builder: (_, _) {
      final back = _rotation.value >= .5;
      Widget face(Widget child, bool visible, double angle) => IgnorePointer(
        ignoring: !visible || _rotation.isAnimating,
        child: ExcludeSemantics(
          excluding: !visible,
          child: Offstage(
            offstage: !visible,
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, .001)
                ..rotateY(angle),
              child: child,
            ),
          ),
        ),
      );
      return Stack(
        fit: StackFit.expand,
        children: [
          face(widget.plan, !back, _rotation.value * math.pi),
          face(widget.deadline, back, (_rotation.value - 1) * math.pi),
        ],
      );
    },
  );
  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }
}
