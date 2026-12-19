import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../core/data/workspace_controller.dart';
import '../../../core/data/workspace_snapshot.dart';
import '../../../core/data/workspace_submission.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../boards/data/board_catalog.dart';
import '../../tasks/presentation/widgets/task_transition_visual.dart';
import '../../tasks/providers/task_transitions.dart';
import '../data/weekly_actions.dart';
import '../data/weekly_plan.dart';
import '../data/weekly_view_storage.dart';
import 'weekly_dialogs.dart';
import 'weekly_action_dialogs.dart';

class WeeklyPlanScreen extends StatefulWidget {
  const WeeklyPlanScreen({super.key});
  @override
  State<WeeklyPlanScreen> createState() => _WeeklyPlanScreenState();
}

class _WeeklyPlanScreenState extends State<WeeklyPlanScreen> {
  DateTime _anchor = DateTime.now();
  String? _focused;
  String? _dragged;
  bool _overWeekEdge = false;
  WeeklyDropAction? _hoveredAction;
  final _dragPosition = ValueNotifier<Offset?>(null);
  final _dragWeekOffset = ValueNotifier<double?>(null);
  String? _reveal;
  String? _owner;
  WeeklyViewStorage? _storage;
  final _weekOffsets = <String, double>{};
  final _dayOffsets = <String, double>{};
  int _firstWeekday = 1;
  int _restoration = 0;
  LocalHistoryEntry? _focusHistory;
  Timer? _persistTimer;
  bool _loaded = false;
  bool _modal = false;
  bool _disposing = false;
  int _navigation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    final workspace = context.read<WorkspaceController>();
    _owner = workspace.ownerId;
    _storage = context.read<WeeklyViewStorage?>();
    final version = _navigation;
    final lastWeek = (workspace.outbox?.projected ?? workspace.snapshot)
        .weeklyPreferences
        .openLastWeek;
    if (_owner != null && _storage != null) {
      _storage!
          .read(_owner!)
          .then((value) {
            if (!mounted ||
                value == null ||
                version != _navigation ||
                workspace.ownerId != _owner) {
              return;
            }
            try {
              final anchor = PlanDate.parse(value['anchor'] as String);
              final first = workspace.snapshot.weeklyPreferences.firstWeekday;
              final sameWeek =
                  PlanDate.key(PlanDate.start(anchor, first)) ==
                  PlanDate.key(PlanDate.start(_anchor, first));
              setState(() {
                if (lastWeek) _anchor = anchor;
                if (lastWeek || sameWeek) {
                  final offset = (value['scroll'] as num?)?.toDouble() ?? 0;
                  if (offset.isFinite && offset >= 0) {
                    _weekOffsets[PlanDate.key(PlanDate.start(_anchor, first))] =
                        offset;
                  }
                  _restoration++;
                  final offsets = value['days'];
                  if (offsets is Map) {
                    for (final entry in offsets.entries.take(32)) {
                      PlanDate.parse(entry.key as String);
                      final offset = (entry.value as num).toDouble();
                      if (offset.isFinite && offset >= 0) {
                        _dayOffsets[entry.key as String] = offset;
                      }
                    }
                  }
                }
              });
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted ||
                    version != _navigation ||
                    !(lastWeek || sameWeek)) {
                  return;
                }
                if (value['focus'] is String) {
                  try {
                    _focus(
                      PlanDate.key(PlanDate.parse(value['focus'] as String)),
                    );
                  } catch (_) {}
                }
              });
            } catch (_) {
              /* A damaged view preference never blocks the planner. */
            }
          })
          .catchError((Object _) {});
    }
  }

  void _persistSoon() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 250), _persist);
  }

  void _persist() {
    final owner = _owner;
    if (owner == null || _storage == null) return;
    while (_dayOffsets.length > 32) {
      _dayOffsets.remove(_dayOffsets.keys.first);
    }
    while (_weekOffsets.length > 32) {
      _weekOffsets.remove(_weekOffsets.keys.first);
    }
    _storage!
        .write(owner, {
          'anchor': PlanDate.key(_anchor),
          'focus': _focused,
          'scroll':
              _weekOffsets[PlanDate.key(
                PlanDate.start(_anchor, _firstWeekday),
              )] ??
              0,
          'days': _dayOffsets,
        })
        .catchError((Object _) {});
  }

  bool _week(int delta) {
    final next = PlanDate.add(_anchor, delta * 7);
    if (next.year < 1900 || next.year > 2999) return false;
    _navigation++;
    setState(() {
      _anchor = next;
      if (_focused != null) {
        _focused = PlanDate.key(
          PlanDate.add(PlanDate.parse(_focused!), delta * 7),
        );
      }
    });
    _persistSoon();
    return true;
  }

  void _selectWeek(DateTime week) {
    final previous = PlanDate.start(_anchor, _firstWeekday);
    if (week == previous) return;
    final shift = week.difference(previous).inDays;
    _navigation++;
    setState(() {
      _anchor = week.year < 1900 ? DateTime.utc(1900) : week;
      if (_focused != null) {
        _focused = PlanDate.key(PlanDate.add(PlanDate.parse(_focused!), shift));
      }
    });
    _persistSoon();
  }

  void _focus(String date) {
    final selected = PlanDate.parse(date, checkBounds: false);
    if (selected.year < 1900 || selected.year > 2999) return;
    _navigation++;
    setState(() {
      _focused = date;
      _anchor = PlanDate.parse(date);
    });
    _focusHistory ??= LocalHistoryEntry(
      onRemove: () {
        _focusHistory = null;
        _focusRegistered = false;
        if (!_disposing && mounted) {
          setState(() => _focused = null);
          _persistSoon();
        }
      },
    );
    if (ModalRoute.of(context)?.willHandlePopInternally != true ||
        _focusHistory != null) {
      // Only register each entry once; subsequent day tabs keep the same level.
      if (!_focusRegistered) {
        ModalRoute.of(context)?.addLocalHistoryEntry(_focusHistory!);
        _focusRegistered = true;
      }
    }
    _persistSoon();
  }

  bool _focusRegistered = false;

  void _unfocusDay() {
    _focusRegistered = false;
    _focusHistory?.remove();
    if (_focused != null && mounted) setState(() => _focused = null);
  }

  Future<void> _jump() async {
    if (_modal || _dragged != null) return;
    _modal = true;
    try {
      final date = await chooseWeeklyDate(context, _anchor);
      if (!mounted || date == null) return;
      _navigation++;
      _unfocusDay();
      setState(() => _anchor = date);
      _persistSoon();
    } finally {
      _modal = false;
    }
  }

  void _today() {
    final date = DateTime.now();
    _navigation++;
    _unfocusDay();
    setState(() => _anchor = date);
    _persistSoon();
  }

  Future<void> _run(Future<bool> Function() action) async {
    final workspace = context.read<WorkspaceController>();
    final result = await WorkspaceSubmission.capture(action).accepted;
    if (!result && mounted && workspace.ownerId == _owner) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            workspace.error ??
                'This action could not be completed. Your saved plan has been kept.',
          ),
        ),
      );
    }
  }

  Future<void> _edit(String date, [String? placementId]) async {
    if (_modal) return;
    _modal = true;
    final workspace = context.read<WorkspaceController>();
    final before = {
      for (final p in WeeklyActions(workspace).data.weeklyPlacements) p.id,
    };
    try {
      await showMotionDialog<void>(
        context: context,
        builder: (_) => WeeklyItemDialog(date: date, placementId: placementId),
      );
      if (!mounted || workspace.ownerId != _owner || placementId != null) {
        return;
      }
      final added = WeeklyActions(workspace).data.weeklyPlacements
          .where((p) => !before.contains(p.id) && p.date == date)
          .firstOrNull;
      if (added != null) setState(() => _reveal = added.id);
    } finally {
      _modal = false;
    }
  }

  void _finishDrag() {
    if (!mounted || _disposing) return;
    _dragPosition.value = null;
    _dragWeekOffset.value = null;
    _hoveredAction = null;
    if (_dragged != null) {
      setState(() {
        _dragged = null;
        _overWeekEdge = false;
      });
    }
  }

  void _updateDrag(DragUpdateDetails details) {
    if (!mounted || _disposing || _dragged == null) return;
    _dragPosition.value = _hoveredAction == null
        ? details.globalPosition
        : null;
  }

  void _dropAction(String id, WeeklyDropAction action) {
    if (_modal) return;
    if (action == WeeklyDropAction.complete) {
      _finishDrag();
      unawaited(
        _run(
          () => WeeklyActions(
            context.read<WorkspaceController>(),
          ).toggleCompletion(id),
        ),
      );
      return;
    }
    _modal = true;
    _finishDrag();
    // Let the avatar and its targets detach before opening a modal route.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || context.read<WorkspaceController>().ownerId != _owner) {
        _modal = false;
        return;
      }
      try {
        await performWeeklyDropAction(
          context,
          id,
          action,
          onWrite: (action) => unawaited(_run(action)),
        );
      } finally {
        _modal = false;
      }
    });
  }

  void _moveToDate(String id) {
    if (_modal) return;
    _modal = true;
    _finishDrag();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted || context.read<WorkspaceController>().ownerId != _owner) {
          return;
        }
        final actions = WeeklyActions(context.read<WorkspaceController>());
        final placement = actions.data.weeklyPlacements
            .where((p) => p.id == id)
            .firstOrNull;
        if (placement == null ||
            actions.itemLocked(placement.itemId) ||
            actions.dayLocked(placement.date)) {
          return;
        }
        final date = await chooseWeeklyDate(
          context,
          PlanDate.parse(placement.date),
          title: 'Move to date',
        );
        if (date != null &&
            mounted &&
            actions.active &&
            PlanDate.key(date) != placement.date) {
          unawaited(_run(() => actions.move(id, PlanDate.key(date))));
        }
      } finally {
        _modal = false;
      }
    });
  }

  @override
  void dispose() {
    _disposing = true;
    _persistTimer?.cancel();
    _persist();
    _dragPosition.dispose();
    _dragWeekOffset.dispose();
    _focusHistory?.remove();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final workspace = context.watch<WorkspaceController>();
    final actions = WeeklyActions(workspace);
    final data = actions.data;
    final preferences = data.weeklyPreferences;
    _firstWeekday = preferences.firstWeekday;
    final start = PlanDate.start(
      _focused == null ? _anchor : PlanDate.parse(_focused!),
      preferences.firstWeekday,
    );
    final tasks = {for (final task in data.tasks) task.id: task};
    final boards = {for (final board in data.boards) board.id: board};
    final items = <String, WeeklyItem>{};
    final colors = <String, int>{};
    final icons = <String, IconData>{};
    final iconColors = <String, int>{};
    for (final item in data.weeklyItems) {
      final task = tasks[item.taskId];
      final board = boards[task?.boardId];
      items[item.id] = task == null
          ? item
          : WeeklyItem.fromTask(item.id, task, textColor: item.textColor);
      colors[item.id] = item.textColor ?? board?.color ?? 0xff000000;
      iconColors[item.id] = board?.color ?? 0xff000000;
      if (board != null) {
        icons[item.id] = boardIcons[board.icon] ?? Icons.dashboard_rounded;
      }
    }
    final android = Theme.of(context).platform == TargetPlatform.android;
    Widget panel(String date) => _DayPanel(
      key: ValueKey('panel:$date'),
      date: date,
      data: data,
      items: items,
      colors: colors,
      icons: icons,
      iconColors: iconColors,
      actions: actions,
      focused: _focused != null,
      initialOffset: _dayOffsets[date] ?? 0,
      reveal: _reveal,
      dragged: _dragged,
      onScroll: (offset) {
        _dayOffsets[date] = offset;
        _persistSoon();
      },
      onFocus: () => _focus(date),
      onNew: () => _edit(date),
      onEdit: (id) => _edit(date, id),
      onMove: (id, beforeId) {
        _finishDrag();
        _run(() => actions.move(id, date, beforeId: beforeId));
      },
      onDrag: (id) {
        _dragWeekOffset.value =
            _weekOffsets[PlanDate.key(
              PlanDate.start(PlanDate.parse(date), _firstWeekday),
            )] ??
            0;
        setState(() => _dragged = id);
      },
      onDragUpdate: _updateDrag,
      onDragEnd: _finishDrag,
    );
    Widget weekPage(DateTime pageStart) {
      final days = [
        for (var index = 0; index < 7; index++)
          PlanDate.key(PlanDate.add(pageStart, index)),
      ];
      final focus = _focused == null
          ? null
          : PlanDate.key(
              PlanDate.add(
                pageStart,
                PlanDate.parse(_focused!).difference(start).inDays,
              ),
            );
      bool valid(String date) {
        final year = PlanDate.parse(date, checkBounds: false).year;
        return year >= 1900 && year <= 2999;
      }

      return RepaintBoundary(
        key: ValueKey('weekly-week:${PlanDate.key(pageStart)}'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (focus != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Back to week',
                      onPressed: _unfocusDay,
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    Expanded(
                      child: Wrap(
                        spacing: 4,
                        children: [
                          for (final date in days)
                            DragTarget<String>(
                              onWillAcceptWithDetails: (details) =>
                                  valid(date) &&
                                  !actions.dayLocked(date) &&
                                  data.weeklyPlacements.any(
                                    (p) => p.id == details.data,
                                  ),
                              onAcceptWithDetails: (details) {
                                _finishDrag();
                                _run(() => actions.move(details.data, date));
                              },
                              builder: (context, candidates, rejected) =>
                                  ChoiceChip(
                                    label: Text(
                                      DateFormat.E().format(
                                        PlanDate.parse(
                                          date,
                                          checkBounds: false,
                                        ),
                                      ),
                                    ),
                                    selected:
                                        focus == date || candidates.isNotEmpty,
                                    onSelected: valid(date)
                                        ? (_) => _focus(date)
                                        : null,
                                  ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: focus != null
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                      child: panel(focus),
                    )
                  : _WeekGrid(
                      days: days,
                      android: android,
                      restoration: _restoration,
                      initialOffset: _weekOffsets[PlanDate.key(pageStart)] ?? 0,
                      onScroll: (offset) {
                        _weekOffsets[PlanDate.key(pageStart)] = offset;
                        _persistSoon();
                      },
                      panel: panel,
                      dragPosition: _dragPosition,
                      dragOffset: _dragWeekOffset,
                    ),
            ),
          ],
        ),
      );
    }

    final draggedPlacement = data.weeklyPlacements
        .where((p) => p.id == _dragged)
        .firstOrNull;
    final draggedItem = items[draggedPlacement?.itemId];
    final range =
        '${DateFormat('d MMM').format(start)} – ${DateFormat('d MMM y').format(PlanDate.add(start, 6))}';
    final navigation = Row(
      key: const ValueKey('weekly-week-navigation'),
      children: [
        IconButton(
          tooltip: _focused == null
              ? 'Previous week'
              : 'Previous week, same day',
          onPressed: () => _week(-1),
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Expanded(
          child: DragTarget<String>(
            onWillAcceptWithDetails: (details) =>
                details.data == _dragged &&
                draggedPlacement != null &&
                !actions.itemLocked(draggedPlacement.itemId) &&
                !actions.dayLocked(draggedPlacement.date),
            onAcceptWithDetails: (details) => _moveToDate(details.data),
            builder: (context, candidates, rejected) => DecoratedBox(
              decoration: _dragged != null
                  ? _weekNavigationDecoration(candidates.isNotEmpty)
                  : const BoxDecoration(),
              child: TextButton(
                key: const ValueKey('weekly-week-selector'),
                onPressed: _jump,
                style: _dragged == null
                    ? null
                    : TextButton.styleFrom(
                        animationDuration: Duration.zero,
                        backgroundColor: Colors.transparent,
                        foregroundColor: Colors.white,
                        overlayColor: Colors.transparent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      range,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (preferences.showWeekNumbers)
                      Text(
                        PlanDate.isoLabel(start),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 11),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Next week',
          onPressed: () => _week(1),
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
    final todayAction = _TodayDragTarget(
      dragging: _dragged != null,
      accepts: (id) =>
          id == _dragged && data.weeklyPlacements.any((p) => p.id == id),
      onToday: _today,
    );
    final currentWeek = PlanDate.start(
      DateTime.now(),
      preferences.firstWeekday,
    );
    final weekDirection = start.compareTo(currentWeek);
    final direction = Directionality.of(context);
    final todayTheme = TextButtonTheme.of(context).style;
    double textWidth(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: direction,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final todayWidth = math.max(
      64.0,
      textWidth(
            'Today',
            todayTheme?.textStyle?.resolve({}) ??
                Theme.of(context).textTheme.labelLarge!,
          ) +
          (todayTheme?.padding?.resolve({})?.resolve(direction).horizontal ??
              24),
    );
    double navigationWidth(double available) => math.min(
      android ? available : 360,
      math.max(0, available - todayWidth - 4),
    );
    Widget weekControls(double available) => Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (weekDirection > 0) ...[
            SizedBox(width: todayWidth, child: todayAction),
            const SizedBox(width: 4),
          ],
          SizedBox(width: navigationWidth(available), child: navigation),
          if (weekDirection < 0) ...[
            const SizedBox(width: 4),
            SizedBox(width: todayWidth, child: todayAction),
          ],
        ],
      ),
    );
    final titleStyle = Theme.of(context).textTheme.titleLarge!;
    final title = Text('Weekly Plan', style: titleStyle);
    final refresh = IconButton(
      tooltip: 'Refresh cloud data',
      onPressed: workspace.isLoading ? null : workspace.refresh,
      icon: const Icon(Icons.refresh_rounded),
    );
    return Focus(
      autofocus: true,
      child: CallbackShortcuts(
        bindings: {
          if (_focused != null)
            const SingleActivator(LogicalKeyboardKey.escape): _unfocusDay,
          const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () =>
              _week(-1),
          const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): () =>
              _week(1),
        },
        child: Listener(
          onPointerUp: (_) => scheduleMicrotask(_finishDrag),
          onPointerCancel: (_) => _finishDrag(),
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    key: const ValueKey('weekly-toolbar'),
                    padding: EdgeInsets.fromLTRB(
                      android ? 12 : 24,
                      12,
                      android ? 12 : 24,
                      8,
                    ),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final width = constraints.maxWidth;
                        if (android) return weekControls(width);
                        final sides =
                            math.max(
                              textWidth('Weekly Plan', titleStyle),
                              48.0,
                            ) +
                            8;
                        final titleRow = Row(
                          children: [
                            Expanded(child: title),
                            refresh,
                          ],
                        );
                        if (width >=
                            navigationWidth(width) +
                                todayWidth +
                                4 +
                                sides * 2) {
                          return Stack(
                            alignment: Alignment.center,
                            children: [titleRow, weekControls(width)],
                          );
                        }
                        return Column(
                          children: [
                            titleRow,
                            const SizedBox(height: 4),
                            weekControls(width),
                          ],
                        );
                      },
                    ),
                  ),
                  Expanded(
                    child: _WeeklyDragActions(
                      hidden: _overWeekEdge,
                      placementId: draggedPlacement?.id,
                      completed: draggedPlacement?.isCompleted ?? false,
                      linked:
                          draggedItem?.taskId != null &&
                          tasks.containsKey(draggedItem!.taskId),
                      enabled:
                          draggedPlacement != null &&
                          !actions.itemLocked(draggedPlacement.itemId) &&
                          !actions.dayLocked(draggedPlacement.date),
                      android: android,
                      focused: _focused != null,
                      dragOffset: _dragWeekOffset,
                      onHover: (action) {
                        _hoveredAction = action;
                        if (action != null) _dragPosition.value = null;
                      },
                      onAction: (action) => _dropAction(_dragged!, action),
                      child: _WeekPager(
                        key: ValueKey(preferences.firstWeekday),
                        week: start,
                        android: android,
                        draggingItem: _dragged != null,
                        restoration: _restoration,
                        onWeek: _selectWeek,
                        builder: weekPage,
                      ),
                    ),
                  ),
                ],
              ),
              if (_dragged != null) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: _WeekEdge(
                    direction: -1,
                    onWeek: _week,
                    onHover: _edgeHover,
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: _WeekEdge(
                    direction: 1,
                    onWeek: _week,
                    onHover: _edgeHover,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _edgeHover(bool hovering) {
    if (!mounted ||
        _disposing ||
        _dragged == null ||
        hovering == _overWeekEdge) {
      return;
    }
    setState(() => _overWeekEdge = hovering);
  }
}

class _TodayDragTarget extends StatefulWidget {
  const _TodayDragTarget({
    required this.accepts,
    required this.onToday,
    required this.dragging,
  });
  final bool dragging;
  final bool Function(String) accepts;
  final VoidCallback onToday;

  @override
  State<_TodayDragTarget> createState() => _TodayDragTargetState();
}

class _TodayDragTargetState extends State<_TodayDragTarget> {
  Timer? _timer;

  void _cancel() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DragTarget<String>(
    onWillAcceptWithDetails: (details) {
      if (!widget.accepts(details.data)) return false;
      _cancel();
      _timer = Timer(_weekNavigationDwell, () {
        if (mounted && widget.accepts(details.data)) widget.onToday();
      });
      return true;
    },
    onLeave: (_) => _cancel(),
    onAcceptWithDetails: (_) {
      _cancel();
      widget.onToday();
    },
    builder: (_, candidates, _) => Container(
      key: const ValueKey('weekly-today-surface'),
      decoration: widget.dragging
          ? _weekNavigationDecoration(candidates.isNotEmpty)
          : null,
      child: TextButton(
        key: const ValueKey('weekly-today'),
        onPressed: widget.onToday,
        style: !widget.dragging
            ? null
            : TextButton.styleFrom(
                backgroundColor: Colors.transparent,
                foregroundColor: Colors.white,
                overlayColor: Colors.transparent,
                animationDuration: Duration.zero,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
        child: const Text('Today'),
      ),
    ),
  );
}

class _WeekPager extends StatefulWidget {
  const _WeekPager({
    super.key,
    required this.week,
    required this.android,
    required this.draggingItem,
    required this.restoration,
    required this.onWeek,
    required this.builder,
  });
  final DateTime week;
  final bool android, draggingItem;
  final int restoration;
  final ValueChanged<DateTime> onWeek;
  final Widget Function(DateTime) builder;

  @override
  State<_WeekPager> createState() => _WeekPagerState();
}

class _WeekPagerState extends State<_WeekPager> {
  late final _first = PlanDate.start(DateTime.utc(1900), widget.week.weekday);
  late final _last = PlanDate.start(
    DateTime.utc(2999, 12, 31),
    widget.week.weekday,
  );
  late final _pages = PageController(
    initialPage: _index(widget.week),
    keepPage: false,
  );
  int? _target, _dragStartPage;
  int? _shortcutSlot;
  DateTime? _shortcutWeek;
  bool _rebasing = false;
  int _movement = 0;
  double _reducedSwipe = 0;

  int _index(DateTime week) => week.difference(_first).inDays ~/ 7;
  DateTime _date(int index) => PlanDate.add(_first, index * 7);
  int get _count => _index(_last) + 1;
  int get _current =>
      (_pages.page ?? _index(widget.week)).round().clamp(0, _count - 1);

  @override
  void didUpdateWidget(covariant _WeekPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.week != oldWidget.week) {
      _moveTo(
        _index(widget.week),
        jump: widget.restoration != oldWidget.restoration,
      );
    }
  }

  void _report(int index) {
    final date = _date(index);
    if (date != widget.week) widget.onWeek(date);
  }

  void _moveTo(int index, {bool jump = false}) {
    final movement = ++_movement;
    final previousTarget = _target;
    if (_shortcutSlot != null) {
      _shortcutSlot = null;
      _shortcutWeek = null;
      if (_pages.hasClients && previousTarget != null) {
        _rebase(previousTarget);
      }
    }
    _target = index;
    _dragStartPage = null;
    if (!_pages.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && movement == _movement) _moveTo(index, jump: jump);
      });
      return;
    }
    if (jump || MediaQuery.disableAnimationsOf(context)) {
      _rebase(index);
      _target = null;
      return;
    }
    final distance = index - (_pages.page ?? index);
    if (distance.abs() > 1) {
      // Show the actual destination in the adjacent slot, then rebase without
      // painting intermediate weeks or changing the selected logical date.
      final slot = _current + (distance > 0 ? 1 : -1);
      setState(() {
        _shortcutSlot = slot;
        _shortcutWeek = _date(index);
      });
      _animateTo(slot, index, movement);
      return;
    }
    _animateTo(index, index, movement);
  }

  void _animateTo(int slot, int index, int movement) {
    _pages
        .animateToPage(slot, duration: AppMotion.normal, curve: AppMotion.curve)
        .then((_) {
          if (!mounted || movement != _movement) return;
          if (_shortcutSlot != null) {
            setState(() {
              _shortcutSlot = null;
              _shortcutWeek = null;
            });
            _rebase(index);
          }
          _target = null;
          _report(_current);
        });
  }

  bool _onScroll(ScrollNotification notification) {
    if (_rebasing ||
        notification.depth != 0 ||
        notification.metrics.axis != Axis.horizontal) {
      return false;
    }
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _movement++;
      _target = null;
      _dragStartPage = _current;
    } else if (notification is ScrollEndNotification) {
      final current = _current;
      if (_target != null && _target != current) return false;
      _target = null;
      _dragStartPage = null;
      _report(current);
    }
    return false;
  }

  void _rebase(int index) {
    _rebasing = true;
    try {
      _pages.jumpToPage(index);
    } finally {
      _rebasing = false;
    }
  }

  void _cancelSwipe() {
    _reducedSwipe = 0;
    final start = _dragStartPage;
    if (start == null) return;
    // Cancel after the recognizer finishes its own ballistic activity.
    _target = start;
    scheduleMicrotask(() {
      if (mounted) _moveTo(start);
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerCancel: (_) => _cancelSwipe(),
      child: GestureDetector(
        onHorizontalDragStart: widget.android && reduced && !widget.draggingItem
            ? (_) => _reducedSwipe = 0
            : null,
        onHorizontalDragUpdate:
            widget.android && reduced && !widget.draggingItem
            ? (details) => _reducedSwipe += details.delta.dx
            : null,
        onHorizontalDragEnd: widget.android && reduced && !widget.draggingItem
            ? (details) {
                if (_reducedSwipe.abs() > 48 ||
                    (_reducedSwipe.abs() > 8 &&
                        (details.primaryVelocity ?? 0).abs() > 300)) {
                  final next =
                      _index(widget.week) + (_reducedSwipe < 0 ? 1 : -1);
                  if (next >= 0 && next < _count) _report(next);
                }
              }
            : null,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: PageView.builder(
            key: const ValueKey('weekly-week-pager'),
            controller: _pages,
            pageSnapping: false,
            physics: widget.android && !widget.draggingItem && !reduced
                ? const _WeekScrollPhysics(parent: ClampingScrollPhysics())
                : const NeverScrollableScrollPhysics(),
            itemCount: _count,
            itemBuilder: (_, index) => widget.builder(
              index == _shortcutSlot ? _shortcutWeek! : _date(index),
            ),
          ),
        ),
      ),
    );
  }
}

/// Keep finger tracking native, then settle with the arrow transition's timing.
class _WeekScrollPhysics extends ScrollPhysics {
  const _WeekScrollPhysics({super.parent});

  @override
  _WeekScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _WeekScrollPhysics(parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (position.outOfRange || position is! PageMetrics) {
      return super.createBallisticSimulation(position, velocity);
    }
    var page = position.page ?? 0;
    final tolerance = toleranceFor(position);
    if (velocity < -tolerance.velocity) {
      page -= 0.5;
    } else if (velocity > tolerance.velocity) {
      page += 0.5;
    }
    final target = (page.round() * position.viewportDimension)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if ((target - position.pixels).abs() < tolerance.distance) return null;
    return _WeekSettle(position.pixels, target);
  }
}

class _WeekSettle extends Simulation {
  _WeekSettle(this.start, this.end);
  final double start, end;
  static final _seconds = AppMotion.normal.inMicroseconds / 1000000;

  @override
  double x(double time) =>
      start +
      (end - start) * AppMotion.curve.transform((time / _seconds).clamp(0, 1));

  @override
  double dx(double time) {
    if (isDone(time)) return 0;
    const step = 0.0001;
    return (x(time + step) - x(time)) / step;
  }

  @override
  bool isDone(double time) => time >= _seconds;
}

class _WeekGrid extends StatefulWidget {
  const _WeekGrid({
    required this.days,
    required this.android,
    required this.initialOffset,
    required this.restoration,
    required this.onScroll,
    required this.panel,
    required this.dragPosition,
    required this.dragOffset,
  });
  final List<String> days;
  final bool android;
  final double initialOffset;
  final int restoration;
  final ValueChanged<double> onScroll;
  final Widget Function(String) panel;
  final ValueNotifier<Offset?> dragPosition;
  final ValueNotifier<double?> dragOffset;

  @override
  State<_WeekGrid> createState() => _WeekGridState();
}

class _WeekGridState extends State<_WeekGrid> {
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: widget.dragOffset.value ?? widget.initialOffset,
  )..addListener(_scrolled);
  Timer? _autoScroll;
  double _direction = 0;
  bool _syncing = false;
  late double _normalOffset = widget.initialOffset;

  void _scrolled() {
    if (_syncing) return;
    _normalOffset = _scroll.offset;
    widget.onScroll(_scroll.offset);
    if (widget.dragOffset.value != null) {
      widget.dragOffset.value = _scroll.offset;
    }
  }

  void _syncDragOffset() {
    if (!_scroll.hasClients) return;
    final offset = (widget.dragOffset.value ?? _normalOffset).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    if (offset == _scroll.offset) return;
    _syncing = true;
    _scroll.jumpTo(offset);
    _syncing = false;
  }

  void _trackDrag() {
    final point = widget.dragPosition.value;
    final box = context.findRenderObject();
    if (point == null ||
        box is! RenderBox ||
        !box.hasSize ||
        !_scroll.hasClients) {
      _stopDragScroll();
      return;
    }
    final local = box.globalToLocal(point);
    if (!(Offset.zero & box.size).contains(local)) {
      _stopDragScroll();
      return;
    }
    _direction = local.dy < 40
        ? -1
        : local.dy > box.size.height - 40
        ? 1
        : 0;
    if (_direction == 0) {
      _stopDragScroll();
      return;
    }
    _autoScroll ??= Timer.periodic(const Duration(milliseconds: 32), (_) {
      if (!_scroll.hasClients) return;
      final next = (_scroll.offset + _direction * 8).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      if (next != _scroll.offset) _scroll.jumpTo(next);
    });
  }

  void _stopDragScroll() {
    _autoScroll?.cancel();
    _autoScroll = null;
  }

  void _restore() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncDragOffset();
    });
  }

  @override
  void initState() {
    super.initState();
    widget.dragPosition.addListener(_trackDrag);
    widget.dragOffset.addListener(_syncDragOffset);
    _restore();
  }

  @override
  void didUpdateWidget(covariant _WeekGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.restoration != widget.restoration) {
      _normalOffset = widget.initialOffset;
      _restore();
    }
  }

  @override
  void dispose() {
    widget.dragPosition.removeListener(_trackDrag);
    widget.dragOffset.removeListener(_syncDragOffset);
    _stopDragScroll();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = _weekColumns(
        context,
        widget.android,
        constraints.maxWidth,
      );
      final rows = (7 / columns).ceil();
      final height = _weekDayHeight(constraints.maxHeight, rows);
      return GridView.builder(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
        itemCount: 7,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
          mainAxisExtent: height,
        ),
        itemBuilder: (_, index) => widget.panel(widget.days[index]),
      );
    },
  );
}

int _weekColumns(BuildContext context, bool android, double width) {
  final scale = MediaQuery.textScalerOf(context).scale(14);
  return !android && width >= 1050 && scale < 20
      ? 7
      : (width < 300 || scale > 24 ? 1 : 2);
}

double _weekDayHeight(double available, int rows) =>
    math.max(160.0, (available - 24 - (rows - 1) * 8) / rows);

/// Owns one stationary set of actions behind the horizontally moving days.
/// Day targets win hit testing; the ancestor handles drops in the empty slot.
class _WeeklyDragActions extends StatefulWidget {
  const _WeeklyDragActions({
    required this.placementId,
    required this.hidden,
    required this.linked,
    required this.completed,
    required this.enabled,
    required this.android,
    required this.focused,
    required this.dragOffset,
    required this.onHover,
    required this.onAction,
    required this.child,
  });
  final String? placementId;
  final bool hidden;
  final bool linked, completed, enabled, android, focused;
  final ValueNotifier<double?> dragOffset;
  final ValueChanged<WeeklyDropAction?> onHover;
  final ValueChanged<WeeklyDropAction> onAction;
  final Widget child;

  @override
  State<_WeeklyDragActions> createState() => _WeeklyDragActionsState();
}

class _WeeklyDragActionsState extends State<_WeeklyDragActions> {
  WeeklyDropAction? _hovered;
  Rect _rect = Rect.zero;
  int _columns = 2;
  Offset? _pointer;
  Size? _slotSize;
  double _slotBottom = 0;
  double? _slotViewportWidth;

  void _hover(WeeklyDropAction? action) {
    if (_hovered == action) return;
    setState(() => _hovered = action);
    widget.onHover(action);
  }

  WeeklyDropAction? _actionAt(Offset global) {
    if (widget.hidden) return null;
    final box = context.findRenderObject() as RenderBox;
    final point = box.globalToLocal(global);
    if (!(Offset.zero & box.size).contains(point)) return null;
    final width = (_rect.width - (_columns - 1) * 8) / _columns;
    final height =
        (_rect.height - (_columns == 2 ? 8 : 0)) / (_columns == 2 ? 2 : 1);
    for (final action in WeeklyDropAction.values) {
      final zone = Rect.fromLTWH(
        _rect.left + (action.index % _columns) * (width + 8),
        _rect.top + (action.index ~/ _columns) * (height + 8),
        width,
        height,
      );
      if (zone.contains(point)) return action;
    }
    return null;
  }

  @override
  void didUpdateWidget(covariant _WeeklyDragActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.placementId != widget.placementId) {
      _hovered = null;
      _slotSize = null;
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => ValueListenableBuilder<double?>(
      valueListenable: widget.dragOffset,
      builder: (context, offset, _) {
        final inGrid =
            !widget.focused &&
            _weekColumns(context, widget.android, constraints.maxWidth) == 2;
        _columns = inGrid ? 2 : 4;
        final height = _weekDayHeight(constraints.maxHeight, 4);
        final width = (constraints.maxWidth - 32) / 2;
        final stripWidth = math.min(480.0, constraints.maxWidth - 24);
        if (inGrid &&
            widget.placementId != null &&
            (_slotSize == null || _slotViewportWidth != constraints.maxWidth)) {
          _slotSize = Size(width, height);
          _slotViewportWidth = constraints.maxWidth;
          _slotBottom = constraints.maxHeight - (8 + 3 * (height + 8) + height);
        }
        _rect = inGrid
            ? Rect.fromLTWH(
                20 + width,
                constraints.maxHeight -
                    _slotBottom -
                    (_slotSize?.height ?? height) -
                    (offset ?? 0),
                width,
                _slotSize?.height ?? height,
              )
            : Rect.fromLTWH(
                (constraints.maxWidth - stripWidth) / 2,
                constraints.maxHeight - 84,
                stripWidth,
                72,
              );
        final zones = Positioned.fromRect(
          key: const ValueKey('weekly-actions-backdrop'),
          rect: _rect,
          child: AbsorbPointer(
            child: _WeekActionZones(
              linked: widget.linked,
              completed: widget.completed,
              columns: _columns,
              enabled: widget.enabled,
              hovered: _hovered,
            ),
          ),
        );
        return Listener(
          onPointerDown: (event) => _pointer = event.position,
          onPointerMove: (event) => _pointer = event.position,
          child: DragTarget<String>(
            onWillAcceptWithDetails: (details) {
              if (!widget.enabled || details.data != widget.placementId) {
                return false;
              }
              _hover(_actionAt(_pointer ?? details.offset));
              return true;
            },
            onMove: (details) => _hover(_actionAt(_pointer ?? details.offset)),
            onLeave: (_) => _hover(null),
            onAcceptWithDetails: (details) {
              final action = _actionAt(_pointer ?? details.offset);
              _hover(null);
              if (action != null && widget.enabled) widget.onAction(action);
            },
            builder: (_, _, _) => Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                if (widget.placementId != null && !widget.hidden && inGrid)
                  zones,
                Positioned.fill(
                  key: const ValueKey('weekly-day-pages'),
                  child: widget.child,
                ),
                if (widget.placementId != null && !widget.hidden && !inGrid)
                  zones,
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _WeekActionZones extends StatelessWidget {
  const _WeekActionZones({
    required this.linked,
    required this.completed,
    required this.columns,
    required this.enabled,
    required this.hovered,
  });
  final bool linked, completed, enabled;
  final int columns;
  final WeeklyDropAction? hovered;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => GridView(
      key: const ValueKey('weekly-action-zones'),
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
        mainAxisExtent:
            (constraints.maxHeight - (columns == 2 ? 8 : 0)) /
            (columns == 2 ? 2 : 1),
      ),
      children: [
        for (final action in WeeklyDropAction.values)
          _WeekActionTarget(
            key: ValueKey('weekly-drop:${action.name}'),
            action: action,
            linked: linked,
            completed: completed,
            enabled: enabled,
            active: hovered == action,
          ),
      ],
    ),
  );
}

class _WeekActionTarget extends StatefulWidget {
  const _WeekActionTarget({
    super.key,
    required this.action,
    required this.linked,
    required this.completed,
    required this.enabled,
    required this.active,
  });
  final WeeklyDropAction action;
  final bool linked, completed, enabled, active;

  @override
  State<_WeekActionTarget> createState() => _WeekActionTargetState();
}

class _WeekActionTargetState extends State<_WeekActionTarget> {
  OverlayEntry? _label;

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.active) _showLabel();
      });
    }
  }

  void _hideLabel() {
    _label?.remove();
    _label?.dispose();
    _label = null;
  }

  void _showLabel() {
    if (_label != null) {
      _label!.markNeedsBuild();
      return;
    }
    final overlay = Overlay.of(context, rootOverlay: true);
    _label = OverlayEntry(
      builder: (_) {
        if (!mounted) return const SizedBox.shrink();
        final box = context.findRenderObject() as RenderBox;
        final root = overlay.context.findRenderObject() as RenderBox;
        final origin = root.globalToLocal(box.localToGlobal(Offset.zero));
        final style = Theme.of(
          context,
        ).textTheme.bodySmall!.copyWith(color: Colors.white);
        final maximum = math.min(240.0, root.size.width - 16);
        final painter = TextPainter(
          text: TextSpan(
            text: widget.action.label(
              widget.linked,
              completed: widget.completed,
            ),
            style: style,
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: maximum - 24);
        final width = painter.width + 24;
        final height = painter.height + 16;
        painter.dispose();
        return Positioned(
          left: (origin.dx + box.size.width / 2 - width / 2).clamp(
            8.0,
            root.size.width - width - 8,
          ),
          top: math.max(8, origin.dy - height - 8),
          width: width,
          child: IgnorePointer(
            child: Material(
              key: const ValueKey('weekly-drop-label'),
              color: AppColors.textPrimary,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Text(
                  widget.action.label(
                    widget.linked,
                    completed: widget.completed,
                  ),
                  style: style,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
        );
      },
    );
    overlay.insert(_label!);
  }

  @override
  void didUpdateWidget(covariant _WeekActionTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.active) _showLabel();
      });
    } else {
      _hideLabel();
    }
  }

  @override
  void dispose() {
    _hideLabel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: AppColors.surfaceVariant,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: AppColors.divider),
    ),
    foregroundDecoration: !widget.active
        ? null
        : BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _actionColor, width: 2),
          ),
    child: Icon(
      widget.action.icon(widget.linked, completed: widget.completed),
      size: 24,
      color: !widget.enabled ? AppColors.textSecondary : _actionColor,
    ),
  );

  Color get _actionColor => switch (widget.action) {
    WeeklyDropAction.complete => Colors.green.shade700,
    WeeklyDropAction.remove => Colors.red.shade700,
    _ => AppColors.primary,
  };
}

const _weekNavigationDwell = Duration(milliseconds: 450);

BoxDecoration _weekNavigationDecoration(bool active) => BoxDecoration(
  color: AppColors.primary.withValues(alpha: active ? 1 : 0.6),
  borderRadius: BorderRadius.circular(12),
);

class _WeekEdge extends StatefulWidget {
  const _WeekEdge({
    required this.direction,
    required this.onWeek,
    required this.onHover,
  });
  final int direction;
  final bool Function(int) onWeek;
  final ValueChanged<bool> onHover;
  @override
  State<_WeekEdge> createState() => _WeekEdgeState();
}

class _WeekEdgeState extends State<_WeekEdge> {
  Timer? _timer;
  bool _hovering = false;

  void _advance() {
    if (!mounted || !_hovering || !widget.onWeek(widget.direction)) return;
    // Let the destination arrive and remain readable before advancing again.
    _timer = Timer(
      AppMotion.duration(context, AppMotion.normal) +
          const Duration(milliseconds: 350),
      _advance,
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DragTarget<String>(
    onWillAcceptWithDetails: (_) {
      if (!_hovering) {
        _hovering = true;
        widget.onHover(true);
        _timer = Timer(_weekNavigationDwell, _advance);
      }
      return true;
    },
    onLeave: (_) {
      _timer?.cancel();
      _hovering = false;
      widget.onHover(false);
    },
    builder: (context, candidates, rejected) => Container(
      key: ValueKey('weekly-edge:${widget.direction}'),
      width: 32,
      height: 112,
      decoration: _weekNavigationDecoration(candidates.isNotEmpty),
      child: Icon(
        widget.direction < 0
            ? Icons.chevron_left_rounded
            : Icons.chevron_right_rounded,
        color: Colors.white,
      ),
    ),
  );
}

class _DayPanel extends StatefulWidget {
  const _DayPanel({
    super.key,
    required this.date,
    required this.data,
    required this.items,
    required this.colors,
    required this.icons,
    required this.iconColors,
    required this.actions,
    required this.focused,
    required this.initialOffset,
    required this.reveal,
    required this.dragged,
    required this.onScroll,
    required this.onFocus,
    required this.onNew,
    required this.onEdit,
    required this.onMove,
    required this.onDrag,
    required this.onDragEnd,
    required this.onDragUpdate,
  });
  final String date;
  final WorkspaceSnapshot data;
  final Map<String, WeeklyItem> items;
  final Map<String, int> colors;
  final Map<String, IconData> icons;
  final Map<String, int> iconColors;
  final WeeklyActions actions;
  final bool focused;
  final double initialOffset;
  final String? reveal, dragged;
  final ValueChanged<double> onScroll;
  final VoidCallback onFocus, onNew, onDragEnd;
  final ValueChanged<String> onEdit, onDrag;
  final ValueChanged<DragUpdateDetails> onDragUpdate;
  final void Function(String, String?) onMove;
  @override
  State<_DayPanel> createState() => _DayPanelState();
}

class _DayPanelState extends State<_DayPanel> {
  final _completionHolds = <String, Timer>{};

  bool _visible(WeeklyPlacement placement) =>
      widget.data.weeklyPreferences.showCompleted ||
      !placement.isCompleted ||
      _completionHolds.containsKey(placement.id) ||
      widget.dragged == placement.id;

  void _clearCompletionHolds() {
    for (final timer in _completionHolds.values) {
      timer.cancel();
    }
    _completionHolds.clear();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _clearCompletionHolds();
  }

  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: widget.initialOffset,
  )..addListener(() => widget.onScroll(_scroll.offset));
  Timer? _autoScroll;
  double _scrollDirection = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _scroll.hasClients &&
          _scroll.offset > _scroll.position.maxScrollExtent) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void didUpdateWidget(covariant _DayPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.date != oldWidget.date ||
        widget.data.weeklyPreferences.showCompleted ||
        MediaQuery.disableAnimationsOf(context)) {
      _clearCompletionHolds();
    } else {
      final current = {
        for (final p in WeeklyData.day(widget.data, widget.date)) p.id: p,
      };
      for (final id in _completionHolds.keys.toList()) {
        if (current[id]?.isCompleted != true) {
          _completionHolds.remove(id)?.cancel();
        }
      }
      if (!oldWidget.data.weeklyPreferences.showCompleted) {
        for (final before in WeeklyData.day(oldWidget.data, oldWidget.date)) {
          if (!before.isCompleted && current[before.id]?.isCompleted == true) {
            _completionHolds.remove(before.id)?.cancel();
            _completionHolds[before.id] = Timer(
              TaskTransitions.baseDuration,
              () {
                if (mounted) setState(() => _completionHolds.remove(before.id));
              },
            );
          }
        }
      }
    }
    if (widget.reveal != oldWidget.reveal &&
        widget.data.weeklyPlacements.any(
          (p) => p.id == widget.reveal && p.date == widget.date,
        )) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: AppMotion.duration(
              context,
              const Duration(milliseconds: 250),
            ),
            curve: Curves.easeOutCubic,
          );
        }
      });
    }
  }

  void _dragScroll(DragTargetDetails<String> details) {
    final box = context.findRenderObject() as RenderBox;
    final y = box.globalToLocal(details.offset).dy;
    _scrollDirection = y < 72
        ? -1
        : y > box.size.height - 44
        ? 1
        : 0;
    if (_scrollDirection == 0) {
      _autoScroll?.cancel();
      _autoScroll = null;
      return;
    }
    _autoScroll ??= Timer.periodic(const Duration(milliseconds: 32), (_) {
      if (!_scroll.hasClients) return;
      final offset = (_scroll.offset + _scrollDirection * 7).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      if (offset != _scroll.offset) _scroll.jumpTo(offset);
    });
  }

  void _stopScroll() {
    _autoScroll?.cancel();
    _autoScroll = null;
  }

  bool _accept(String id) {
    if (widget.date.compareTo('1900-01-01') < 0 ||
        widget.date.compareTo('2999-12-31') > 0) {
      return false;
    }
    final source = widget.data.weeklyPlacements
        .where((p) => p.id == id)
        .firstOrNull;
    return source != null &&
        !widget.actions.dayLocked(widget.date) &&
        !widget.actions.dayLocked(source.date) &&
        !widget.actions.itemLocked(source.itemId);
  }

  void _relative(String id, int direction) {
    final rows = WeeklyData.day(
      widget.data,
      widget.date,
    ).where(_visible).toList();
    final index = rows.indexWhere((p) => p.id == id);
    if (index < 0 || !_accept(id)) return;
    if (direction < 0 && index > 0) widget.onMove(id, rows[index - 1].id);
    if (direction > 0 && index + 1 < rows.length) {
      widget.onMove(id, index + 2 < rows.length ? rows[index + 2].id : null);
    }
  }

  @override
  void dispose() {
    _clearCompletionHolds();
    _stopScroll();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final date = PlanDate.parse(widget.date, checkBounds: false);
    final today = widget.date == PlanDate.key(DateTime.now());
    final all = WeeklyData.day(widget.data, widget.date);
    final rows = all.where(_visible).toList();
    final validDay = date.year >= 1900 && date.year <= 2999;
    final dayLocked = !validDay || widget.actions.dayLocked(widget.date);
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => _accept(details.data),
      onMove: _dragScroll,
      onLeave: (_) => _stopScroll(),
      onAcceptWithDetails: (details) {
        _stopScroll();
        widget.onMove(details.data, null);
      },
      builder: (context, candidates, rejected) => Container(
        clipBehavior: Clip.antiAlias,
        foregroundDecoration: candidates.isEmpty && !today
            ? null
            : BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: candidates.isNotEmpty
                      ? AppColors.primary
                      : AppColors.primary.withValues(alpha: 0.55),
                  width: candidates.isNotEmpty ? 2 : 1,
                ),
              ),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: candidates.isNotEmpty
                ? AppColors.primary
                : today
                ? Colors.transparent
                : AppColors.divider,
            width: 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              key: ValueKey('weekly-day-header:${widget.date}'),
              color: AppColors.surfaceVariant,
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: widget.focused || !validDay
                          ? null
                          : widget.onFocus,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 4, 0, 4),
                        child: Wrap(
                          spacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              DateFormat(
                                widget.focused ? 'EEEE' : 'EEE',
                              ).format(date),
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: today
                                    ? AppColors.primaryDark
                                    : AppColors.textPrimary,
                              ),
                            ),
                            Text(
                              DateFormat('d MMM').format(date),
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            if (today)
                              const Icon(
                                Icons.today_rounded,
                                size: 14,
                                color: AppColors.primaryDark,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Add to ${DateFormat.MMMEd().format(date)}',
                    onPressed: dayLocked ? null : widget.onNew,
                    padding: EdgeInsets.zero,
                    style: IconButton.styleFrom(
                      minimumSize: const Size(36, 36),
                      maximumSize: const Size(36, 36),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.standard,
                    ),
                    icon: const Icon(Icons.add_rounded, size: 18),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.all(8),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final placement = rows[index];
                            final item = widget.items[placement.itemId]
                                ?.copyWith(isCompleted: placement.isCompleted);
                            if (item == null) {
                              return const Text(
                                'Item unavailable. Refresh to reload.',
                              );
                            }
                            return TweenAnimationBuilder<double>(
                              key: ValueKey(placement.id),
                              tween: Tween(
                                begin: item.isCompleted ? 1 : 0,
                                end: item.isCompleted ? 1 : 0,
                              ),
                              duration: AppMotion.duration(
                                context,
                                TaskTransitions.baseDuration,
                              ),
                              curve: Curves.easeInOutCubic,
                              builder: (context, strike, _) {
                                final locked =
                                    dayLocked ||
                                    widget.actions.itemLocked(item.id);
                                Widget row({bool feedback = false}) => Material(
                                  color: AppColors.surface,
                                  borderRadius: BorderRadius.circular(10),
                                  child: InkWell(
                                    key: ValueKey(
                                      'weekly-row:${placement.id}${feedback ? ':feedback' : ''}',
                                    ),
                                    onTap: locked || feedback
                                        ? null
                                        : () => widget.onEdit(placement.id),
                                    borderRadius: BorderRadius.circular(10),
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                        minHeight: widget.focused ? 24 : 20,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 1,
                                        ),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            if (widget.icons[item.id]
                                                case final IconData icon) ...[
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 2,
                                                ),
                                                child: Icon(
                                                  icon,
                                                  size: 16,
                                                  color: Color(
                                                    widget.iconColors[item.id]!,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                            ],
                                            Expanded(
                                              child: AnimatedDefaultTextStyle(
                                                duration: AppMotion.duration(
                                                  context,
                                                  AppMotion.fast,
                                                ),
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodyMedium!
                                                    .copyWith(
                                                      fontSize: widget.focused
                                                          ? 16
                                                          : 13,
                                                      height: 1.3,
                                                      color:
                                                          Color(
                                                            widget.colors[item
                                                                .id]!,
                                                          ).withValues(
                                                            alpha:
                                                                item.isCompleted
                                                                ? 0.45
                                                                : 1,
                                                          ),
                                                      decoration:
                                                          TextDecoration.none,
                                                      decorationColor: AppColors
                                                          .textTertiary,
                                                    ),
                                                child: Builder(
                                                  builder: (context) =>
                                                      AnimatedTaskTitle(
                                                        text: item.name,
                                                        style:
                                                            DefaultTextStyle.of(
                                                              context,
                                                            ).style,
                                                        completed:
                                                            item.isCompleted,
                                                        visual: null,
                                                        strikeProgress: feedback
                                                            ? (item.isCompleted
                                                                  ? 1
                                                                  : 0)
                                                            : strike,
                                                        maxLines: 2,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      ),
                                                ),
                                              ),
                                            ),
                                            if (item.priorityIndex != null) ...[
                                              const SizedBox(width: 4),
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 2,
                                                ),
                                                child: Text(
                                                  '!' *
                                                      (item.priorityIndex! + 1),
                                                  style: const TextStyle(
                                                    fontSize: 10,
                                                    color:
                                                        AppColors.textSecondary,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                                final feedback = Material(
                                  elevation: 6,
                                  borderRadius: BorderRadius.circular(10),
                                  color: AppColors.surface,
                                  child: SizedBox(
                                    width: constraints.maxWidth - 16,
                                    child: row(feedback: true),
                                  ),
                                );
                                final child = Semantics(
                                  button: true,
                                  enabled: !locked,
                                  excludeSemantics: true,
                                  onTap: locked
                                      ? null
                                      : () => widget.onEdit(placement.id),
                                  customSemanticsActions: locked
                                      ? null
                                      : {
                                          CustomSemanticsAction(
                                            label: 'Move up',
                                          ): () =>
                                              _relative(placement.id, -1),
                                          CustomSemanticsAction(
                                            label: 'Move down',
                                          ): () =>
                                              _relative(placement.id, 1),
                                        },
                                  label:
                                      '${item.name}, ${item.isCompleted ? 'completed' : 'not completed'}, ${item.priorityIndex == null ? 'no priority' : 'priority ${['low', 'medium', 'high'][item.priorityIndex!]}'}',
                                  child: locked
                                      ? Opacity(opacity: 0.65, child: row())
                                      : Theme.of(context).platform ==
                                            TargetPlatform.android
                                      ? LongPressDraggable<String>(
                                          data: placement.id,
                                          rootOverlay: true,
                                          feedback: feedback,
                                          onDragStarted: () =>
                                              widget.onDrag(placement.id),
                                          onDragUpdate: widget.onDragUpdate,
                                          onDragEnd: (_) {
                                            _stopScroll();
                                            widget.onDragEnd();
                                          },
                                          childWhenDragging: Opacity(
                                            opacity: 0,
                                            child: row(),
                                          ),
                                          child: row(),
                                        )
                                      : Draggable<String>(
                                          data: placement.id,
                                          rootOverlay: true,
                                          feedback: feedback,
                                          onDragStarted: () =>
                                              widget.onDrag(placement.id),
                                          onDragUpdate: widget.onDragUpdate,
                                          onDragEnd: (_) {
                                            _stopScroll();
                                            widget.onDragEnd();
                                          },
                                          childWhenDragging: Opacity(
                                            opacity: 0,
                                            child: row(),
                                          ),
                                          child: row(),
                                        ),
                                );
                                return DragTarget<String>(
                                  onWillAcceptWithDetails: (details) =>
                                      _accept(details.data),
                                  onMove: _dragScroll,
                                  onLeave: (_) => _stopScroll(),
                                  onAcceptWithDetails: (details) {
                                    _stopScroll();
                                    if (details.data == placement.id) {
                                      widget.onDragEnd();
                                    } else {
                                      widget.onMove(details.data, placement.id);
                                    }
                                  },
                                  builder: (context, candidates, rejected) =>
                                      DecoratedBox(
                                        position: DecorationPosition.foreground,
                                        decoration: BoxDecoration(
                                          border: Border(
                                            top: BorderSide(
                                              color: candidates.isEmpty
                                                  ? Colors.transparent
                                                  : AppColors.primary,
                                              width: 2,
                                            ),
                                          ),
                                        ),
                                        child: CallbackShortcuts(
                                          bindings: {
                                            const SingleActivator(
                                              LogicalKeyboardKey.arrowUp,
                                              alt: true,
                                            ): () =>
                                                _relative(placement.id, -1),
                                            const SingleActivator(
                                              LogicalKeyboardKey.arrowDown,
                                              alt: true,
                                            ): () =>
                                                _relative(placement.id, 1),
                                          },
                                          child: IgnorePointer(
                                            ignoring:
                                                widget.dragged == placement.id,
                                            child: ExcludeSemantics(
                                              excluding:
                                                  widget.dragged ==
                                                  placement.id,
                                              child: Opacity(
                                                opacity:
                                                    widget.dragged ==
                                                        placement.id
                                                    ? 0
                                                    : 1,
                                                child: child,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                );
                              },
                            );
                          },
                          childCount: rows.length,
                          findChildIndexCallback: (key) {
                            if (key is! ValueKey<String>) return null;
                            final index = rows.indexWhere(
                              (row) => row.id == key.value,
                            );
                            return index < 0 ? null : index;
                          },
                        ),
                      ),
                    ),
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: GestureDetector(
                        key: ValueKey('weekly-day-empty:${widget.date}'),
                        behavior: HitTestBehavior.opaque,
                        excludeFromSemantics: true,
                        onTap: dayLocked || widget.dragged != null
                            ? null
                            : widget.onNew,
                        child: const SizedBox.shrink(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (all.length != rows.length)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                child: Text(
                  '${all.length - rows.length} completed hidden',
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
