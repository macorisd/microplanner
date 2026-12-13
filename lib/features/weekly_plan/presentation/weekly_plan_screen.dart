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
  bool _dragMoved = false;
  WeeklyDropAction? _hoveredAction;
  final _dragPosition = ValueNotifier<Offset?>(null);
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
    if (!mounted || _disposing) return;
    _dragPosition.value = null;
    _hoveredAction = null;
    if (_dragged != null) {
      setState(() {
        _dragged = null;
        _dragMoved = false;
      });
    }
  }

  void _updateDrag(DragUpdateDetails details) {
    if (!mounted || _disposing || _dragged == null) return;
    if (!_dragMoved && details.delta != Offset.zero) {
      setState(() => _dragMoved = true);
    }
    _dragPosition.value = _hoveredAction == null
        ? details.globalPosition
        : null;
  }

  void _dropAction(String id, WeeklyDropAction action) {
    if (_modal) return;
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
          onWrite: (future) => unawaited(_run(future)),
        );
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
      onFromBoard: () => _fromBoard(date),
      onEdit: (id) => _edit(date, id),
      onMove: (id, beforeId) {
        _finishDrag();
        _run(actions.move(id, date, beforeId: beforeId));
      },
      onDrag: (id) {
        setState(() {
          _dragged = id;
          _dragMoved = false;
        });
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

      Widget? actionZones(int columns) {
        final id = _dragged;
        if (id == null || !_dragMoved) return null;
        final placement = data.weeklyPlacements
            .where((p) => p.id == id)
            .firstOrNull;
        if (placement == null) return null;
        final item = items[placement.itemId];
        return _WeekActionZones(
          placementId: id,
          linked: item?.taskId != null && tasks.containsKey(item!.taskId),
          columns: columns,
          enabled:
              !actions.itemLocked(placement.itemId) &&
              !actions.dayLocked(placement.date),
          onHover: (action, active) {
            if (!mounted || _disposing) return;
            if (active) {
              _hoveredAction = action;
              _dragPosition.value = null;
            } else if (_hoveredAction == action) {
              _hoveredAction = null;
            }
          },
          onAction: (action) => _dropAction(id, action),
        );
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
                                _run(actions.move(details.data, date));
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
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final columns = _weekColumns(
                    context,
                    android,
                    constraints.maxWidth,
                  );
                  final inGrid = focus == null && columns == 2;
                  final zones = actionZones(inGrid ? 2 : 4);
                  final body = focus != null
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                          child: panel(focus),
                        )
                      : _WeekGrid(
                          days: days,
                          android: android,
                          restoration: _restoration,
                          initialOffset:
                              _weekOffsets[PlanDate.key(pageStart)] ?? 0,
                          onScroll: (offset) {
                            _weekOffsets[PlanDate.key(pageStart)] = offset;
                            _persistSoon();
                          },
                          panel: panel,
                          actionZones: inGrid ? zones : null,
                          dragPosition: _dragPosition,
                        );
                  return Stack(
                    children: [
                      Positioned.fill(child: body),
                      if (zones != null && !inGrid)
                        Align(
                          alignment: Alignment.bottomCenter,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: SizedBox(
                              width: math.min(480, constraints.maxWidth - 24),
                              height: 72,
                              child: zones,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      );
    }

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
      onPressed: workspace.isLoading || workspace.isSaving
          ? null
          : workspace.refresh,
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
    );
  }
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
    _target = index;
    _dragStartPage = null;
    if (!_pages.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && movement == _movement) _moveTo(index, jump: jump);
      });
      return;
    }
    if (jump ||
        MediaQuery.disableAnimationsOf(context) ||
        ((_pages.page ?? index) - index).abs() > 1) {
      _pages.jumpToPage(index);
      _target = null;
      return;
    }
    _pages
        .animateToPage(
          index,
          duration: AppMotion.normal,
          curve: AppMotion.curve,
        )
        .then((_) {
          if (!mounted || movement != _movement) return;
          _target = null;
          _report(_current);
        });
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 ||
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
            itemBuilder: (_, index) => widget.builder(_date(index)),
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
    required this.actionZones,
    required this.dragPosition,
  });
  final List<String> days;
  final bool android;
  final double initialOffset;
  final int restoration;
  final ValueChanged<double> onScroll;
  final Widget Function(String) panel;
  final Widget? actionZones;
  final ValueNotifier<Offset?> dragPosition;

  @override
  State<_WeekGrid> createState() => _WeekGridState();
}

class _WeekGridState extends State<_WeekGrid> {
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: widget.initialOffset,
  )..addListener(() => widget.onScroll(_scroll.offset));
  Timer? _autoScroll;
  double _direction = 0;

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
      if (mounted && _scroll.hasClients) {
        _scroll.jumpTo(
          widget.initialOffset.clamp(0, _scroll.position.maxScrollExtent),
        );
      }
    });
  }

  @override
  void initState() {
    super.initState();
    widget.dragPosition.addListener(_trackDrag);
    _restore();
  }

  @override
  void didUpdateWidget(covariant _WeekGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.restoration != widget.restoration) _restore();
  }

  @override
  void dispose() {
    widget.dragPosition.removeListener(_trackDrag);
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
      final height = math.max(
        160.0,
        (constraints.maxHeight - 24 - (rows - 1) * 8) / rows,
      );
      return GridView.builder(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
        itemCount: widget.actionZones == null ? 7 : 8,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
          mainAxisExtent: height,
        ),
        itemBuilder: (_, index) =>
            index == 7 ? widget.actionZones! : widget.panel(widget.days[index]),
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

class _WeekActionZones extends StatelessWidget {
  const _WeekActionZones({
    required this.placementId,
    required this.linked,
    required this.columns,
    required this.enabled,
    required this.onHover,
    required this.onAction,
  });
  final String placementId;
  final bool linked, enabled;
  final int columns;
  final void Function(WeeklyDropAction, bool) onHover;
  final ValueChanged<WeeklyDropAction> onAction;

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
            placementId: placementId,
            linked: linked,
            enabled: enabled,
            onHover: (active) => onHover(action, active),
            onAction: () => onAction(action),
          ),
      ],
    ),
  );
}

class _WeekActionTarget extends StatefulWidget {
  const _WeekActionTarget({
    super.key,
    required this.action,
    required this.placementId,
    required this.linked,
    required this.enabled,
    required this.onHover,
    required this.onAction,
  });
  final WeeklyDropAction action;
  final String placementId;
  final bool linked, enabled;
  final ValueChanged<bool> onHover;
  final VoidCallback onAction;

  @override
  State<_WeekActionTarget> createState() => _WeekActionTargetState();
}

class _WeekActionTargetState extends State<_WeekActionTarget> {
  OverlayEntry? _label;

  void _hideLabel() {
    _label?.remove();
    _label?.dispose();
    _label = null;
    widget.onHover(false);
  }

  void _showLabel() {
    widget.onHover(true);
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
            text: widget.action.label(widget.linked),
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
                  widget.action.label(widget.linked),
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
  void dispose() {
    _hideLabel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DragTarget<String>(
    onWillAcceptWithDetails: (details) {
      if (!widget.enabled || details.data != widget.placementId) return false;
      _showLabel();
      return true;
    },
    onMove: (_) => _showLabel(),
    onLeave: (_) => _hideLabel(),
    onAcceptWithDetails: (_) {
      _hideLabel();
      widget.onAction();
    },
    builder: (context, candidates, rejected) => Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.divider),
      ),
      foregroundDecoration: candidates.isEmpty
          ? null
          : BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: widget.action == WeeklyDropAction.remove
                    ? Colors.red.shade700
                    : AppColors.primary,
                width: 2,
              ),
            ),
      child: Icon(
        widget.action.icon(widget.linked),
        size: 24,
        color: !widget.enabled
            ? AppColors.textSecondary
            : widget.action == WeeklyDropAction.remove
            ? Colors.red.shade700
            : AppColors.primary,
      ),
    ),
  );
}

class _WeekEdge extends StatefulWidget {
  const _WeekEdge({required this.direction, required this.onWeek});
  final int direction;
  final bool Function(int) onWeek;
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
        _timer = Timer(const Duration(milliseconds: 450), _advance);
      }
      return true;
    },
    onLeave: (_) {
      _timer?.cancel();
      _hovering = false;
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
    required this.dragged,
    required this.onScroll,
    required this.onFocus,
    required this.onNew,
    required this.onFromBoard,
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
  final VoidCallback onFocus, onNew, onFromBoard, onDragEnd;
  final ValueChanged<String> onEdit, onDrag;
  final ValueChanged<DragUpdateDetails> onDragUpdate;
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
        foregroundDecoration: candidates.isEmpty
            ? null
            : BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.primary, width: 2),
              ),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: candidates.isNotEmpty
                ? AppColors.primary
                : today
                ? AppColors.primary.withValues(alpha: 0.55)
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
                  PopupMenuButton<String>(
                    tooltip: 'Add to ${DateFormat.MMMEd().format(date)}',
                    enabled: !dayLocked,
                    padding: EdgeInsets.zero,
                    style: IconButton.styleFrom(
                      minimumSize: const Size(36, 36),
                      maximumSize: const Size(36, 36),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.standard,
                    ),
                    icon: const Icon(Icons.add_rounded, size: 18),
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
                  itemCount: rows.length + (rows.isEmpty ? 0 : 1),
                  itemBuilder: (context, index) {
                    if (index == rows.length) {
                      return const SizedBox(height: 32);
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
                                          height: 1.3,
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
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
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
                        width: constraints.maxWidth - 16,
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
                              onDragStarted: () => widget.onDrag(placement.id),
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
                      key: ValueKey(placement.id),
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
                          child: IgnorePointer(
                            ignoring: widget.dragged == placement.id,
                            child: ExcludeSemantics(
                              excluding: widget.dragged == placement.id,
                              child: Opacity(
                                opacity: widget.dragged == placement.id ? 0 : 1,
                                child: child,
                              ),
                            ),
                          ),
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
