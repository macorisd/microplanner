import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/data/workspace_controller.dart';
import '../../../core/data/workspace_limits.dart';
import '../../../core/data/workspace_snapshot.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/widgets/form_actions.dart';
import '../../../core/widgets/limited_text_field.dart';
import '../../../core/widgets/pending_action.dart';
import '../../boards/data/board_catalog.dart';
import '../../tasks/data/models/task.dart';
import '../../tasks/presentation/widgets/editor_panel.dart';
import '../../tasks/presentation/widgets/edit_task_dialog.dart';
import '../../tasks/presentation/widgets/expanded_description.dart';
import '../../tasks/presentation/widgets/form_dialog.dart';
import '../../tasks/presentation/widgets/save_status.dart';
import '../../tasks/presentation/widgets/task_date_picker.dart';
import '../../tasks/presentation/widgets/task_form_keyboard.dart';
import '../data/weekly_actions.dart';
import '../data/weekly_plan.dart';

Future<DateTime?> chooseWeeklyDate(
  BuildContext context,
  DateTime initial, {
  String title = 'Select date',
}) => showTaskDatePicker(
  context: context,
  initialDate: initial,
  firstDate: DateTime(1900),
  lastDate: DateTime(2999, 12, 31),
  locale: const Locale('en', 'GB'),
  initialEntryMode: DatePickerEntryMode.calendar,
  title: title,
);

Future<void> planTaskFromEditor(BuildContext context, Task draft) async {
  final workspace = context.read<WorkspaceController>();
  final owner = workspace.ownerId;
  final date = await chooseWeeklyDate(context, DateTime.now());
  if (date == null || !context.mounted || workspace.ownerId != owner) return;
  final previous = {
    for (final operation in workspace.outbox?.operations ?? []) operation.id,
  };
  final result = WeeklyActions(
    workspace,
  ).schedule(draft.id, PlanDate.key(date));
  // Scheduling is independent of the still-open task draft.
  final operation = workspace.outbox?.operations
      .where((operation) => !previous.contains(operation.id))
      .firstOrNull;
  final accepted = operation != null && operation.failure == null
      ? await workspace.outbox!.durable(operation.id)
      : await result;
  result.catchError((Object _) => false);
  if (context.mounted && workspace.ownerId == owner) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          accepted
              ? 'Planned for ${DateFormat.yMMMd().format(date)}. Your task draft stays open.'
              : 'Could not schedule this task. Your draft has been kept.',
        ),
      ),
    );
  }
}

Future<String?> chooseWeeklyBoard(
  BuildContext context, {
  required int appearances,
}) => showMotionDialog<String>(
  context: context,
  builder: (context) {
    final workspace = context.watch<WorkspaceController>();
    final data = workspace.outbox?.projected ?? workspace.snapshot;
    return FormDialog(
      title: const Text('Choose a board'),
      compactFooter: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            appearances > 1
                ? 'Creates one task for all $appearances linked appearances.'
                : 'Your planned item will be linked to the new task.',
          ),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: ListView(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              children: [
                for (final board in data.boards)
                  ListTile(
                    leading: Icon(
                      boardIcons[board.icon] ?? Icons.dashboard_rounded,
                      color: Color(board.color),
                    ),
                    title: Text(board.name),
                    onTap: () => Navigator.pop(context, board.id),
                  ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          style: TextButton.styleFrom(foregroundColor: Colors.red.shade700),
          child: const Text('Cancel'),
        ),
      ],
    );
  },
);

class WeeklyTaskPicker extends StatefulWidget {
  const WeeklyTaskPicker({super.key});
  @override
  State<WeeklyTaskPicker> createState() => _WeeklyTaskPickerState();
}

class _WeeklyTaskPickerState extends State<WeeklyTaskPicker> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final workspace = context.watch<WorkspaceController>();
    final data = workspace.outbox?.projected ?? workspace.snapshot;
    final boards = {for (final board in data.boards) board.id: board};
    final tasks =
        data.tasks
            .where(
              (task) => '${task.name} ${boards[task.boardId]?.name ?? ''}'
                  .toLowerCase()
                  .contains(_query.toLowerCase()),
            )
            .toList()
          ..sort((a, b) {
            final board = (boards[a.boardId]?.sortOrder ?? 0).compareTo(
              boards[b.boardId]?.sortOrder ?? 0,
            );
            return board != 0
                ? board
                : a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });
    return FormDialog(
      title: const Text('Add from board'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            decoration: const InputDecoration(
              labelText: 'Search tasks or boards',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 350,
            child: tasks.isEmpty
                ? const Center(child: Text('No matching tasks.'))
                : ListView.builder(
                    itemCount: tasks.length,
                    itemBuilder: (context, index) {
                      final task = tasks[index];
                      final board = boards[task.boardId];
                      final content = data.weeklyItems
                          .where((i) => i.taskId == task.id)
                          .firstOrNull;
                      final dates =
                          data.weeklyPlacements
                              .where((p) => p.itemId == content?.id)
                              .map((p) => p.date)
                              .toSet()
                              .toList()
                            ..sort();
                      final busy =
                          workspace.outbox?.pendingTaskIds.contains(task.id) ??
                          false;
                      return ListTile(
                        leading: Icon(
                          boardIcons[board?.icon] ?? Icons.dashboard_rounded,
                          color: Color(board?.color ?? 0xff000000),
                        ),
                        title: Text(
                          task.name,
                          style: TextStyle(
                            decoration: task.isCompleted
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                        subtitle: Text(
                          '${board?.name ?? ''}${dates.isEmpty ? '' : '\nPlanned: ${dates.take(3).join(', ')}${dates.length > 3 ? '…' : ''}'}',
                        ),
                        trailing: task.isCompleted
                            ? const Icon(Icons.check_rounded, size: 18)
                            : null,
                        enabled: workspace.canWrite && !busy,
                        onTap: () => Navigator.pop(context, task.id),
                      );
                    },
                  ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          style: TextButton.styleFrom(foregroundColor: Colors.red.shade700),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class WeeklyItemDialog extends StatefulWidget {
  const WeeklyItemDialog({super.key, required this.date, this.placementId});
  final String date;
  final String? placementId;
  @override
  State<WeeklyItemDialog> createState() => _WeeklyItemDialogState();
}

class _WeeklyItemDialogState extends State<WeeklyItemDialog>
    with PendingActionState<WeeklyItemDialog> {
  final _form = GlobalKey<FormState>();
  final _panel = GlobalKey();
  final _footer = GlobalKey();
  final _descriptionFocus = FocusNode();
  late final WeeklyActions _actions = WeeklyActions(
    context.read<WorkspaceController>(),
  );
  late final WorkspaceSnapshot _original = _actions.data.clone();
  late final WeeklyItem _initial = widget.placementId == null
      ? WeeklyItem(
          id: const Uuid().v4(),
          name: '',
          priorityIndex: _original.weeklyPreferences.defaultPriorityIndex,
        )
      : WeeklyData.resolve(
          _original,
          _original.weeklyItems.firstWhere(
            (item) =>
                item.id ==
                _original.weeklyPlacements
                    .firstWhere((p) => p.id == widget.placementId)
                    .itemId,
          ),
        ).copyWith(
          isCompleted: _original.weeklyPlacements
              .firstWhere((p) => p.id == widget.placementId)
              .isCompleted,
        );
  late final _name = TextEditingController(text: _initial.name)
    ..addListener(_changed);
  late final _description = TextEditingController(
    text: _initial.description ?? '',
  )..addListener(_changed);
  late int _priority = _initial.priorityIndex;
  late bool _completed = _initial.isCompleted;
  late int? _color = _initial.textColor;
  late final String _date = widget.date;
  bool get _new => widget.placementId == null;
  WeeklyItem get _edited => _initial.copyWith(
    name: _name.text.trim(),
    description: _description.text.trim().isEmpty
        ? null
        : _description.text.trim(),
    priorityIndex: _priority,
    isCompleted: _completed,
    textColor: _color,
  );
  bool get _dirty =>
      _new ||
      _edited.name != _initial.name ||
      _edited.description != _initial.description ||
      _priority != _initial.priorityIndex ||
      _completed != _initial.isCompleted ||
      _color != _initial.textColor;
  bool get _valid =>
      WorkspaceLimits.nameError(_name.text) == null &&
      WorkspaceLimits.descriptionError(_description.text) == null;
  bool get _enabled =>
      !actionBlocked &&
      _actions.workspace.canWrite &&
      (_new || !_actions.itemLocked(_initial.id));
  bool get _canSave => _enabled && _valid && _dirty;
  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _descriptionFocus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_canSave || !_form.currentState!.validate()) return;
    final saved = await submitOnce(
      () => _new
          ? _actions.create(_date, _edited)
          : _actions.save(
              _original,
              _edited,
              placementId: widget.placementId,
              date: _date,
            ),
    );
    if (saved && mounted) closeForm();
  }

  Future<void> _editTask() async {
    if (!_enabled || !_valid || _initial.taskId == null) return;
    final source = _original.tasks
        .where((t) => t.id == _initial.taskId)
        .firstOrNull;
    if (source == null) return;
    var accepted = false;
    await pickOnce(
      () => showMotionDialog<void>(
        context: context,
        builder: (_) => EditTaskDialog(
          task: source,
          draft: source.copyWith(name: _edited.name),
          hasExternalChanges: _dirty,
          onSave: (updated) => _actions.saveTask(
            _original,
            updated,
            _initial.id,
            _color,
            placementId: widget.placementId,
            date: _date,
            appearanceCompleted: _completed,
          ),
          onAccepted: () => accepted = true,
        ),
      ),
    );
    if (accepted && mounted) closeForm();
  }

  @override
  Widget build(BuildContext context) {
    context.watch<WorkspaceController>();
    if (!_actions.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context);
      });
      return const SizedBox.shrink();
    }
    final count = _original.weeklyPlacements
        .where((p) => p.itemId == _initial.id)
        .length;
    final defaultColor = WeeklyData.color(
      _actions.data,
      _initial.copyWith(textColor: null),
    );
    return PendingForm(
      pending: actionBlocked,
      child: Form(
        key: _form,
        child: EditorPanel(
          dialog: true,
          onSubmit: _save,
          canSubmit: _canSave,
          footer: FormActions(
            key: _footer,
            children: [
              TextButton(
                onPressed: actionBlocked ? null : closeForm,
                style: TextButton.styleFrom(
                  foregroundColor: Colors.red.shade700,
                ),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: _canSave ? _save : null,
                child: Text(_new ? 'Create item' : 'Save changes'),
              ),
            ],
          ),
          child: Column(
            key: _panel,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _new ? 'New item' : 'Edit planned item',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 4),
              Text(
                DateFormat.yMMMMEEEEd().format(PlanDate.parse(_date)),
                style: const TextStyle(color: AppColors.textSecondary),
              ),
              if (count > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Content changes apply to all $count linked appearances. Each keeps its own completion, day and order.',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              LimitedTextField(
                controller: _name,
                limit: WorkspaceLimits.name,
                validator: WorkspaceLimits.nameError,
                autofocus: _new,
                enabled: _enabled,
                validateOnBlur: true,
                decoration: const InputDecoration(labelText: 'Name'),
                style: const TextStyle(color: Colors.black),
              ),
              if (_initial.taskId == null) ...[
                LimitedTextField(
                  controller: _description,
                  limit: WorkspaceLimits.description,
                  validator: WorkspaceLimits.descriptionError,
                  enabled: _enabled,
                  maxLines: 3,
                  minLines: 2,
                  focusNode: _descriptionFocus,
                  decoration: InputDecoration(
                    labelText: 'Description (optional)',
                    suffixIcon: DescriptionExpandButton(
                      onPressed: !_enabled
                          ? null
                          : () async {
                              final submit = await pickOnce(
                                () => expandDescription(
                                  context,
                                  _description,
                                  taskName: _name.text,
                                  panelKey: _panel,
                                  footerKey: _footer,
                                  canSubmit: () => _canSave,
                                ),
                              );
                              if (submit == true && mounted) _save();
                            },
                    ),
                  ),
                ),
                Text(
                  'Priority',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (var index = 0; index < 3; index++)
                      ChoiceChip(
                        label: Text(TaskPriority.values[index].label),
                        selected: _priority == index,
                        onSelected: !_enabled
                            ? null
                            : (_) {
                                FocusManager.instance.primaryFocus?.unfocus();
                                setState(() => _priority = index);
                              },
                      ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.text_fields_rounded,
                  color: Color(_color ?? defaultColor),
                ),
                title: const Text('Text color'),
                subtitle: Text(
                  _color == null
                      ? 'Default'
                      : '#${_color!.toRadixString(16).substring(2).toUpperCase()}',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                enabled: _enabled,
                onTap: () async {
                  final choice = await pickOnce(
                    () => showMotionDialog<({int? color})>(
                      context: context,
                      builder: (_) => WeeklyColorPicker(
                        color: _color,
                        defaultColor: defaultColor,
                        fromBoard: _initial.taskId != null,
                      ),
                    ),
                  );
                  if (choice != null && mounted) {
                    setState(() => _color = choice.color);
                  }
                },
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Completed'),
                value: _completed,
                onChanged: !_enabled
                    ? null
                    : (value) {
                        FocusManager.instance.primaryFocus?.unfocus();
                        setState(() => _completed = value);
                      },
              ),
              if (_initial.taskId != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Edit task'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  enabled: _enabled && _valid,
                  onTap: _editTask,
                ),
              SaveStatus(error: submissionError),
            ],
          ),
        ),
      ),
    );
  }
}

class WeeklyColorPicker extends StatefulWidget {
  const WeeklyColorPicker({
    super.key,
    required this.color,
    required this.defaultColor,
    this.fromBoard = false,
  });
  final int? color;
  final int defaultColor;
  final bool fromBoard;
  @override
  State<WeeklyColorPicker> createState() => _WeeklyColorPickerState();
}

class _WeeklyColorPickerState extends State<WeeklyColorPicker> {
  late int? _color = widget.color;
  void _select(int? color) {
    setState(() => _color = color);
  }

  @override
  Widget build(BuildContext context) => TaskFormKeyboard(
    canSubmit: true,
    onSubmit: () => Navigator.pop(context, (color: _color)),
    child: FormDialog(
      title: const Text('Text color'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: ChoiceChip(
              showCheckmark: false,
              backgroundColor: AppColors.surface,
              selectedColor: AppColors.primaryLight,
              labelStyle: const TextStyle(color: AppColors.textPrimary),
              side: BorderSide(
                color: _color == null ? AppColors.primary : AppColors.divider,
              ),
              avatar: Container(
                key: const ValueKey('weekly-default-color-swatch'),
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: Color(widget.defaultColor),
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.divider),
                ),
              ),
              label: Text(
                widget.fromBoard
                    ? 'Default color (from board)'
                    : 'Default color',
              ),
              selected: _color == null,
              onSelected: (_) => _select(null),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final color in [0xff000000, ...boardColors])
                Tooltip(
                  message:
                      '#${color.toRadixString(16).substring(2).toUpperCase()}',
                  child: Semantics(
                    button: true,
                    selected: _color == color,
                    label: 'Color ${color.toRadixString(16).substring(2)}',
                    child: InkWell(
                      onTap: () => _select(color),
                      customBorder: const CircleBorder(),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: Color(color),
                              shape: BoxShape.circle,
                              border: Border.all(color: AppColors.divider),
                            ),
                            child: _color == color
                                ? Icon(
                                    Icons.check_rounded,
                                    size: 22,
                                    color:
                                        ThemeData.estimateBrightnessForColor(
                                              Color(color),
                                            ) ==
                                            Brightness.dark
                                        ? Colors.white
                                        : Colors.black,
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          style: TextButton.styleFrom(foregroundColor: Colors.red.shade700),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (color: _color)),
          child: const Text('Apply'),
        ),
      ],
    ),
  );
}
