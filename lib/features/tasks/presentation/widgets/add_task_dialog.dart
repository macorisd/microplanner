import '../../../../core/widgets/form_actions.dart';
import 'task_time_picker.dart';
import 'expanded_description.dart';
import 'task_form_keyboard.dart';
import '../../../../core/theme/app_motion.dart';
import 'package:flutter/material.dart';
import '../../../../core/widgets/disclosure_icon.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/input_mode.dart';
import '../../../boards/data/models/subject.dart';
import '../../../boards/data/models/board_task_type.dart';
import '../../../boards/data/board_catalog.dart';
import '../../../boards/providers/boards_provider.dart';
import '../../data/models/task.dart';
import 'task_form_error_notice.dart';
import '../../../../core/data/workspace_limits.dart';
import '../../../../core/widgets/limited_text_field.dart';
import '../../../../core/widgets/pending_action.dart';
import '../../../../core/utils/task_date_range.dart';
import 'subject_dropdown.dart';
import 'task_date_picker.dart';
import 'reminder_selector.dart';
import 'task_completion.dart';

/// Dialog for creating a new task
/// All fields are displayed in a clean, Cashew-inspired form
class AddTaskDialog extends StatefulWidget {
  final Task? draft;
  final Future<bool> Function({
    required String name,
    required DateTime deadline,
    required TaskType type,
    required TaskPriority priority,
    String? subjectId,
    String? description,
    bool isCompleted,
  })
  onSave;
  final Future<bool> Function({
    required String name,
    required DateTime deadline,
    required TaskType type,
    required TaskPriority priority,
    String? subjectId,
    String? description,
    String? typeId,
    int? reminderMinutes,
    bool isCompleted,
  })?
  onSaveWithType;
  final VoidCallback? onCreated;

  const AddTaskDialog({
    super.key,
    required this.onSave,
    this.onSaveWithType,
    this.draft,
    this.onCreated,
  });

  @override
  State<AddTaskDialog> createState() => _AddTaskDialogState();
}

class _AddTaskDialogState extends State<AddTaskDialog>
    with PendingActionState<AddTaskDialog> {
  final _formKey = GlobalKey<FormState>();
  final _panelKey = GlobalKey();
  final _footerKey = GlobalKey();
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _descriptionFocusNode = FocusNode();

  DateTime _deadline = DateTime.now().add(const Duration(days: 1));
  TimeOfDay _deadlineTime = const TimeOfDay(hour: 23, minute: 55);
  TaskType _type = TaskType.unassigned;
  TaskPriority _priority = TaskPriority.low;
  String? _selectedSubjectId;
  String? _selectedTypeId;
  int? _reminderMinutes;
  bool _completed = false;
  bool get _isLoading => actionBlocked;
  bool get _canSubmit =>
      !_isLoading &&
      WorkspaceLimits.nameError(_nameController.text) == null &&
      WorkspaceLimits.descriptionError(_descriptionController.text) == null;

  void _textChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    final draft = widget.draft;
    if (draft != null) {
      _nameController.text = draft.name;
      _descriptionController.text = draft.description ?? '';
      _deadline = draft.deadline;
      _deadlineTime = TimeOfDay.fromDateTime(draft.deadline);
      _type = draft.type;
      _priority = draft.priority;
      _selectedSubjectId = draft.subjectId;
      _selectedTypeId = draft.typeId;
      _reminderMinutes = draft.reminderMinutes;
      _completed = draft.isCompleted;
    }
    _nameController.addListener(_textChanged);
    _descriptionController.addListener(_textChanged);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _descriptionFocusNode.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_canSubmit) return;
    if (!_formKey.currentState!.validate()) return;

    // Combine date and time
    final deadlineWithTime = DateTime(
      _deadline.year,
      _deadline.month,
      _deadline.day,
      _deadlineTime.hour,
      _deadlineTime.minute,
    );

    final saved = await submitOnce(
      () => widget.onSaveWithType != null
          ? widget.onSaveWithType!(
              name: _nameController.text.trim(),
              deadline: deadlineWithTime,
              type:
                  context
                          .read<BoardsProvider>()
                          .workspace
                          .snapshot
                          .schemaVersion >=
                      2
                  ? TaskType.unassigned
                  : _type,
              priority: _priority,
              subjectId: _selectedSubjectId,
              description: _descriptionController.text.trim().isEmpty
                  ? null
                  : _descriptionController.text.trim(),
              typeId: _selectedTypeId,
              reminderMinutes: _reminderMinutes,
              isCompleted: _completed,
            )
          : widget.onSave(
              isCompleted: _completed,
              name: _nameController.text.trim(),
              deadline: deadlineWithTime,
              type: _type,
              priority: _priority,
              subjectId: _selectedSubjectId,
              description: _descriptionController.text.trim().isEmpty
                  ? null
                  : _descriptionController.text.trim(),
            ),
    );

    if (!mounted) return;
    if (saved) {
      widget.onCreated?.call();
      closeForm();
    }
  }

  @override
  Widget build(BuildContext context) {
    final touch = usesTouchControls(context);
    final compact = touch || MediaQuery.sizeOf(context).width < 600;
    final short = MediaQuery.sizeOf(context).height < 420;
    final boardsProvider = context.watch<BoardsProvider>();
    final typeOptions = boardsProvider.typesForBoard(
      widget.draft?.boardId ?? boardsProvider.currentBoardId,
    );
    final customized = boardsProvider.workspace.snapshot.schemaVersion >= 2;
    if (_selectedTypeId != null &&
        !typeOptions.any((type) => type.id == _selectedTypeId)) {
      _selectedTypeId = null;
    }
    final subjects = boardsProvider.subjectsForBoard(
      widget.draft?.boardId ?? boardsProvider.currentBoardId,
    );
    if (_selectedSubjectId != null &&
        !subjects.any((s) => s.id == _selectedSubjectId)) {
      _selectedSubjectId = null;
    }

    return TaskFormErrorNotice(
      error: submissionError,
      attempt: submissionAttempt,
      pending: _isLoading,
      onRetry: _canSubmit ? _submit : null,
      child: PendingForm(
        pending: _isLoading,
        child: Dialog(
          clipBehavior: Clip.antiAlias,
          insetPadding: EdgeInsets.symmetric(
            horizontal: compact ? 16 : 40,
            vertical: short ? 12 : 24,
          ),
          child: TaskFormKeyboard(
            descriptionFocus: _descriptionFocusNode,
            canSubmit: _canSubmit,
            onSubmit: _submit,
            child: SizedBox(
              key: const ValueKey('task-form-panel'),
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: SingleChildScrollView(
                      child: Padding(
                        key: _panelKey,
                        padding: EdgeInsets.fromLTRB(
                          compact ? 16 : 24,
                          compact ? 16 : 24,
                          compact ? 16 : 24,
                          8,
                        ),
                        child: Form(
                          key: _formKey,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Header
                              Row(
                                children: [
                                  Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      color: AppColors.primaryLight,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Icon(
                                      Icons.add_task_rounded,
                                      color: AppColors.primary,
                                    ),
                                  ),
                                  const SizedBox(width: AppTheme.spacingMedium),
                                  Expanded(
                                    child: Text(
                                      'New Task',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.headlineSmall,
                                    ),
                                  ),
                                  IconButton(
                                    onPressed: _isLoading ? null : closeForm,
                                    icon: const Icon(Icons.close_rounded),
                                    style: IconButton.styleFrom(
                                      foregroundColor: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: AppTheme.spacingLarge),

                              // Task name
                              LimitedTextField(
                                controller: _nameController,
                                validateOnBlur: true,
                                errorInLabel: true,
                                errorLabelBuilder: (error) =>
                                    _nameController.text.trim().isEmpty
                                    ? error
                                    : 'Max. ${WorkspaceLimits.name} characters.',
                                limit: WorkspaceLimits.name,
                                enabled: !_isLoading,
                                decoration: const InputDecoration(
                                  labelText: 'Task name',
                                  hintText: 'e.g., Math homework chapter 5',
                                ),
                                validator: WorkspaceLimits.nameError,
                                autofocus: true,
                                onSubmitted: (_) => _submit(),
                              ),
                              const SizedBox(height: AppTheme.spacingSmall),

                              // Description
                              ScrollbarTheme(
                                data: const ScrollbarThemeData(
                                  crossAxisMargin: -4,
                                ),
                                child: LimitedTextField(
                                  controller: _descriptionController,
                                  errorInLabel: true,
                                  errorLabelBuilder: (_) =>
                                      'Max. ${NumberFormat.decimalPattern('en').format(WorkspaceLimits.description)} characters.',
                                  limit: WorkspaceLimits.description,
                                  validator: WorkspaceLimits.descriptionError,
                                  enabled: !_isLoading,
                                  focusNode: _descriptionFocusNode,
                                  decoration: InputDecoration(
                                    suffixIcon: DescriptionExpandButton(
                                      onPressed: _isLoading
                                          ? null
                                          : () async {
                                              final submit =
                                                  await pickOnce<bool>(
                                                    () => expandDescription(
                                                      context,
                                                      _descriptionController,
                                                      taskName:
                                                          _nameController.text,
                                                      panelKey: _panelKey,
                                                      footerKey: _footerKey,
                                                      canSubmit: () =>
                                                          _canSubmit,
                                                    ),
                                                  );
                                              if (submit == true && mounted) {
                                                _submit();
                                              }
                                            },
                                    ),
                                    labelText: 'Description (optional)',
                                    hintText: 'Add details about this task...',
                                  ),
                                  maxLines: compact ? 2 : 3,
                                  minLines: 2,
                                ),
                              ),

                              const SizedBox(height: AppTheme.spacingSmall),
                              TaskFormCompletion(
                                completed: _completed,
                                enabled: !_isLoading,
                                onChanged: _isLoading
                                    ? null
                                    : (value) =>
                                          setState(() => _completed = value),
                              ),
                              const SizedBox(height: AppTheme.spacingSmall),

                              // Subject dropdown
                              _buildSubjectDropdown(subjects),
                              SizedBox(
                                height: compact
                                    ? AppTheme.spacingSmall
                                    : AppTheme.spacingMedium,
                              ),

                              // Type dropdown
                              _buildTypeDropdown(typeOptions, customized),
                              SizedBox(
                                height: compact
                                    ? AppTheme.spacingSmall
                                    : AppTheme.spacingMedium,
                              ),

                              // Keep date and time together without changing picker behavior.
                              _buildDateTimeFields(context),
                              SizedBox(
                                height: compact
                                    ? AppTheme.spacingSmall
                                    : AppTheme.spacingMedium,
                              ),

                              // Priority selector
                              ReminderSelector(
                                value: _reminderMinutes,
                                defaultMinutes:
                                    boardsProvider
                                        .workspace
                                        .snapshot
                                        .notificationPreferences
                                        ?.advanceMinutes ??
                                    1440,
                                onChanged: _isLoading
                                    ? null
                                    : (value) => setState(
                                        () => _reminderMinutes = value,
                                      ),
                              ),
                              SizedBox(
                                height: compact
                                    ? AppTheme.spacingSmall
                                    : AppTheme.spacingMedium,
                              ),
                              _buildPrioritySelector(),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  FormFooter(
                    key: _footerKey,
                    child: FormActions(
                      children: [
                        TextButton(
                          onPressed: _isLoading ? null : closeForm,
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.red.shade700,
                          ),
                          child: const Text('Cancel'),
                        ),
                        ElevatedButton(
                          onPressed: _canSubmit ? _submit : null,
                          child: isSubmitting
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation(
                                      Colors.white,
                                    ),
                                  ),
                                )
                              : const Text('Create task'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSubjectDropdown(List<Subject> subjects) => SubjectDropdown(
    subjects: subjects,
    value: _selectedSubjectId,
    onChanged: (value) => setState(() => _selectedSubjectId = value),
  );

  Widget _buildDateTimeFields(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      if (constraints.maxWidth < 300 * scale) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildDeadlinePicker(context),
            const SizedBox(height: AppTheme.spacingSmall),
            _buildTimePicker(context, fullWidth: true),
          ],
        );
      }
      return Row(
        children: [
          Expanded(child: _buildDeadlinePicker(context)),
          const SizedBox(width: AppTheme.spacingSmall),
          _buildTimePicker(context),
        ],
      );
    },
  );

  Widget _buildDeadlinePicker(BuildContext context) {
    return InkWell(
      onTap: () async {
        final range = TaskDateRange(_deadline);
        final date = await pickOnce(
          () => showTaskDatePicker(
            context: context,
            initialDate: range.initial,
            initialEntryMode:
                MediaQuery.sizeOf(context).width < 400 &&
                    !usesTouchControls(context)
                ? DatePickerEntryMode.inputOnly
                : DatePickerEntryMode.calendar,
            firstDate: range.first,
            lastDate: range.last,
            locale: const Locale('en', 'GB'), // Week starts on Monday
            builder: (context, child) {
              return Theme(
                data: Theme.of(context).copyWith(
                  timePickerTheme: TimePickerThemeData(
                    cancelButtonStyle: TextButton.styleFrom(
                      foregroundColor: Colors.red.shade700,
                    ),
                  ),
                  colorScheme: const ColorScheme.light(
                    primary: AppColors.primary,
                    onPrimary: Colors.white,
                    surface: AppColors.surface,
                    onSurface: AppColors.textPrimary,
                  ),
                ),
                child: MediaQuery.sizeOf(context).height < 520
                    ? SingleChildScrollView(child: child!)
                    : child!,
              );
            },
          ),
        );
        if (date != null && mounted) {
          setState(() => _deadline = date);
        }
      },
      borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: MediaQuery.sizeOf(context).width < 600
              ? 12
              : AppTheme.spacingMedium,
          vertical: AppTheme.spacingMedium,
        ),
        decoration: BoxDecoration(
          color: AppColors.surfaceVariant,
          borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.calendar_today_rounded,
              color: AppColors.textSecondary,
              size: 20,
            ),
            SizedBox(
              width: MediaQuery.sizeOf(context).width < 600
                  ? 8
                  : AppTheme.spacingMedium,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Deadline',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    DateFormat(
                      MediaQuery.sizeOf(context).width < 600
                          ? 'd MMM y'
                          : 'EEE, MMM d, y',
                    ).format(_deadline),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
            const DisclosureIcon(right: true),
          ],
        ),
      ),
    );
  }

  Widget _buildTimePicker(BuildContext context, {bool fullWidth = false}) {
    return InkWell(
      onTap: () async {
        final time = await pickOnce(
          () => showTaskTimePicker(
            context: context,
            initialTime: _deadlineTime,
            builder: (context, child) {
              return Theme(
                data: Theme.of(context).copyWith(
                  timePickerTheme: TimePickerThemeData(
                    cancelButtonStyle: TextButton.styleFrom(
                      foregroundColor: Colors.red.shade700,
                    ),
                  ),
                  colorScheme: const ColorScheme.light(
                    primary: AppColors.primary,
                    onPrimary: Colors.white,
                    surface: AppColors.surface,
                    onSurface: AppColors.textPrimary,
                  ),
                ),
                child: MediaQuery.sizeOf(context).height < 520
                    ? SingleChildScrollView(child: child!)
                    : child!,
              );
            },
          ),
        );
        if (time != null && mounted) {
          setState(() => _deadlineTime = time);
        }
      },
      borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: MediaQuery.sizeOf(context).width < 600
              ? 12
              : AppTheme.spacingMedium,
          vertical: AppTheme.spacingMedium,
        ),
        decoration: BoxDecoration(
          color: AppColors.surfaceVariant,
          borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.access_time_rounded,
              color: AppColors.textSecondary,
              size: 20,
            ),
            SizedBox(
              width: MediaQuery.sizeOf(context).width < 600
                  ? 8
                  : AppTheme.spacingMedium,
            ),
            Flexible(
              fit: fullWidth ? FlexFit.tight : FlexFit.loose,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Time', style: Theme.of(context).textTheme.labelMedium),
                  const SizedBox(height: 2),
                  Text(
                    _deadlineTime.format(context),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppTheme.spacingSmall),
            const DisclosureIcon(right: true),
          ],
        ),
      ),
    );
  }

  Widget _buildTypeDropdown(List<BoardTaskType> types, bool customized) {
    if (customized) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingMedium),
        decoration: BoxDecoration(
          color: AppColors.surfaceVariant,
          borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
            value: _selectedTypeId ?? '',
            isExpanded: true,
            icon: const DisclosureIcon(),
            items: [
              const DropdownMenuItem(value: '', child: Text('No type')),
              for (final type in types)
                DropdownMenuItem(
                  value: type.id,
                  child: Row(
                    children: [
                      Icon(
                        boardIcons[type.icon] ?? Icons.label_rounded,
                        size: 20,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(width: AppTheme.spacingSmall),
                      Expanded(
                        child: Text(type.name, overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ),
                ),
            ],
            onChanged: (value) => setState(() {
              _selectedTypeId = value == null || value.isEmpty ? null : value;
              _type = TaskType.unassigned;
            }),
          ),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingMedium),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<TaskType>(
          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
          value: _type,
          isExpanded: true,
          icon: const DisclosureIcon(),
          items: TaskType.values.map((type) {
            return DropdownMenuItem<TaskType>(
              value: type,
              child: Row(
                children: [
                  Icon(type.icon, size: 20, color: AppColors.textSecondary),
                  const SizedBox(width: AppTheme.spacingSmall),
                  Text(type.label),
                ],
              ),
            );
          }).toList(),
          onChanged: (value) {
            if (value != null) {
              setState(() => _type = value);
            }
          },
        ),
      ),
    );
  }

  Widget _buildPrioritySelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Priority', style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: AppTheme.spacingSmall),
        Row(
          children: TaskPriority.values.map((priority) {
            final isSelected = _priority == priority;
            String text = '';
            // Use gray colors for selected state but slightly darker/distinct
            // Actually user wants gray exclamation marks.
            // Let's use subtle backgrounds for selection to keep it clean.

            switch (priority) {
              case TaskPriority.low:
                text = '!';
                break;
              case TaskPriority.medium:
                text = '!!';
                break;
              case TaskPriority.high:
                text = '!!!';
                break;
            }

            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                  right: priority != TaskPriority.high
                      ? AppTheme.spacingSmall
                      : 0,
                ),
                child: InkWell(
                  onTap: () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    setState(() => _priority = priority);
                  },
                  borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                  child: AnimatedContainer(
                    duration: AppMotion.duration(context, AppMotion.fast),
                    padding: EdgeInsets.symmetric(
                      vertical: MediaQuery.sizeOf(context).width < 600
                          ? AppTheme.spacingSmall
                          : AppTheme.spacingMedium,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? AppColors.textSecondary.withValues(alpha: 0.1)
                          : AppColors.surfaceVariant,
                      borderRadius: BorderRadius.circular(
                        AppTheme.radiusMedium,
                      ),
                      border: Border.all(
                        color: isSelected
                            ? AppColors.textSecondary
                            : AppColors.divider,
                        width: isSelected ? 2 : 1,
                      ),
                    ),
                    child: Column(
                      children: [
                        Text(
                          text,
                          style: TextStyle(
                            color: isSelected
                                ? AppColors.textPrimary
                                : AppColors.textSecondary,
                            fontWeight: FontWeight.w900,
                            fontSize: 14,
                            letterSpacing: 1,
                          ),
                        ),
                        const SizedBox(height: AppTheme.spacingXSmall),
                        Text(
                          priority.label,
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                color: isSelected
                                    ? AppColors.textPrimary
                                    : AppColors.textSecondary,
                                fontWeight: isSelected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }
}
