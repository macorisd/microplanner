import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../boards/data/board_catalog.dart';
import '../../boards/data/models/board.dart';
import '../../tasks/data/models/task.dart';
import '../../tasks/providers/task_transitions.dart';
import '../../tasks/presentation/widgets/task_transition_visual.dart';
import '../data/weekly_drag.dart';
import '../data/weekly_plan.dart';
import 'weekly_day_header.dart';

class WeeklyDeadlinePanel extends StatefulWidget {
  const WeeklyDeadlinePanel({
    super.key,
    required this.date,
    required this.tasks,
    required this.boards,
    required this.expanded,
    required this.showCompleted,
    required this.canWrite,
    required this.dragged,
    required this.onEdit,
    required this.onDrag,
    required this.onDragEnd,
    required this.onDragUpdate,
    required this.onFocus,
    required this.initialOffset,
    required this.onScroll,
    this.headerBuilder,
  });
  final String date;
  final List<Task> tasks;
  final Map<String, Board> boards;
  final bool expanded, showCompleted, canWrite;
  final String? dragged;
  final ValueChanged<Task> onEdit;
  final ValueChanged<WeeklyDrag> onDrag;
  final VoidCallback onDragEnd, onFocus;
  final ValueChanged<DragUpdateDetails> onDragUpdate;
  final double initialOffset;
  final ValueChanged<double> onScroll;
  final Widget Function(Widget)? headerBuilder;
  @override
  State<WeeklyDeadlinePanel> createState() => _WeeklyDeadlinePanelState();
}

class _WeeklyDeadlinePanelState extends State<WeeklyDeadlinePanel> {
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: widget.initialOffset,
  )..addListener(() => widget.onScroll(_scroll.offset));
  final Map<String, Timer> _holds = {};
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _clamp());
  }

  void _clamp() {
    if (!mounted || !_scroll.hasClients) return;
    if (_scroll.offset > _scroll.position.maxScrollExtent) {
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    }
  }

  @override
  void didUpdateWidget(covariant WeeklyDeadlinePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final current = {for (final t in widget.tasks) t.id: t};
    for (final id in _holds.keys.toList()) {
      if (current[id]?.isCompleted != true || widget.showCompleted) {
        _holds.remove(id)?.cancel();
      }
    }
    if (!widget.showCompleted && !MediaQuery.disableAnimationsOf(context)) {
      for (final old in oldWidget.tasks) {
        if (!old.isCompleted && current[old.id]?.isCompleted == true) {
          _holds.remove(old.id)?.cancel();
          _holds[old.id] = Timer(TaskTransitions.baseDuration, () {
            if (mounted) setState(() => _holds.remove(old.id));
          });
        }
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _clamp());
  }

  @override
  Widget build(BuildContext context) {
    final timeStyle = Theme.of(context).textTheme.bodyMedium!.copyWith(
      fontSize: 13,
      color: AppColors.textSecondary,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    final priorityStyle = Theme.of(context).textTheme.bodyMedium!.copyWith(
      color: AppColors.textSecondary,
      fontWeight: FontWeight.w700,
      fontSize: 13,
    );
    double columnWidth(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: Directionality.of(context),
      )..layout();
      final width = painter.width.ceilToDouble() + 1;
      painter.dispose();
      return width;
    }

    final scaler = MediaQuery.textScalerOf(context);
    final timeWidth = math.max(
      columnWidth('00:00', timeStyle),
      scaler.scale(44),
    );
    final priorityWidth = math.max(
      columnWidth('!!!', priorityStyle),
      scaler.scale(18),
    );
    final date = PlanDate.parse(widget.date, checkBounds: false);
    final today =
        !widget.expanded && widget.date == PlanDate.key(DateTime.now());
    final valid = date.year >= 1900 && date.year <= 2999;
    final visible = widget.tasks
        .where(
          (t) =>
              widget.showCompleted ||
              !t.isCompleted ||
              _holds.containsKey(t.id) ||
              widget.dragged == t.id,
        )
        .toList();
    return Container(
      key: ValueKey('deadline-panel:${widget.date}'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(widget.expanded ? 0 : 16),
        border: widget.expanded ? null : Border.all(color: AppColors.divider),
      ),
      foregroundDecoration: today
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: AppColors.deadline.withValues(alpha: .55),
              ),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WeeklyDayHeader(
            key: ValueKey('deadline-day-header:${widget.date}'),
            date: date,
            expanded: widget.expanded,
            deadlines: true,
            onFocus: !widget.expanded && valid ? widget.onFocus : null,
            headerBuilder: widget.headerBuilder,
          ),
          Expanded(
            child: Scrollbar(
              controller: _scroll,
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.all(8),
                itemCount: visible.length,
                itemBuilder: (context, index) {
                  final task = visible[index];
                  final board = widget.boards[task.boardId];
                  if (board == null) return const SizedBox.shrink();
                  final color = Color(board.color);
                  return TweenAnimationBuilder<double>(
                    key: ValueKey('deadline:${task.id}'),
                    tween: Tween(
                      begin: task.isCompleted ? 1 : 0,
                      end: task.isCompleted ? 1 : 0,
                    ),
                    duration: AppMotion.duration(
                      context,
                      TaskTransitions.baseDuration,
                    ),
                    curve: Curves.easeInOutCubic,
                    builder: (context, strike, _) => LayoutBuilder(
                      builder: (context, constraints) {
                        Widget row({bool feedback = false}) => Material(
                          color: Colors.transparent,
                          child: InkWell(
                            key: ValueKey(
                              'deadline-row:${task.id}${feedback ? ':feedback' : ''}',
                            ),
                            onTap: !feedback && widget.canWrite
                                ? () => widget.onEdit(task)
                                : null,
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: boardRowBackground(color),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 2,
                                            ),
                                            child: Icon(
                                              boardIcons[board.icon] ??
                                                  Icons.dashboard_rounded,
                                              size: 16,
                                              color: color,
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: AnimatedTaskTitle(
                                              text: task.name,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium!
                                                  .copyWith(
                                                    fontSize: widget.expanded
                                                        ? 16
                                                        : 13,
                                                    height: 1.3,
                                                    color: color,
                                                    decorationColor:
                                                        AppColors.textTertiary,
                                                  ),
                                              completed: task.isCompleted,
                                              visual: null,
                                              strikeProgress: feedback
                                                  ? task.isCompleted
                                                        ? 1
                                                        : 0
                                                  : strike,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (widget.expanded) ...[
                                    const SizedBox(width: 8),
                                    SizedBox(
                                      width: timeWidth,
                                      key: ValueKey('deadline-time:${task.id}'),
                                      child: Text(
                                        DateFormat.Hm().format(
                                          task.deadline.toLocal(),
                                        ),
                                        maxLines: 1,
                                        softWrap: false,
                                        textAlign: TextAlign.right,
                                        style: timeStyle,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(width: 8),
                                  SizedBox(
                                    width: priorityWidth,
                                    key: ValueKey(
                                      'deadline-priority:${task.id}',
                                    ),
                                    child: Text(
                                      '!' * (task.priorityIndex + 1),
                                      maxLines: 1,
                                      softWrap: false,
                                      textAlign: TextAlign.center,
                                      style: priorityStyle,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                        final data = DeadlineDrag(task.id);
                        final feedback = SizedBox(
                          width: constraints.maxWidth,
                          child: row(feedback: true),
                        );
                        final content = IgnorePointer(
                          ignoring: widget.dragged == task.id,
                          child: ExcludeSemantics(
                            excluding: widget.dragged == task.id,
                            child: Opacity(
                              opacity: widget.dragged == task.id ? 0 : 1,
                              child: row(),
                            ),
                          ),
                        );
                        if (!widget.canWrite) return content;
                        final android =
                            Theme.of(context).platform ==
                            TargetPlatform.android;
                        return android
                            ? LongPressDraggable<WeeklyDrag>(
                                data: data,
                                feedback: feedback,
                                onDragStarted: () => widget.onDrag(data),
                                onDragUpdate: widget.onDragUpdate,
                                onDragEnd: (_) => widget.onDragEnd(),
                                child: content,
                              )
                            : Draggable<WeeklyDrag>(
                                data: data,
                                feedback: feedback,
                                onDragStarted: () => widget.onDrag(data),
                                onDragUpdate: widget.onDragUpdate,
                                onDragEnd: (_) => widget.onDragEnd(),
                                child: content,
                              );
                      },
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    for (final timer in _holds.values) {
      timer.cancel();
    }
    _scroll.dispose();
    super.dispose();
  }
}
