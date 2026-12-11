import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../core/data/workspace_controller.dart';
import '../../../core/data/workspace_snapshot.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../boards/data/board_catalog.dart';
import '../data/weekly_actions.dart';
import '../data/weekly_plan.dart';
import '../data/weekly_view_storage.dart';
import 'weekly_dialogs.dart';

class WeeklyPlanScreen extends StatefulWidget {
  const WeeklyPlanScreen({super.key});
  @override
  State<WeeklyPlanScreen> createState() => _WeeklyPlanScreenState();
}

class _WeeklyPlanScreenState extends State<WeeklyPlanScreen>
    with SingleTickerProviderStateMixin {
  late final _weekMotion = AnimationController.unbounded(vsync: this);
  double _weekWidth = 1;
  double _entranceOffset = 0;
  bool _weekEntrance = false;
  DateTime _anchor = DateTime.now();
  String? _focused;
  String? _dragged;
  String? _reveal;
  String? _owner;
  WeeklyViewStorage? _storage;
  final _scroll = ScrollController();
  final _dayOffsets = <String, double>{};
  LocalHistoryEntry? _focusHistory;
  Timer? _persistTimer;
  bool _loaded = false;
  bool _modal = false;
  bool _disposing = false;
  int _navigation = 0;
  double _swipe = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_persistSoon);
  }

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
                if (!mounted || !_scroll.hasClients || version != _navigation) {
                  return;
                }
                final offset = (value['scroll'] as num?)?.toDouble() ?? 0;
                if (offset.isFinite) {
                  _scroll.jumpTo(
                    offset.clamp(0, _scroll.position.maxScrollExtent),
                  );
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
    _storage!
        .write(owner, {
          'anchor': PlanDate.key(_anchor),
          'focus': _focused,
          'scroll': _scroll.hasClients ? _scroll.offset : 0,
          'days': _dayOffsets,
        })
        .catchError((Object _) {});
  }

  void _week(int delta) {
    final next = PlanDate.add(_anchor, delta * 7);
    if (next.year < 1900 || next.year > 2999) {
      _settleWeek();
      return;
    }
    _navigation++;
    setState(() {
      _anchor = next;
      if (_focused != null) {
        _focused = PlanDate.key(
          PlanDate.add(PlanDate.parse(_focused!), delta * 7),
        );
      }
    });
    _enterWeek(delta);
    _persistSoon();
  }

  void _enterWeek(int direction) {
    _weekMotion.stop();
    _weekEntrance = true;
    _entranceOffset = direction * (_weekWidth * .08).clamp(16.0, 32.0);
    if (_dragged != null || MediaQuery.disableAnimationsOf(context)) {
      _weekMotion.value = 0;
      return;
    }
    _weekMotion.value = _entranceOffset;
    _weekMotion.animateTo(
      0,
      duration: AppMotion.normal,
      curve: AppMotion.curve,
    );
  }

  void _settleWeek() {
    _weekMotion.stop();
    _weekEntrance = false;
    if (MediaQuery.disableAnimationsOf(context)) {
      _weekMotion.value = 0;
    } else {
      _weekMotion.animateTo(
        0,
        duration: AppMotion.normal,
        curve: AppMotion.curve,
      );
    }
  }

  void _startWeekDrag(DragStartDetails details) {
    _weekMotion.stop();
    _weekEntrance = false;
    _swipe = 0;
  }

  void _cancelWeekDrag() {
    _swipe = 0;
    _settleWeek();
  }

  void _updateWeekDrag(DragUpdateDetails details) {
    if (_dragged != null) return;
    _swipe += details.delta.dx;
    if (!MediaQuery.disableAnimationsOf(context)) {
      _weekMotion.value = (_weekMotion.value + details.delta.dx).clamp(
        -_weekWidth * .28,
        _weekWidth * .28,
      );
    }
  }

  void _endWeekDrag(DragEndDetails details) {
    if (_dragged == null &&
        (_swipe.abs() > 48 ||
            (_swipe.abs() > 8 && (details.primaryVelocity ?? 0).abs() > 300))) {
      _week(_swipe < 0 ? 1 : -1);
    } else {
      _settleWeek();
    }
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
      final previous = _anchor;
      _navigation++;
      _unfocusDay();
      setState(() => _anchor = date);
      if (PlanDate.start(
            previous,
            context
                .read<WorkspaceController>()
                .snapshot
                .weeklyPreferences
                .firstWeekday,
          ) !=
          PlanDate.start(
            date,
            context
                .read<WorkspaceController>()
                .snapshot
                .weeklyPreferences
                .firstWeekday,
          )) {
        _enterWeek(date.isAfter(previous) ? 1 : -1);
      }
      _persistSoon();
    } finally {
      _modal = false;
    }
  }

  void _today() {
    final previous = _anchor;
    final date = DateTime.now();
    final first = context
        .read<WorkspaceController>()
        .snapshot
        .weeklyPreferences
        .firstWeekday;
    _navigation++;
    _unfocusDay();
    setState(() => _anchor = date);
    if (PlanDate.start(previous, first) != PlanDate.start(date, first)) {
      _enterWeek(date.isAfter(previous) ? 1 : -1);
    } else {
      _settleWeek();
    }
    _persistSoon();
  }

  Future<void> _run(Future<bool> future) async {
    final workspace = context.read<WorkspaceController>();
    final result = await future.catchError((Object _) => false);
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

  Future<void> _fromBoard(String date) async {
    if (_modal) return;
    _modal = true;
    final workspace = context.read<WorkspaceController>();
    try {
      final id = await showMotionDialog<String>(
        context: context,
        builder: (_) => const WeeklyTaskPicker(),
      );
      if (id != null && mounted && workspace.ownerId == _owner) {
        unawaited(_run(WeeklyActions(workspace).schedule(id, date)));
      }
    } finally {
      _modal = false;
    }
  }

  void _finishDrag() {
    if (mounted && _dragged != null) setState(() => _dragged = null);
  }

  @override
  void dispose() {
    _disposing = true;
    _persistTimer?.cancel();
    _persist();
    _focusHistory?.remove();
    _weekMotion.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final workspace = context.watch<WorkspaceController>();
    final actions = WeeklyActions(workspace);
    final data = actions.data;
    final preferences = data.weeklyPreferences;
    final start = PlanDate.start(
      _focused == null ? _anchor : PlanDate.parse(_focused!),
      preferences.firstWeekday,
    );
    final days = [
      for (var index = 0; index < 7; index++)
        PlanDate.key(PlanDate.add(start, index)),
    ];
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
      onScroll: (offset) {
        _dayOffsets[date] = offset;
        _persistSoon();
      },
      onFocus: () => _focus(date),
      onNew: () => _edit(date),
      onFromBoard: () => _fromBoard(date),
      onEdit: (id) => _edit(date, id),
      onMove: (id, beforeId) {
        _finishDrag();
        _run(actions.move(id, date, beforeId: beforeId));
      },
      onDrag: (id) {
        _weekMotion.stop();
        _weekMotion.value = 0;
        setState(() => _dragged = id);
      },
      onDragEnd: _finishDrag,
    );
    final range =
        '${DateFormat('d MMM').format(start)} – ${DateFormat('d MMM y').format(PlanDate.add(start, 6))}';
    final navigation = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: _focused == null
              ? 'Previous week'
              : 'Previous week, same day',
          onPressed: () => _week(-1),
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Flexible(
          child: TextButton(
            key: const ValueKey('weekly-week-selector'),
            onPressed: _jump,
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
        IconButton(
          tooltip: 'Next week',
          onPressed: () => _week(1),
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
    final todayAction = TextButton(
      key: const ValueKey('weekly-today'),
      onPressed: _today,
      child: const Text('Today'),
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
          onPointerCancel: (_) {
            _cancelWeekDrag();
            _finishDrag();
          },
          child: GestureDetector(
            onHorizontalDragStart: android ? _startWeekDrag : null,
            onHorizontalDragUpdate: android ? _updateWeekDrag : null,
            onHorizontalDragEnd: android ? _endWeekDrag : null,
            onHorizontalDragCancel: android ? _cancelWeekDrag : null,
            child: Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        android ? 12 : 24,
                        12,
                        android ? 12 : 24,
                        8,
                      ),
                      child: android
                          ? Row(
                              children: [
                                Expanded(child: navigation),
                                const SizedBox(width: 4),
                                todayAction,
                              ],
                            )
                          : Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                if (!android)
                                  Text(
                                    'Weekly Plan',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleLarge,
                                  ),
                                navigation,
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    todayAction,
                                    IconButton(
                                      tooltip: 'Refresh cloud data',
                                      onPressed:
                                          workspace.isLoading ||
                                              workspace.isSaving
                                          ? null
                                          : workspace.refresh,
                                      icon: const Icon(Icons.refresh_rounded),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                    ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, bounds) {
                          _weekWidth = bounds.maxWidth;
                          return ClipRect(
                            child: AnimatedBuilder(
                              animation: _weekMotion,
                              builder: (context, child) {
                                final reduced = MediaQuery.disableAnimationsOf(
                                  context,
                                );
                                final opacity =
                                    !reduced &&
                                        _weekEntrance &&
                                        _entranceOffset != 0
                                    ? 1 -
                                          .55 *
                                              (_weekMotion.value /
                                                      _entranceOffset)
                                                  .abs()
                                                  .clamp(0.0, 1.0)
                                    : 1.0;
                                return Transform.translate(
                                  key: const ValueKey('weekly-week-motion'),
                                  offset: Offset(
                                    reduced ? 0 : _weekMotion.value,
                                    0,
                                  ),
                                  child: Opacity(
                                    opacity: opacity,
                                    child: child,
                                  ),
                                );
                              },
                              child: RepaintBoundary(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (_focused != null)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                        child: Row(
                                          children: [
                                            IconButton(
                                              tooltip: 'Back to week',
                                              onPressed: _unfocusDay,
                                              icon: const Icon(
                                                Icons.arrow_back_rounded,
                                              ),
                                            ),
                                            Expanded(
                                              child: Wrap(
                                                spacing: 4,
                                                children: [
                                                  for (final date in days)
                                                    DragTarget<String>(
                                                      onWillAcceptWithDetails:
                                                          (details) =>
                                                              PlanDate.parse(
                                                                    date,
                                                                    checkBounds:
                                                                        false,
                                                                  ).year >=
                                                                  1900 &&
                                                              PlanDate.parse(
                                                                    date,
                                                                    checkBounds:
                                                                        false,
                                                                  ).year <=
                                                                  2999 &&
                                                              !actions
                                                                  .dayLocked(
                                                                    date,
                                                                  ) &&
                                                              data.weeklyPlacements
                                                                  .any(
                                                                    (p) =>
                                                                        p.id ==
                                                                        details
                                                                            .data,
                                                                  ),
                                                      onAcceptWithDetails:
                                                          (details) {
                                                            _finishDrag();
                                                            _run(
                                                              actions.move(
                                                                details.data,
                                                                date,
                                                              ),
                                                            );
                                                          },
                                                      builder:
                                                          (
                                                            context,
                                                            candidates,
                                                            rejected,
                                                          ) => ChoiceChip(
                                                            label: Text(
                                                              DateFormat.E().format(
                                                                PlanDate.parse(
                                                                  date,
                                                                  checkBounds:
                                                                      false,
                                                                ),
                                                              ),
                                                            ),
                                                            selected:
                                                                _focused ==
                                                                    date ||
                                                                candidates
                                                                    .isNotEmpty,
                                                            onSelected:
                                                                PlanDate.parse(
                                                                          date,
                                                                          checkBounds:
                                                                              false,
                                                                        ).year <
                                                                        1900 ||
                                                                    PlanDate.parse(
                                                                          date,
                                                                          checkBounds:
                                                                              false,
                                                                        ).year >
                                                                        2999
                                                                ? null
                                                                : (_) => _focus(date),
                                                          ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    Expanded(
                                      child: LayoutBuilder(
                                        builder: (context, constraints) {
                                          if (_focused != null) {
                                            return Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                    12,
                                                    8,
                                                    12,
                                                    12,
                                                  ),
                                              child: panel(_focused!),
                                            );
                                          }
                                          final columns =
                                              !android &&
                                                  constraints.maxWidth >=
                                                      1050 &&
                                                  MediaQuery.textScalerOf(
                                                        context,
                                                      ).scale(14) <
                                                      20
                                              ? 7
                                              : (constraints.maxWidth < 300 ||
                                                        MediaQuery.textScalerOf(
                                                              context,
                                                            ).scale(14) >
                                                            24
                                                    ? 1
                                                    : 2);
                                          final rows = (7 / columns).ceil();
                                          final height = math.max(
                                            160.0,
                                            (constraints.maxHeight -
                                                    24 -
                                                    (rows - 1) * 8) /
                                                rows,
                                          );
                                          return GridView.builder(
                                            controller: _scroll,
                                            padding: const EdgeInsets.fromLTRB(
                                              12,
                                              8,
                                              12,
                                              16,
                                            ),
                                            itemCount: 7,
                                            gridDelegate:
                                                SliverGridDelegateWithFixedCrossAxisCount(
                                                  crossAxisCount: columns,
                                                  crossAxisSpacing: 8,
                                                  mainAxisSpacing: 8,
                                                  mainAxisExtent: height,
                                                ),
                                            itemBuilder: (_, index) =>
                                                panel(days[index]),
                                          );
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
                if (_dragged != null) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _WeekEdge(direction: -1, onWeek: _week),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: _WeekEdge(direction: 1, onWeek: _week),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WeekEdge extends StatefulWidget {
  const _WeekEdge({required this.direction, required this.onWeek});
  final int direction;
  final ValueChanged<int> onWeek;
  @override
  State<_WeekEdge> createState() => _WeekEdgeState();
}

class _WeekEdgeState extends State<_WeekEdge> {
  Timer? _timer;
  bool _used = false;
  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DragTarget<String>(
    onWillAcceptWithDetails: (_) {
      if (!_used) {
        _timer?.cancel();
        _timer = Timer(const Duration(milliseconds: 650), () {
          _used = true;
          if (mounted) widget.onWeek(widget.direction);
        });
      }
      return true;
    },
    onLeave: (_) {
      _timer?.cancel();
      _used = false;
    },
    builder: (context, candidates, rejected) => Container(
      width: 32,
      height: 112,
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(
          alpha: candidates.isEmpty ? 0.6 : 1,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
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
    required this.onScroll,
    required this.onFocus,
    required this.onNew,
    required this.onFromBoard,
    required this.onEdit,
    required this.onMove,
    required this.onDrag,
    required this.onDragEnd,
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
  final String? reveal;
  final ValueChanged<double> onScroll;
  final VoidCallback onFocus, onNew, onFromBoard, onDragEnd;
  final ValueChanged<String> onEdit, onDrag;
  final void Function(String, String?) onMove;
  @override
  State<_DayPanel> createState() => _DayPanelState();
}

class _DayPanelState extends State<_DayPanel> {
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
    final rows = WeeklyData.day(widget.data, widget.date)
        .where(
          (p) =>
              widget.data.weeklyPreferences.showCompleted ||
              widget.items[p.itemId]?.isCompleted != true,
        )
        .toList();
    final index = rows.indexWhere((p) => p.id == id);
    if (index < 0 || !_accept(id)) return;
    if (direction < 0 && index > 0) widget.onMove(id, rows[index - 1].id);
    if (direction > 0 && index + 1 < rows.length) {
      widget.onMove(id, index + 2 < rows.length ? rows[index + 2].id : null);
    }
  }

  @override
  void dispose() {
    _stopScroll();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final date = PlanDate.parse(widget.date, checkBounds: false);
    final today = widget.date == PlanDate.key(DateTime.now());
    final all = WeeklyData.day(widget.data, widget.date);
    final rows = all
        .where(
          (p) =>
              widget.data.weeklyPreferences.showCompleted ||
              widget.items[p.itemId]?.isCompleted != true,
        )
        .toList();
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
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: candidates.isNotEmpty
                ? AppColors.primary
                : today
                ? AppColors.primary.withValues(alpha: 0.55)
                : AppColors.divider,
            width: candidates.isNotEmpty ? 2 : 1,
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
                        padding: const EdgeInsets.fromLTRB(12, 10, 0, 10),
                        child: Wrap(
                          spacing: 6,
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
                  PopupMenuButton<String>(
                    tooltip: 'Add to ${DateFormat.MMMEd().format(date)}',
                    enabled: !dayLocked,
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.add_rounded, size: 20),
                    onSelected: (value) =>
                        value == 'new' ? widget.onNew() : widget.onFromBoard(),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'new', child: Text('New item')),
                      PopupMenuItem(value: 'board', child: Text('From board')),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => ListView.builder(
                  controller: _scroll,
                  findChildIndexCallback: (key) {
                    if (key is! ValueKey<String>) return null;
                    final index = rows.indexWhere((row) => row.id == key.value);
                    return index < 0 ? null : index;
                  },
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  itemCount: rows.length + 1,
                  itemBuilder: (context, index) {
                    if (index == rows.length) {
                      return rows.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: TextButton.icon(
                                onPressed: dayLocked ? null : widget.onNew,
                                icon: const Icon(Icons.add_rounded, size: 16),
                                label: const Text('Add item'),
                              ),
                            )
                          : const SizedBox(height: 32);
                    }
                    final placement = rows[index];
                    final item = widget.items[placement.itemId];
                    if (item == null) {
                      return const Text('Item unavailable. Refresh to reload.');
                    }
                    final locked =
                        dayLocked || widget.actions.itemLocked(item.id);
                    Widget row({bool feedback = false}) => Material(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      child: InkWell(
                        onTap: locked || feedback
                            ? null
                            : () => widget.onEdit(placement.id),
                        borderRadius: BorderRadius.circular(10),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight:
                                Theme.of(context).platform ==
                                    TargetPlatform.android
                                ? 48
                                : 0,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 8,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (widget.icons[item.id]
                                    case final IconData icon) ...[
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Icon(
                                      icon,
                                      size: 16,
                                      color: Color(widget.iconColors[item.id]!),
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
                                          fontSize: widget.focused ? 16 : 13,
                                          color: Color(widget.colors[item.id]!)
                                              .withValues(
                                                alpha: item.isCompleted
                                                    ? 0.45
                                                    : 1,
                                              ),
                                          decoration: item.isCompleted
                                              ? TextDecoration.lineThrough
                                              : TextDecoration.none,
                                          decorationColor: Colors.black,
                                        ),
                                    child: Text(
                                      item.name,
                                      maxLines: feedback ? 3 : null,
                                      overflow: feedback
                                          ? TextOverflow.ellipsis
                                          : null,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    item.isCompleted
                                        ? '✓'
                                        : '!' * (item.priorityIndex + 1),
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: item.isCompleted
                                          ? AppColors.primary
                                          : AppColors.textSecondary,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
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
                        width: math.min(320.0, constraints.maxWidth),
                        child: row(feedback: true),
                      ),
                    );
                    final child = Semantics(
                      button: true,
                      enabled: !locked,
                      excludeSemantics: true,
                      onTap: locked ? null : () => widget.onEdit(placement.id),
                      customSemanticsActions: locked
                          ? null
                          : {
                              CustomSemanticsAction(label: 'Move up'): () =>
                                  _relative(placement.id, -1),
                              CustomSemanticsAction(label: 'Move down'): () =>
                                  _relative(placement.id, 1),
                            },
                      label:
                          '${item.name}, ${item.isCompleted ? 'completed' : 'not completed'}, priority ${['low', 'medium', 'high'][item.priorityIndex]}',
                      child: locked
                          ? Opacity(opacity: 0.65, child: row())
                          : Theme.of(context).platform == TargetPlatform.android
                          ? LongPressDraggable<String>(
                              data: placement.id,
                              rootOverlay: true,
                              feedback: feedback,
                              onDragStarted: () => widget.onDrag(placement.id),
                              onDragEnd: (_) {
                                _stopScroll();
                                widget.onDragEnd();
                              },
                              childWhenDragging: Opacity(
                                opacity: 0.25,
                                child: row(),
                              ),
                              child: row(),
                            )
                          : Draggable<String>(
                              data: placement.id,
                              rootOverlay: true,
                              feedback: feedback,
                              onDragStarted: () => widget.onDrag(placement.id),
                              onDragEnd: (_) {
                                _stopScroll();
                                widget.onDragEnd();
                              },
                              childWhenDragging: Opacity(
                                opacity: 0.25,
                                child: row(),
                              ),
                              child: row(),
                            ),
                    );
                    return DragTarget<String>(
                      key: ValueKey(placement.id),
                      onWillAcceptWithDetails: (details) =>
                          details.data != placement.id && _accept(details.data),
                      onMove: _dragScroll,
                      onLeave: (_) => _stopScroll(),
                      onAcceptWithDetails: (details) {
                        _stopScroll();
                        widget.onMove(details.data, placement.id);
                      },
                      builder: (context, candidates, rejected) => DecoratedBox(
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
                          child: child,
                        ),
                      ),
                    );
                  },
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
