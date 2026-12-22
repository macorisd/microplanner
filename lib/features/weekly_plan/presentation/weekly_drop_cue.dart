import 'package:flutter/material.dart';

/// A persistent destination pulse that never changes layout or hit regions.
class WeeklyDropCue extends StatefulWidget {
  const WeeklyDropCue({
    super.key,
    required this.enabled,
    required this.color,
    required this.builder,
  });
  final bool enabled;
  final Color color;

  /// Apply the pulse to the surface's own border, not its padded touch bounds.
  /// A disabled cue supplies BorderSide.none so ordinary styling can be restored.
  final Widget Function(BuildContext, BorderSide) builder;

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
    if (!widget.enabled) return widget.builder(context, BorderSide.none);
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        final intensity = Curves.easeInOutSine.transform(_pulse.value);
        return widget.builder(
          context,
          BorderSide(
            color: widget.color.withValues(alpha: .55 + .45 * intensity),
            width: 1.5 + intensity,
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }
}
