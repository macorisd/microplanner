import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import '../../tasks/presentation/widgets/action_confirmation_dialog.dart';
import '../../tasks/presentation/widgets/add_task_dialog.dart';
import '../../tasks/presentation/widgets/edit_task_dialog.dart';
import '../../tasks/presentation/widgets/editor_panel.dart';
import '../../tasks/presentation/widgets/expanded_description.dart';
import '../../tasks/presentation/widgets/form_dialog.dart';
import '../../tasks/presentation/widgets/save_status.dart';
import '../../tasks/presentation/widgets/task_date_picker.dart';
import '../../tasks/presentation/widgets/task_form_keyboard.dart';
import '../data/weekly_actions.dart';
import '../data/weekly_plan.dart';

Future<DateTime?> chooseWeeklyDate(BuildContext context, DateTime initial) =>
    showTaskDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1900),
      lastDate: DateTime(2999, 12, 31),
      locale: const Locale('en', 'GB'),
      initialEntryMode: DatePickerEntryMode.calendar,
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
        );
  late final _name = TextEditingController(text: _initial.name)
    ..addListener(_changed);
  late final _description = TextEditingController(
    text: _initial.description ?? '',
  )..addListener(_changed);
  late int _priority = _initial.priorityIndex;
  late bool _completed = _initial.isCompleted;
  late int? _color = _initial.textColor;
  late String _date = widget.date;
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
      _color != _initial.textColor ||
      _date != widget.date;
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

  Future<void> _move() async {
    final date = await pickOnce(
      () => chooseWeeklyDate(context, PlanDate.parse(_date)),
    );
    if (date != null && mounted) setState(() => _date = PlanDate.key(date));
  }

  Future<void> _duplicate() async {
    final linked = await pickOnce(
      () => showMotionDialog<bool>(
        context: context,
        builder: (context) => FormDialog(
          title: const Text('Duplicate item'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_dirty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Duplicating will also save your current changes.',
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.link_rounded),
                title: const Text('Duplicate with link'),
                subtitle: const Text(
                  'Share content and completion. Plan each appearance separately.',
                ),
                onTap: () => Navigator.pop(context, true),
              ),
              ListTile(
                leading: const Icon(Icons.content_copy_rounded),
                title: const Text('Duplicate without link'),
                subtitle: const Text(
                  'Create an independent item without a board, keeping its content and color.',
                ),
                onTap: () => Navigator.pop(context, false),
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
        ),
      ),
    );
    if (linked == null || !mounted) return;
    if (await submitOnce(
          () => _actions.save(
            _original,
            _edited,
            placementId: widget.placementId,
            date: _date,
            duplicateLinked: linked,
          ),
        ) &&
        mounted) {
      closeForm();
    }
  }

  Future<void> _remove() async {
    var accepted = false;
    await pickOnce(
      () => showMotionDialog<void>(
        context: context,
        builder: (_) => ActionConfirmationDialog(
          title: 'Remove from plan?',
          message:
              'Remove this appearance? Other planned appearances and its board task will be kept.',
          actionLabel: 'Delete',
          pendingLabel: 'Deleting…',
          destructive: true,
          onConfirm: () {
            final future = _actions.remove(widget.placementId!);
            final operation = _actions.workspace.outbox?.operations.lastOrNull;
            if (operation != null && operation.failure == null) {
              _actions.workspace.outbox!
                  .durable(operation.id)
                  .then((value) => accepted = value);
            }
            return future.then((value) {
              accepted = value;
              return value;
            });
          },
        ),
      ),
    );
    if (!mounted) return;
    if (accepted ||
        !_actions.data.weeklyPlacements.any(
          (p) => p.id == widget.placementId,
        )) {
      closeForm();
    }
  }

  Future<void> _fullTask() async {
    final task = _original.tasks.firstWhere((t) => t.id == _initial.taskId);
    var accepted = false;
    await pickOnce(
      () => showMotionDialog<void>(
        context: context,
        builder: (_) => EditTaskDialog(
          task: task,
          draft: task.copyWith(
            name: _edited.name,
            description: _edited.description,
          ),
          hasExternalChanges:
              _color != _initial.textColor ||
              _completed != _initial.isCompleted ||
              _date != widget.date,
          onAccepted: () => accepted = true,
          onSave: (updated) => _actions.saveTask(
            _original,
            updated.copyWith(isCompleted: _completed),
            _initial.id,
            _color,
            placementId: widget.placementId,
            date: _date,
          ),
        ),
      ),
    );
    if (accepted && mounted) closeForm();
  }

  Future<void> _addToBoard() async {
    var accepted = false;
    await pickOnce(() async {
      final boardId = await chooseWeeklyBoard(
        context,
        appearances: _actions.data.weeklyPlacements
            .where((p) => p.itemId == _initial.id)
            .length,
      );
      if (boardId == null || !mounted) return;
      final newTask = Task.create(
        id: const Uuid().v4(),
        name: _edited.name,
        description: _edited.description,
        boardId: boardId,
        deadline: DateTime.now().add(const Duration(days: 1)),
        type: TaskType.unassigned,
        priority: TaskPriority.values[_priority],
      );
      await showMotionDialog<void>(
        context: context,
        builder: (_) => AddTaskDialog(
          draft: newTask,
          onCreated: () => accepted = true,
          onSave:
              ({
                required name,
                required deadline,
                required type,
                required priority,
                subjectId,
                description,
              }) => _actions.convert(
                _original,
                _edited,
                newTask.copyWith(
                  name: name,
                  deadline: deadline,
                  type: type,
                  priority: priority,
                  subjectId: subjectId,
                  description: description,
                ),
                placementId: widget.placementId,
                date: _date,
              ),
          onSaveWithType:
              ({
                required name,
                required deadline,
                required type,
                required priority,
                subjectId,
                description,
                typeId,
                reminderMinutes,
              }) => _actions.convert(
                _original,
                _edited,
                newTask.copyWith(
                  name: name,
                  deadline: deadline,
                  type: type,
                  priority: priority,
                  subjectId: subjectId,
                  description: description,
                  typeId: typeId,
                  reminderMinutes: reminderMinutes,
                ),
                placementId: widget.placementId,
                date: _date,
              ),
        ),
      );
    });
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
                    'Content changes apply to all $count linked appearances. Each keeps its own day and order.',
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
                style: TextStyle(color: Color(_color ?? defaultColor)),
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
              if (!_new) ...[
                const Divider(),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    TextButton.icon(
                      onPressed: _enabled && _valid
                          ? (_initial.taskId == null ? _addToBoard : _fullTask)
                          : null,
                      icon: Icon(
                        _initial.taskId == null
                            ? Icons.dashboard_outlined
                            : Icons.edit_outlined,
                      ),
                      label: Text(
                        _initial.taskId == null ? 'Add to board' : 'Edit task',
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _enabled && _valid ? _duplicate : null,
                      icon: const Icon(Icons.content_copy_rounded),
                      label: const Text('Duplicate'),
                    ),
                    TextButton.icon(
                      onPressed: _enabled ? _move : null,
                      icon: const Icon(Icons.event_outlined),
                      label: const Text('Move to date'),
                    ),
                    TextButton.icon(
                      onPressed: _enabled ? _remove : null,
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: const Text('Remove from plan'),
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.red.shade700,
                      ),
                    ),
                  ],
                ),
              ],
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
  });
  final int? color;
  final int defaultColor;
  @override
  State<WeeklyColorPicker> createState() => _WeeklyColorPickerState();
}

class _WeeklyColorPickerState extends State<WeeklyColorPicker> {
  late int? _color = widget.color;
  late final _hex = TextEditingController(
    text: (_color ?? widget.defaultColor)
        .toRadixString(16)
        .substring(2)
        .toUpperCase(),
  );
  bool get _valid => RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(_hex.text);
  void _select(int? color) {
    setState(() {
      _color = color;
      _hex.text = (color ?? widget.defaultColor)
          .toRadixString(16)
          .substring(2)
          .toUpperCase();
    });
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TaskFormKeyboard(
    canSubmit: _valid,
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
              label: const Text('Default color'),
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
          const SizedBox(height: 16),
          TextField(
            controller: _hex,
            decoration: InputDecoration(
              labelText: 'Custom color',
              prefixText: '#',
              helperText: _valid ? 'Six hexadecimal digits' : null,
              errorText: _valid ? null : 'Enter six hexadecimal digits.',
            ),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F]')),
              LengthLimitingTextInputFormatter(6),
            ],
            onChanged: (_) => setState(() {
              if (_valid) _color = 0xff000000 | int.parse(_hex.text, radix: 16);
            }),
          ),
          for (var channel = 0; channel < 3; channel++)
            Row(
              children: [
                SizedBox(width: 20, child: Text(['R', 'G', 'B'][channel])),
                Expanded(
                  child: Slider(
                    value:
                        (((_color ?? widget.defaultColor) >>
                                    ((2 - channel) * 8)) &
                                255)
                            .toDouble(),
                    min: 0,
                    max: 255,
                    divisions: 255,
                    semanticFormatterCallback: (value) =>
                        '${['Red', 'Green', 'Blue'][channel]} ${value.round()}',
                    onChanged: (value) {
                      final shift = (2 - channel) * 8;
                      _select(
                        ((_color ?? widget.defaultColor) & ~(255 << shift)) |
                            (value.round() << shift),
                      );
                    },
                  ),
                ),
              ],
            ),
          const SizedBox(height: 12),
          Container(
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.surfaceVariant,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'Your planned item',
              style: TextStyle(color: Color(_color ?? widget.defaultColor)),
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
        FilledButton(
          onPressed: _valid
              ? () => Navigator.pop(context, (color: _color))
              : null,
          child: const Text('Apply'),
        ),
      ],
    ),
  );
}
