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
import '../../../core/widgets/form_section_title.dart';
import '../../../core/widgets/limited_text_field.dart';
import '../../../core/widgets/pending_action.dart';
import '../../boards/data/board_catalog.dart';
import '../../tasks/data/models/task.dart';
import '../../tasks/presentation/widgets/editor_panel.dart';
import '../../tasks/presentation/widgets/edit_task_dialog.dart';
import '../../tasks/presentation/widgets/expanded_description.dart';
import '../../tasks/presentation/widgets/category_editor.dart';
import '../../tasks/presentation/widgets/task_completion.dart';
import '../../tasks/presentation/widgets/task_priority_selector.dart';
import '../../tasks/presentation/widgets/task_form_error_notice.dart';
import '../../tasks/presentation/widgets/task_date_picker.dart';
import '../data/weekly_actions.dart';
import '../data/weekly_plan.dart';
import 'weekly_source_picker.dart';

export 'weekly_source_picker.dart' show WeeklyTaskPicker, chooseWeeklyBoard;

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
              ? 'Planned for ${DateFormat.yMMMd().format(date)}.'
              : 'Could not schedule this task. Your draft has been kept.',
        ),
      ),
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
      ? WeeklyItem(id: const Uuid().v4(), name: '')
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
  late int? _priority = _initial.priorityIndex;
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

  Future<void> _addExisting() async {
    if (!_new || !_enabled) return;
    final taskId = await pickOnce(
      () => showMotionDialog<String>(
        context: context,
        builder: (_) => const WeeklyTaskPicker(),
      ),
    );
    if (taskId == null || !mounted || !_enabled || !_actions.active) return;
    final saved = await submitOnce(() => _actions.schedule(taskId, _date));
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
          draft: source.copyWith(
            name: _edited.name,
            description: _edited.description,
            priority: TaskPriority.values[_priority!],
          ),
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
    final linked = _initial.taskId != null;
    final source = _actions.data.tasks
        .where((t) => t.id == _initial.taskId)
        .firstOrNull;
    final board = _actions.data.boards
        .where((b) => b.id == source?.boardId)
        .firstOrNull;
    final defaultColor = WeeklyData.color(
      _actions.data,
      _initial.copyWith(textColor: null),
    );
    final effectiveColor = _color ?? defaultColor;
    return TaskFormErrorNotice(
      error: submissionError,
      attempt: submissionAttempt,
      pending: actionBlocked,
      child: PendingForm(
        pending: actionBlocked,
        child: Form(
          key: _form,
          child: EditorPanel(
            dialog: true,
            onSubmit: _save,
            canSubmit: _canSave,
            contentKey: _panel,
            footerKey: _footer,
            footer: FormActions(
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
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                EditorHeading(
                  title: _new ? 'New planned item' : 'Edit planned item',
                  icon: _new ? Icons.add_task_rounded : Icons.edit_outlined,
                ),
                const SizedBox(height: 4),
                Text(
                  DateFormat.yMMMMEEEEd().format(PlanDate.parse(_date)),
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 16),
                if (_new) ...[
                  TextButton.icon(
                    onPressed: _enabled ? _addExisting : null,
                    style: taskPlanningButtonStyle(),
                    icon: const Icon(Icons.playlist_add_rounded),
                    label: const Text(
                      'Add existing task from board',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 12),
                ] else if (linked) ...[
                  TextButton.icon(
                    onPressed: _enabled && _valid && board != null
                        ? _editTask
                        : null,
                    style: TextButton.styleFrom(
                      foregroundColor: Color(board?.color ?? defaultColor),
                      backgroundColor: boardRowBackground(
                        Color(board?.color ?? defaultColor),
                      ),
                      minimumSize: const Size(0, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit board task'),
                  ),
                  const SizedBox(height: 12),
                ],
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
                const SizedBox(height: 8),
                LimitedTextField(
                  controller: _description,
                  limit: WorkspaceLimits.description,
                  validator: WorkspaceLimits.descriptionError,
                  enabled: _enabled,
                  maxLines: 2,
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
                                  emptyName: _new
                                      ? 'New planned item'
                                      : 'Edit planned item',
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
                const SizedBox(height: 8),
                TaskFormCompletion(
                  completed: _completed,
                  enabled: _enabled,
                  onChanged: !_enabled
                      ? null
                      : (value) {
                          FocusManager.instance.primaryFocus?.unfocus();
                          setState(() => _completed = value);
                        },
                ),
                const SizedBox(height: 8),
                const FormSectionTitle('Text color'),
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final palette = IgnorePointer(
                      ignoring: !_enabled,
                      child: ExcludeFocus(
                        excluding: !_enabled,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 328),
                            child: ColorChoices(
                              color: effectiveColor,
                              palette: linked
                                  ? [
                                      for (final value in boardColors)
                                        if (value != defaultColor) value,
                                      if (defaultColor != 0xff000000)
                                        0xff000000,
                                    ]
                                  : null,
                              onChanged: (value) {
                                if (!_enabled) return;
                                FocusManager.instance.primaryFocus?.unfocus();
                                setState(() => _color = value);
                              },
                            ),
                          ),
                        ),
                      ),
                    );
                    if (Theme.of(context).platform == TargetPlatform.windows &&
                        constraints.maxWidth >= 432) {
                      return IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: Semantics(
                                button: true,
                                selected: _color == null,
                                child: Material(
                                  key: const ValueKey('weekly-default-color'),
                                  color: _color == null
                                      ? AppColors.primaryLight
                                      : AppColors.surface,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: BorderSide(
                                      color: _color == null
                                          ? AppColors.primary
                                          : AppColors.divider,
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: !_enabled
                                        ? null
                                        : () {
                                            FocusManager.instance.primaryFocus
                                                ?.unfocus();
                                            setState(() => _color = null);
                                          },
                                    child: Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(
                                            key: const ValueKey(
                                              'weekly-default-color-swatch',
                                            ),
                                            width: 40,
                                            height: 40,
                                            decoration: BoxDecoration(
                                              color: Color(defaultColor),
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: AppColors.divider,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            linked
                                                ? 'Default color (from board)'
                                                : 'Default color',
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                              color: AppColors.textPrimary,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 16),
                            SizedBox(width: 328, child: palette),
                          ],
                        ),
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: ChoiceChip(
                            key: const ValueKey('weekly-default-color'),
                            showCheckmark: false,
                            backgroundColor: AppColors.surface,
                            selectedColor: AppColors.primaryLight,
                            labelStyle: const TextStyle(
                              color: AppColors.textPrimary,
                            ),
                            side: BorderSide(
                              color: _color == null
                                  ? AppColors.primary
                                  : AppColors.divider,
                            ),
                            avatar: Container(
                              key: const ValueKey(
                                'weekly-default-color-swatch',
                              ),
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(
                                color: Color(defaultColor),
                                shape: BoxShape.circle,
                                border: Border.all(color: AppColors.divider),
                              ),
                            ),
                            label: Text(
                              linked
                                  ? 'Default color (from board)'
                                  : 'Default color',
                            ),
                            selected: _color == null,
                            onSelected: !_enabled
                                ? null
                                : (_) {
                                    FocusManager.instance.primaryFocus
                                        ?.unfocus();
                                    setState(() => _color = null);
                                  },
                          ),
                        ),
                        const SizedBox(height: 8),
                        palette,
                      ],
                    );
                  },
                ),
                const SizedBox(height: 16),
                TaskPrioritySelector(
                  value: _priority == null
                      ? null
                      : TaskPriority.values[_priority!],
                  onClear: !_enabled || linked
                      ? null
                      : () => setState(() => _priority = null),
                  onChanged: !_enabled
                      ? null
                      : (value) => setState(() => _priority = value.index),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
