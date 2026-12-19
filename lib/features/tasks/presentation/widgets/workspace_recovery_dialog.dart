import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../../core/data/workspace_controller.dart';
import '../../../../core/data/workspace_delta.dart';
import '../../../../core/data/workspace_intent.dart';
import '../../../../core/widgets/limited_text_field.dart';
import '../../../../core/widgets/pending_action.dart';
import '../../../../core/widgets/form_section_title.dart';
import '../../../../core/constants/app_constants.dart';
import 'form_dialog.dart';
import 'task_priority_selector.dart';
import 'task_completion.dart';
import 'task_form_error_notice.dart';
import '../../../../core/data/workspace_limits.dart';

/// Reviews a whole dependency group against the cloud copy. Ordinary workspace
/// editors remain usable; this view makes overriding a remote conflict explicit.
class WorkspaceRecoveryDialog extends StatefulWidget {
  final String owner;
  final String operationId;
  const WorkspaceRecoveryDialog({
    super.key,
    required this.owner,
    required this.operationId,
  });
  @override
  State<WorkspaceRecoveryDialog> createState() =>
      _WorkspaceRecoveryDialogState();
}

class _WorkspaceRecoveryDialogState extends State<WorkspaceRecoveryDialog>
    with PendingActionState<WorkspaceRecoveryDialog> {
  final _edits = <String, Map<String, dynamic>>{};
  final _form = GlobalKey<FormState>();
  final _fields = <String, TextEditingController>{};
  bool _restore = false;
  late final _workspace = context.read<WorkspaceController>();
  late final _queue = _workspace.outbox!;
  late final _group = _queue.recoveryGroup(widget.operationId);
  late final _cloud = WorkspaceIntent.rows(_queue.confirmed);
  late final _latest = WorkspaceIntent.rows(_queue.projected);
  late final _rows = <String, WorkspaceDeltaItem>{
    for (final operation in _group)
      for (final item in operation.delta.items) item.key: item,
  };

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    if (_workspace.ownerId != widget.owner ||
        !identical(_workspace.outbox, _queue)) {
      return;
    }
    final accepted = await submitOnce(
      () => _queue.resolveFailure(
        widget.operationId,
        restoreMissing: _restore,
        edits: _edits,
      ),
    );
    if (!mounted) return;
    if (accepted) {
      closeForm();
    } else {
      setState(
        () => submissionError =
            'These changes cannot be applied yet. Check their names and required boards, subjects and task types. Your saved copy is kept.',
      );
    }
  }

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Widget _row(WorkspaceDeltaItem item) {
    final row = item.after == null
        ? item.before!
        : _latest[item.key] ?? item.after!;
    final kind = switch (item.kind) {
      'boards' => 'Board',
      'subjects' => 'Subject',
      'boardTypes' => 'Task type',
      'tasks' => 'Task',
      'weeklyItems' => 'Planned item',
      'weeklyPlacements' => 'Planned day',
      'typeLists' => 'Default list',
      _ => 'Preferences',
    };
    final fields = <Widget>[
      FormSectionTitle(
        '$kind${row['name'] is String ? ': ${row['name']}' : ''}',
      ),
      const SizedBox(height: 8),
    ];
    final remote = _cloud[item.key];
    final differences = <String>[];
    if (remote != null && item.after != null) {
      for (final field in item.fields) {
        if (field == '*' || field == 'id') continue;
        if (!WorkspaceDelta.equal(remote[field], row[field])) {
          final label = switch (field) {
            'isCompleted' => 'Completed',
            'priorityIndex' => 'Priority',
            'textColor' => 'Text color',
            _ => field[0].toUpperCase() + field.substring(1),
          };
          final value = remote[field]?.toString() ?? 'None';
          differences.add(
            '$label: ${value.length > 300 ? '${value.substring(0, 300)}…' : value}',
          );
        }
      }
    }
    if (differences.isNotEmpty) {
      fields.add(
        Text(
          'Cloud copy\n${differences.join('\n')}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
      fields.add(const SizedBox(height: 8));
    } else if (remote == null && item.before != null) {
      fields.add(const Text('This item is missing from the cloud copy.'));
      fields.add(const SizedBox(height: 8));
    }
    if (item.after == null) {
      fields.add(
        const Text(
          'Remove this saved item. Other items added since then will be preserved.',
        ),
      );
    } else {
      for (final field in ['name', 'description']) {
        if (!row.containsKey(field)) continue;
        final controller = _fields.putIfAbsent(
          '${item.key}:$field',
          () =>
              TextEditingController(text: row[field] as String? ?? '')
                ..addListener(() {
                  final text = _fields['${item.key}:$field']!.text;
                  _edits.putIfAbsent(item.key, () => {})[field] =
                      text.isEmpty && field == 'description' ? null : text;
                }),
        );
        fields.add(
          LimitedTextField(
            controller: controller,
            decoration: InputDecoration(
              labelText: field == 'name' ? 'Name' : 'Description',
            ),
            limit: field == 'description'
                ? WorkspaceLimits.description
                : [
                    'boards',
                    'subjects',
                    'boardTypes',
                    'typeLists',
                  ].contains(item.kind)
                ? WorkspaceLimits.categoryName
                : WorkspaceLimits.name,
            validator: field == 'description'
                ? WorkspaceLimits.descriptionError
                : [
                    'boards',
                    'subjects',
                    'boardTypes',
                    'typeLists',
                  ].contains(item.kind)
                ? (value) => WorkspaceLimits.namedItemError(
                    value,
                    originalName: remote?['name'] as String?,
                    kind: kind.toLowerCase(),
                    otherNames: _latest.entries
                        .where(
                          (e) =>
                              e.key != item.key &&
                              e.key.startsWith('${item.kind}:') &&
                              (item.kind == 'boards' ||
                                  e.value['boardId'] == row['boardId']),
                        )
                        .map((e) => e.value['name'] as String),
                  )
                : WorkspaceLimits.nameError,
            maxLines: field == 'name' ? 1 : 3,
          ),
        );
        fields.add(const SizedBox(height: 8));
      }
      if (row.containsKey('priorityIndex') &&
          (item.kind == 'tasks' ||
              item.kind == 'weeklyItems' && row['taskId'] == null)) {
        fields.add(
          TaskPrioritySelector(
            value:
                (_edits[item.key]?.containsKey('priorityIndex') == true
                        ? _edits[item.key]!['priorityIndex']
                        : row['priorityIndex']) ==
                    null
                ? null
                : TaskPriority.values[(_edits[item.key]?.containsKey(
                                'priorityIndex',
                              ) ==
                              true
                          ? _edits[item.key]!['priorityIndex']
                          : row['priorityIndex'])
                      as int],
            onClear: item.kind == 'weeklyItems' && row['taskId'] == null
                ? () => setState(
                    () => _edits.putIfAbsent(
                      item.key,
                      () => {},
                    )['priorityIndex'] = null,
                  )
                : null,
            onChanged: (value) => setState(
              () => _edits.putIfAbsent(item.key, () => {})['priorityIndex'] =
                  value.index,
            ),
          ),
        );
      }
      if (row['isCompleted'] is bool && item.kind != 'weeklyItems') {
        fields.add(
          TaskFormCompletion(
            completed:
                (_edits[item.key]?['isCompleted'] ?? row['isCompleted'])
                    as bool,
            onChanged: (value) => setState(
              () =>
                  _edits.putIfAbsent(item.key, () => {})['isCompleted'] = value,
            ),
          ),
        );
      }
      if (row['date'] is String) fields.add(Text('Planned for ${row['date']}'));
      if (item.kind.endsWith('Preferences') || item.kind == 'typeLists') {
        fields.add(
          const Text(
            'Use the latest choices saved in the workspace. You can keep editing them there.',
          ),
        );
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: fields,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => TaskFormErrorNotice(
    error: submissionError,
    attempt: submissionAttempt,
    pending: actionBlocked,
    onRetry: _save,
    child: PendingForm(
      pending: actionBlocked,
      child: FormDialog(
        icon: Icons.restore_rounded,
        title: const Text('Review saved changes'),
        content: Form(
          key: _form,
          child: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _group.first.failure ?? 'A required action needs attention.',
                ),
                const SizedBox(height: 12),
                const Text(
                  'Using your saved changes replaces conflicting cloud values for these changes. Other fields and unrelated items are kept.',
                ),
                const SizedBox(height: 16),
                if (_rows.length <= 8)
                  for (final item in _rows.values) _row(item)
                else
                  SizedBox(
                    height: MediaQuery.sizeOf(context).height * .45,
                    child: ListView.builder(
                      itemCount: _rows.length,
                      itemBuilder: (_, index) =>
                          _row(_rows.values.elementAt(index)),
                    ),
                  ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Restore missing items from my saved copy'),
                  subtitle: const Text(
                    'Only enable this to restore required items that were removed on another device.',
                  ),
                  value: _restore,
                  onChanged: (value) =>
                      setState(() => _restore = value ?? false),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: actionBlocked ? null : closeForm,
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: actionBlocked ? null : _save,
            child: const Text('Use saved changes'),
          ),
        ],
      ),
    ),
  );
}
