import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../providers/task_transitions.dart';

typedef TaskVisual = ({
  TaskTransitionPhase phase,
  TaskColumnKind? target,
  bool beforeCompleted,
  bool afterCompleted,
  DateTime started,
  DateTime phaseAt,
  TaskTransitionCarry? carry,
});

Color _color(TaskColumnKind? target) => switch (target) {
  TaskColumnKind.completed => AppColors.completeHeader,
  TaskColumnKind.late => AppColors.lateHeader,
  TaskColumnKind.upcoming => AppColors.upcomingHeader,
  null => AppColors.error,
};

double _fraction(Duration elapsed, Duration total) =>
    (elapsed.inMicroseconds / total.inMicroseconds).clamp(0.0, 1.0);

double _destinationStrength(DateTime phaseAt, DateTime at) =>
    1 -
    Curves.easeOutCubic.transform(
      _fraction(
        at.difference(phaseAt) - TaskTransitions.destinationHoldDuration,
        TaskTransitions.destinationDuration -
            TaskTransitions.destinationHoldDuration,
      ),
    );

double _creationStrength(DateTime started, DateTime confirmedAt, DateTime at) {
  final hold = started.add(
    TaskTransitions.standaloneDuration - TaskTransitions.settleDuration,
  );
  final fadeAt = confirmedAt.isAfter(hold) ? confirmedAt : hold;
  return Curves.easeOutCubic.transform(
        _fraction(at.difference(started), TaskTransitions.baseDuration),
      ) *
      (1 -
          Curves.easeOutCubic.transform(
            _fraction(at.difference(fadeAt), TaskTransitions.settleDuration),
          ));
}

@visibleForTesting
double taskTransitionCarryStrength(TaskVisual state, DateTime now) {
  final carry = state.carry;
  if (state.phase != TaskTransitionPhase.source || carry == null) return 0;
  final captured = carry.phase == TaskTransitionPhase.creationFinish
      ? _creationStrength(carry.started, carry.destinationAt, carry.capturedAt)
      : _destinationStrength(carry.destinationAt, carry.capturedAt);
  return captured * (1 - taskTransitionStrength(state, now));
}

@visibleForTesting
double taskTransitionStrength(TaskVisual state, DateTime now) {
  final base = _fraction(
    now.difference(state.started),
    TaskTransitions.baseDuration,
  );
  if (state.phase == TaskTransitionPhase.source ||
      state.phase == TaskTransitionPhase.creating ||
      state.phase == TaskTransitionPhase.editing) {
    return Curves.easeOutCubic.transform(base);
  }
  if (state.phase == TaskTransitionPhase.destination) {
    return _destinationStrength(state.phaseAt, now);
  }
  if (state.phase == TaskTransitionPhase.creationFinish) {
    return _creationStrength(state.started, state.phaseAt, now);
  }
  final elapsed = _fraction(
    now.difference(state.phaseAt),
    TaskTransitions.settleDuration,
  );
  final initial = state.phase == TaskTransitionPhase.rollback
      ? Curves.easeOutCubic.transform(
          _fraction(
            state.phaseAt.difference(state.started),
            TaskTransitions.baseDuration,
          ),
        )
      : 1.0;
  return initial * (1 - Curves.easeOutCubic.transform(elapsed));
}

double _strike(TaskVisual state, DateTime now) {
  final from = state.beforeCompleted ? 1.0 : 0.0;
  final to = state.afterCompleted ? 1.0 : 0.0;
  if (state.phase == TaskTransitionPhase.destination ||
      state.phase == TaskTransitionPhase.creationFinish ||
      state.phase == TaskTransitionPhase.creating) {
    return to;
  }
  final progress = Curves.easeInOutCubic.transform(
    _fraction(now.difference(state.started), TaskTransitions.baseDuration),
  );
  if (state.phase == TaskTransitionPhase.source) {
    return from + (to - from) * progress;
  }
  final atFailure = Curves.easeInOutCubic.transform(
    _fraction(
      state.phaseAt.difference(state.started),
      TaskTransitions.baseDuration,
    ),
  );
  final reverse = Curves.easeInOutCubic.transform(
    _fraction(now.difference(state.phaseAt), TaskTransitions.settleDuration),
  );
  return (from + (to - from) * atFailure) * (1 - reverse) + from * reverse;
}

/// Only mounted cards animate; the coordinator finishes offscreen transitions.
class TaskTransitionVisual extends StatefulWidget {
  final TaskVisual visual;
  final Widget child;
  const TaskTransitionVisual({
    super.key,
    required this.visual,
    required this.child,
  });
  @override
  State<TaskTransitionVisual> createState() => _TaskTransitionVisualState();
}

class _TaskTransitionVisualState extends State<TaskTransitionVisual>
    with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  )..repeat();
  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _NebulaPainter(widget.visual, reduced, _clock),
              ),
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _NebulaPainter extends CustomPainter {
  final TaskVisual visual;
  final bool reduced;
  final Animation<double> clock;
  _NebulaPainter(this.visual, this.reduced, this.clock)
    : super(repaint: reduced ? null : clock);
  @override
  void paint(Canvas canvas, Size size) {
    final time = DateTime.now();
    final strength = reduced
        ? (visual.phase == TaskTransitionPhase.source ||
                  visual.phase == TaskTransitionPhase.creating ||
                  visual.phase == TaskTransitionPhase.editing
              ? 0.45
              : 0.0)
        : taskTransitionStrength(visual, time);
    final carry = visual.carry;
    if (!reduced && carry != null) {
      _paintLayer(
        canvas,
        size,
        carry.target,
        taskTransitionCarryStrength(visual, time),
        carry.started,
        carry.capturedAt,
      );
    }
    _paintLayer(canvas, size, visual.target, strength, visual.started, time);
  }

  void _paintLayer(
    Canvas canvas,
    Size size,
    TaskColumnKind? target,
    double strength,
    DateTime started,
    DateTime at,
  ) {
    if (strength <= 0) return;
    final color = _color(target);
    final bounds = Offset.zero & size;
    canvas.drawRect(
      bounds,
      Paint()..color = color.withValues(alpha: 0.24 * strength),
    );
    // Use the visual timeline so a chained source can retain the exact tint
    // and nebula position observed at the interruption, even across columns.
    final motion = reduced
        ? 0.0
        : math.sin(
            at.difference(started).inMicroseconds / 3000000 * math.pi * 2,
          );
    final gradient = RadialGradient(
      center: Alignment(-0.5 + motion * 0.6, -0.35),
      radius: 1.1,
      colors: [
        color.withValues(alpha: 0.32 * strength),
        color.withValues(alpha: 0.06 * strength),
        Colors.transparent,
      ],
    );
    canvas.drawRect(bounds, Paint()..shader = gradient.createShader(bounds));
  }

  @override
  bool shouldRepaint(covariant _NebulaPainter oldDelegate) =>
      oldDelegate.visual != visual || oldDelegate.reduced != reduced;
}

class AnimatedTaskTitle extends StatefulWidget {
  final String text;
  final TextStyle style;
  final bool completed;
  final TaskVisual? visual;
  final double? strikeProgress;
  final int? maxLines;
  final TextOverflow overflow;
  const AnimatedTaskTitle({
    super.key,
    required this.text,
    required this.style,
    required this.completed,
    required this.visual,
    this.strikeProgress,
    this.maxLines,
    this.overflow = TextOverflow.clip,
  });
  @override
  State<AnimatedTaskTitle> createState() => _AnimatedTaskTitleState();
}

class _AnimatedTaskTitleState extends State<AnimatedTaskTitle>
    with SingleTickerProviderStateMixin {
  AnimationController? _clock;
  bool _reduced = false;

  void _syncClock() {
    if (widget.visual == null || _reduced) {
      _clock?.stop();
      return;
    }
    final clock = _clock ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    if (!clock.isAnimating) clock.repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    _syncClock();
  }

  @override
  void didUpdateWidget(covariant AnimatedTaskTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncClock();
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visual = widget.visual;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return CustomPaint(
      foregroundPainter: _StrikePainter(
        text: widget.text,
        style: widget.style,
        direction: Directionality.of(context),
        scaler: MediaQuery.textScalerOf(context),
        visual: visual,
        completed: widget.completed,
        reduced: reduced,
        clock: _clock,
        strikeProgress: widget.strikeProgress,
        maxLines: widget.maxLines,
        overflow: widget.overflow,
      ),
      child: Text(
        widget.text,
        style: widget.style,
        maxLines: widget.maxLines,
        overflow: widget.overflow,
      ),
    );
  }
}

class _StrikePainter extends CustomPainter {
  final String text;
  final TextStyle style;
  final TextDirection direction;
  final TextScaler scaler;
  final TaskVisual? visual;
  final bool completed, reduced;
  final Animation<double>? clock;
  final double? strikeProgress;
  final int? maxLines;
  final TextOverflow overflow;
  _StrikePainter({
    required this.text,
    required this.style,
    required this.direction,
    required this.scaler,
    required this.visual,
    required this.completed,
    required this.reduced,
    required this.clock,
    required this.strikeProgress,
    required this.maxLines,
    required this.overflow,
  }) : super(repaint: visual == null || reduced ? null : clock);
  @override
  void paint(Canvas canvas, Size size) {
    final value = reduced
        ? (completed ? 1.0 : 0.0)
        : strikeProgress ??
              (visual == null
                  ? (completed ? 1.0 : 0.0)
                  : _strike(visual!, DateTime.now()));
    if (value <= 0) return;
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: maxLines,
      ellipsis: overflow == TextOverflow.ellipsis ? '\u2026' : null,
    )..layout(maxWidth: size.width);
    final lines = painter.computeLineMetrics();
    final total = lines.fold<double>(0, (sum, line) => sum + line.width);
    var remaining = total * value;
    final completingAtSource =
        visual != null &&
        (visual!.phase == TaskTransitionPhase.source ||
            visual!.phase == TaskTransitionPhase.rollback) &&
        !visual!.beforeCompleted &&
        visual!.afterCompleted;
    final paint = Paint()
      ..color = completingAtSource
          ? Colors.black
          : style.decorationColor ?? style.color ?? AppColors.textPrimary
      ..strokeWidth = 1.3;
    for (final line in lines) {
      final width = remaining.clamp(0.0, line.width);
      final y = line.baseline - line.ascent * 0.32;
      canvas.drawLine(
        Offset(line.left, y),
        Offset(line.left + width, y),
        paint,
      );
      remaining -= line.width;
    }
    painter.dispose();
  }

  @override
  bool shouldRepaint(covariant _StrikePainter old) =>
      old.visual != visual ||
      old.text != text ||
      old.style != style ||
      old.completed != completed ||
      old.scaler != scaler ||
      old.direction != direction ||
      old.reduced != reduced ||
      old.strikeProgress != strikeProgress ||
      old.maxLines != maxLines ||
      old.overflow != overflow;
}
