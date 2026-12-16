import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../core/data/workspace_controller.dart';
import '../../../core/data/workspace_snapshot.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/utils/input_mode.dart';
import '../../../core/widgets/form_actions.dart';
import '../../boards/data/board_catalog.dart';
import '../../boards/data/models/board.dart';
import '../data/weekly_task_order.dart';

Future<String?> chooseWeeklyBoard(
  BuildContext context, {
  required int appearances,
}) => showMotionDialog<String>(
  context: context,
  builder: (_) => _SourcePicker(tasks: false, appearances: appearances),
);

class WeeklyTaskPicker extends StatelessWidget {
  const WeeklyTaskPicker({super.key});
  @override
  Widget build(BuildContext context) => const _SourcePicker(tasks: true);
}

class _SourcePicker extends StatefulWidget {
  const _SourcePicker({required this.tasks, this.appearances = 1});
  final bool tasks;
  final int appearances;
  @override
  State<_SourcePicker> createState() => _SourcePickerState();
}

class _SourcePickerState extends State<_SourcePicker> {
  late final _owner = context.read<WorkspaceController>().ownerId;
  String? _boardId;
  String _boardQuery = '';
  double _boardOffset = 0;
  void _back() => setState(() => _boardId = null);

  @override
  Widget build(BuildContext context) {
    final workspace = context.watch<WorkspaceController>();
    if (workspace.ownerId != _owner) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context);
      });
      return const SizedBox.shrink();
    }
    final data = workspace.outbox?.projected ?? workspace.snapshot;
    final board = data.boards.where((b) => b.id == _boardId).firstOrNull;
    return PopScope(
      canPop: board == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && board != null) _back();
      },
      child: board == null
          ? _BoardStage(
              boards: data.boards,
              tasks: widget.tasks,
              appearances: widget.appearances,
              query: _boardQuery,
              initialOffset: _boardOffset,
              onQuery: (value) => _boardQuery = value,
              onScroll: (value) => _boardOffset = value,
              onSelected: (id) {
                if (!widget.tasks) {
                  Navigator.pop(context, id);
                  return;
                }
                setState(() => _boardId = id);
              },
            )
          : _TaskStage(
              key: ValueKey(board.id),
              board: board,
              data: data,
              workspace: workspace,
              onBack: _back,
            ),
    );
  }
}

/// Header, search and footer stay outside the actual bounded scrolling list.
class _PickerFrame extends StatelessWidget {
  const _PickerFrame({
    required this.title,
    required this.list,
    this.subtitle,
    this.search,
    this.searchKey,
    this.onBack,
  });
  final String title;
  final Widget list;
  final Widget? subtitle, search;
  final GlobalKey? searchKey;
  final VoidCallback? onBack;
  @override
  Widget build(BuildContext context) {
    final compact =
        usesTouchControls(context) || MediaQuery.sizeOf(context).width < 600;
    final inset = compact ? 16.0 : 24.0;
    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: compact ? 16 : 40,
        vertical: 24,
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 480,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 560),
          child: LayoutBuilder(
            builder: (context, constraints) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight:
                        constraints.maxHeight *
                        (constraints.maxHeight < 360 ? 0.3 : 0.5),
                  ),
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: EdgeInsets.all(inset),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              if (onBack != null) ...[
                                IconButton(
                                  tooltip: 'Back to boards',
                                  onPressed: onBack,
                                  icon: const Icon(Icons.arrow_back_rounded),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: Text(
                                  title,
                                  style: Theme.of(
                                    context,
                                  ).textTheme.headlineSmall,
                                ),
                              ),
                            ],
                          ),
                          if (subtitle != null) ...[
                            const SizedBox(height: 12),
                            subtitle!,
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                if (search != null)
                  Padding(
                    key: searchKey,
                    padding: EdgeInsets.fromLTRB(inset, 0, inset, 12),
                    child: search,
                  ),
                Flexible(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: inset),
                    child: list,
                  ),
                ),
                FormFooter(
                  compactTop: true,
                  child: FormActions(
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.red.shade700,
                        ),
                        child: const Text('Cancel'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BoardStage extends StatefulWidget {
  const _BoardStage({
    required this.boards,
    required this.tasks,
    required this.appearances,
    required this.query,
    required this.initialOffset,
    required this.onSelected,
    required this.onQuery,
    required this.onScroll,
  });
  final List<Board> boards;
  final bool tasks;
  final int appearances;
  final String query;
  final double initialOffset;
  final ValueChanged<String> onSelected, onQuery;
  final ValueChanged<double> onScroll;
  @override
  State<_BoardStage> createState() => _BoardStageState();
}

class _BoardStageState extends State<_BoardStage> {
  late final _query = TextEditingController(text: widget.query);
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: widget.initialOffset,
  )..addListener(() => widget.onScroll(_scroll.offset));
  final _searchKey = GlobalKey();
  late bool _search = widget.query.isNotEmpty;
  bool _queued = false;

  void _measure() {
    if (_queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted ||
          !_scroll.hasClients ||
          !_scroll.position.hasContentDimensions) {
        return;
      }
      final position = _scroll.position;
      if (position.pixels > position.maxScrollExtent) {
        _scroll.jumpTo(position.maxScrollExtent);
      }
      if (_query.text.isNotEmpty) return;
      final searchBox =
          _searchKey.currentContext?.findRenderObject() as RenderBox?;
      final searchHeight = searchBox?.hasSize == true
          ? searchBox!.size.height
          : 0.0;
      // Measure whether the unfiltered list needs scrolling without the search
      // itself. Otherwise adding the field could keep itself visible forever.
      final overflow = position.maxScrollExtent > searchHeight + 0.5;
      if (_search != overflow) setState(() => _search = overflow);
    });
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _measure();
    final boards =
        widget.boards
            .where(
              (b) => b.name.toLowerCase().contains(
                _query.text.trim().toLowerCase(),
              ),
            )
            .toList()
          ..sort((a, b) {
            final result = a.sortOrder.compareTo(b.sortOrder);
            return result != 0 ? result : a.id.compareTo(b.id);
          });
    return _PickerFrame(
      title: widget.tasks ? 'Add from board' : 'Choose a board',
      subtitle: widget.tasks
          ? null
          : Text(
              widget.appearances > 1
                  ? 'Creates one task for all ${widget.appearances} linked appearances.'
                  : 'Your planned item will be linked to the new task.',
            ),
      searchKey: _searchKey,
      search: !_search
          ? null
          : TextField(
              controller: _query,
              decoration: const InputDecoration(
                labelText: 'Search boards',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (value) {
                widget.onQuery(value);
                if (_scroll.hasClients) _scroll.jumpTo(0);
                setState(() {});
              },
            ),
      list: NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          _measure();
          return false;
        },
        child: ListView(
          controller: _scroll,
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          children: [
            if (boards.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  _query.text.isEmpty
                      ? 'No boards available.'
                      : 'No matching boards.',
                ),
              ),
            for (final board in boards)
              ListTile(
                key: ValueKey('weekly-board:${board.id}'),
                leading: Icon(
                  boardIcons[board.icon] ?? Icons.dashboard_rounded,
                  color: Color(board.color),
                ),
                title: Text(board.name),
                trailing: widget.tasks
                    ? const Icon(Icons.chevron_right_rounded)
                    : null,
                onTap: () {
                  FocusManager.instance.primaryFocus?.unfocus();
                  widget.onSelected(board.id);
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _TaskStage extends StatefulWidget {
  const _TaskStage({
    super.key,
    required this.board,
    required this.data,
    required this.workspace,
    required this.onBack,
  });
  final Board board;
  final WorkspaceSnapshot data;
  final WorkspaceController workspace;
  final VoidCallback onBack;
  @override
  State<_TaskStage> createState() => _TaskStageState();
}

class _TaskStageState extends State<_TaskStage> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final tasks = orderedWeeklyTasks(
      widget.data.tasks.where(
        (t) =>
            t.boardId == widget.board.id &&
            t.name.toLowerCase().contains(_query.trim().toLowerCase()),
      ),
      DateTime.now(),
    );
    final sourceTasks = {
      for (final item in widget.data.weeklyItems)
        if (item.taskId != null) item.id: item.taskId!,
    };
    final plannedDates = <String, Set<String>>{};
    for (final placement in widget.data.weeklyPlacements) {
      final taskId = sourceTasks[placement.itemId];
      if (taskId != null) {
        (plannedDates[taskId] ??= {}).add(placement.date);
      }
    }
    return _PickerFrame(
      title: 'Add from board',
      onBack: widget.onBack,
      subtitle: Row(
        children: [
          Icon(
            boardIcons[widget.board.icon] ?? Icons.dashboard_rounded,
            size: 20,
            color: Color(widget.board.color),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(widget.board.name)),
        ],
      ),
      search: TextField(
        decoration: const InputDecoration(
          labelText: 'Search tasks',
          prefixIcon: Icon(Icons.search),
        ),
        onChanged: (value) => setState(() => _query = value),
      ),
      list: tasks.isEmpty
          ? const SingleChildScrollView(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('No matching tasks.'),
              ),
            )
          : ListView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: tasks.length,
              itemBuilder: (context, index) {
                final task = tasks[index];
                final dates = (plannedDates[task.id]?.toList() ?? <String>[])
                  ..sort();
                final busy =
                    widget.workspace.outbox?.pendingTaskIds.contains(task.id) ??
                    false;
                return ListTile(
                  key: ValueKey('weekly-task:${task.id}'),
                  title: Text(
                    task.name,
                    style: TextStyle(
                      color: task.isCompleted
                          ? AppColors.textTertiary
                          : AppColors.textPrimary,
                      decoration: task.isCompleted
                          ? TextDecoration.lineThrough
                          : null,
                      decorationColor: AppColors.textTertiary,
                    ),
                  ),
                  subtitle: Text(
                    '${DateFormat('d MMM y, HH:mm').format(task.deadline.toLocal())}'
                    '${dates.isEmpty ? '' : '\nPlanned: ${dates.take(3).join(', ')}${dates.length > 3 ? '\u2026' : ''}'}',
                  ),
                  trailing: Text(
                    '!' * (task.priorityIndex + 1),
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  enabled: widget.workspace.canWrite && !busy,
                  onTap: () => Navigator.pop(context, task.id),
                );
              },
            ),
    );
  }
}
