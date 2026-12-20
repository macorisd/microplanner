import '../../../../core/widgets/form_actions.dart';
import 'form_dialog.dart';
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../../core/data/workspace_controller.dart';
import '../../../../core/data/workspace_delta.dart';
import '../../../../core/data/workspace_operation.dart';
import '../../../../core/data/workspace_snapshot.dart';
import '../../../../core/data/workspace_intent.dart';
import '../../data/models/task.dart';
import 'add_task_dialog.dart';
import 'edit_task_dialog.dart';
import 'new_board_dialog.dart';
import 'subject_dialog.dart';
import 'workspace_recovery_dialog.dart';

/// The journal is the source of truth, so independent failures remain visible
/// until the user reviews or explicitly discards each one.
class FailedActionsDialog extends StatelessWidget {
  final String owner;
  const FailedActionsDialog({super.key, required this.owner});

  void _reviewWeekly(BuildContext context, WorkspaceOperation operation) {
    final content = operation.delta.items.where(
      (item) => item.kind == 'weeklyItems' || item.kind == 'tasks',
    );
    final details = <String>[];
    for (final item in content) {
      final row = item.after ?? item.before;
      if (row == null) continue;
      if (row['name'] is String) details.add(row['name'] as String);
      if (row['description'] case final String description) {
        details.add(description);
      }
      if (row['priorityIndex'] case final int priority) {
        details.add(
          'Priority: ${['Low', 'Medium', 'High'][priority.clamp(0, 2)]}',
        );
      }
      if (row['isCompleted'] case final bool completed) {
        details.add(completed ? 'Completed' : 'Not completed');
      }
    }
    final dates = <String>{};
    for (final item in operation.delta.items.where(
      (item) => item.kind == 'weeklyPlacements',
    )) {
      if (item.before?['date'] case final String date) dates.add(date);
      if (item.after?['date'] case final String date) dates.add(date);
    }
    if (dates.isNotEmpty) {
      details.add('Planned dates: ${(dates.toList()..sort()).join(', ')}');
    }
    final text = details.isEmpty
        ? 'Your weekly planner preferences have been kept in this saved action.'
        : details.join('\n\n');
    showDialog<void>(
      context: context,
      builder: (context) => FormDialog(
        icon: Icons.event_note_rounded,
        title: const Text('Review saved weekly action'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              operation.failure ?? 'Review your saved details before retrying.',
            ),
            const SizedBox(height: 16),
            SelectableText(text),
            const SizedBox(height: 16),
            const Text(
              'Your draft is kept until you discard it. Retry is available when it can be applied safely to your current plan.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: text)),
            child: const Text('Copy details'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Task? _draft(WorkspaceOperation operation) {
    if (operation.delta.items.length != 1) return null;
    final items = operation.delta.items
        .where((item) => item.kind == 'tasks' && item.after != null)
        .toList();
    if (items.length != 1) return null;
    final item = items.single;
    if (item.before != null &&
        ![
          'name',
          'description',
          'deadline',
          'typeIndex',
          'typeId',
          'priorityIndex',
          'subjectId',
        ].any((key) => item.before![key] != item.after![key])) {
      return null;
    }
    try {
      return WorkspaceSnapshot.fromJson({
        'boards': [],
        'subjects': [],
        'tasks': [items.single.after],
      }, upgradeLegacy: false).tasks.single;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? _row(
    WorkspaceSnapshot snapshot,
    String kind,
    String id,
  ) {
    final rows = snapshot.data[kind] as List;
    return rows
        .cast<Map<String, dynamic>>()
        .where((row) => row['id'] == id)
        .firstOrNull;
  }

  void _editDraft(
    BuildContext context,
    WorkspaceController workspace,
    WorkspaceOperation operation,
  ) {
    final queue = workspace.outbox;
    final draft = _draft(operation);
    if (queue == null || draft == null || workspace.ownerId != owner) return;
    final current = queue.projected.tasks
        .where((item) => item.id == draft.id)
        .firstOrNull;
    if (current == null) return;
    final reviewedDraft = current;
    final original = operation.delta.items.firstWhere(
      (item) => item.kind == 'tasks' && item.id == draft.id,
    );
    Future<bool> save(Task updated) {
      if (workspace.ownerId != owner ||
          !workspace.canWrite ||
          !identical(workspace.outbox, queue)) {
        return Future.value(false);
      }
      final row =
          (WorkspaceSnapshot(schemaVersion: 5, tasks: [updated]).data['tasks']
                      as List)
                  .single
              as Map<String, dynamic>;
      return queue.resolveFailure(
        operation.id,
        edits: {'tasks:${draft.id}': row},
      );
    }

    showDialog<void>(
      context: context,
      builder: (_) => original.before == null
          ? AddTaskDialog(
              draft: reviewedDraft,
              onSaveWithType:
                  ({
                    required name,
                    required deadline,
                    required type,
                    required priority,
                    isCompleted = false,
                    subjectId,
                    description,
                    typeId,
                    reminderMinutes,
                  }) => save(
                    reviewedDraft.copyWith(
                      name: name,
                      deadline: deadline,
                      type: type,
                      priority: priority,
                      isCompleted: isCompleted,
                      subjectId: subjectId,
                      description: description,
                      typeId: typeId,
                      reminderMinutes: reminderMinutes,
                    ),
                  ),
              onSave:
                  ({
                    required name,
                    required deadline,
                    required type,
                    required priority,
                    isCompleted = false,
                    subjectId,
                    description,
                  }) => save(
                    reviewedDraft.copyWith(
                      name: name,
                      deadline: deadline,
                      type: type,
                      priority: priority,
                      isCompleted: isCompleted,
                      subjectId: subjectId,
                      description: description,
                    ),
                  ),
            )
          : EditTaskDialog(task: current, draft: reviewedDraft, onSave: save),
    );
  }

  void _editNamedDraft(
    BuildContext context,
    WorkspaceController workspace,
    WorkspaceOperation operation,
    WorkspaceDeltaItem item,
  ) {
    final queue = workspace.outbox;
    if (queue == null || item.after == null || workspace.ownerId != owner) {
      return;
    }
    final current = _row(queue.projected, item.kind, item.id);
    if (current == null) return;
    final draft = current;
    Future<bool> save(String? name, [int? color]) {
      if (!workspace.canWrite ||
          workspace.ownerId != owner ||
          !identical(queue, workspace.outbox)) {
        return Future.value(false);
      }
      return queue.resolveFailure(
        operation.id,
        edits: {
          item.key: {'name': name, if (color != null) 'color': color},
        },
      );
    }

    showDialog<void>(
      context: context,
      builder: (_) => item.kind == 'boards'
          ? NewBoardDialog(
              creating: item.before == null,
              originalBoardId: item.id,
              initialName: draft['name'] as String,
              onSave: (name) => save(name ?? draft['name'] as String),
            )
          : SubjectDialog(
              creating: item.before == null,
              otherNames: queue.projected.subjects
                  .where(
                    (subject) =>
                        subject.boardId == draft['boardId'] &&
                        subject.id != item.id,
                  )
                  .map((subject) => subject.name),
              title: 'Review Subject',
              initialName: draft['name'] as String,
              initialColor: draft['color'] as int,
              allowUnchanged: true,
              onSave: (name, color) => save(name, color),
            ),
    );
  }

  Future<void> _discard(
    BuildContext context,
    WorkspaceController workspace,
    WorkspaceOperation operation,
  ) async {
    final dependentCount =
        (workspace.outbox?.recoveryGroup(operation.id).length ?? 1) - 1;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => FormDialog(
        icon: Icons.delete_outline_rounded,
        title: const Text('Discard saved draft?'),
        content: Text(
          'This removes the saved action and its draft from this device.${dependentCount > 0 ? ' $dependentCount dependent ${dependentCount == 1 ? 'action will' : 'actions will'} stay saved for review and will not be sent automatically.' : ''}',
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (confirmed == true && workspace.ownerId == owner) {
      await workspace.outbox?.discardFailure(operation.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final workspace = context.watch<WorkspaceController>();
    final queue = workspace.ownerId == owner ? workspace.outbox : null;
    final failed =
        queue?.operations.where((item) => item.failure != null).toList() ?? [];
    return FormDialog(
      icon: Icons.error_outline_rounded,
      title: const Text('Actions needing attention'),
      content: SizedBox(
        width: 520,
        child: failed.isEmpty
            ? const Text('No actions need attention.')
            : SizedBox(
                height: failed.length > 4
                    ? MediaQuery.sizeOf(context).height * .5
                    : null,
                child: ListView.separated(
                  shrinkWrap: failed.length <= 4,
                  itemCount: failed.length,
                  separatorBuilder: (_, _) => const Divider(),
                  itemBuilder: (context, index) {
                    final operation = failed[index];
                    final taskBusy = operation.uncertain;
                    final item = operation.delta.items.firstOrNull;
                    final latestRow = item == null || queue == null
                        ? null
                        : WorkspaceIntent.rows(queue.projected)[item.key];
                    final name =
                        (latestRow?['name'] ??
                                item?.after?['name'] ??
                                item?.before?['name'])
                            as String?;
                    final draft = _draft(operation);
                    final namedItem =
                        operation.delta.items.length == 1 &&
                            item?.after != null &&
                            (item?.kind == 'boards' || item?.kind == 'subjects')
                        ? item
                        : null;
                    final namedCurrent = namedItem == null
                        ? null
                        : _row(queue!.projected, namedItem.kind, namedItem.id);
                    final editableName =
                        namedItem != null && namedCurrent != null;
                    final current = draft == null
                        ? null
                        : queue!.projected.tasks
                              .where((task) => task.id == draft.id)
                              .firstOrNull;
                    final editable = draft != null && current != null;
                    final canRetry =
                        workspace.canWrite &&
                        !taskBusy &&
                        operation.failure != null;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name ??
                              (operation.sourceId != null
                                  ? 'Import local data'
                                  : 'Workspace action'),
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        Text(
                          operation.failure ??
                              'Waiting for a required saved action to be resolved.',
                        ),
                        if (draft != null && (!editable || !workspace.canWrite))
                          SelectableText(
                            'Saved draft: ${draft.name}\n${draft.description ?? ''}',
                          ),
                        FormActions(
                          alignment: MainAxisAlignment.start,
                          children: [
                            TextButton(
                              onPressed:
                                  workspace.canWrite &&
                                      !taskBusy &&
                                      operation.failure != null
                                  ? () => showDialog<void>(
                                      context: context,
                                      builder: (_) => WorkspaceRecoveryDialog(
                                        owner: owner,
                                        operationId: operation.id,
                                      ),
                                    )
                                  : null,
                              child: const Text('Resolve group'),
                            ),
                            if (operation.delta.items.any(
                              (item) => item.kind.startsWith('weekly'),
                            ))
                              TextButton(
                                onPressed: () =>
                                    _reviewWeekly(context, operation),
                                child: const Text('Review draft'),
                              ),
                            if (editable)
                              TextButton(
                                onPressed: workspace.canWrite && !taskBusy
                                    ? () => _editDraft(
                                        context,
                                        workspace,
                                        operation,
                                      )
                                    : null,
                                child: const Text('Review draft'),
                              ),
                            if (editableName)
                              TextButton(
                                onPressed: workspace.canWrite
                                    ? () => _editNamedDraft(
                                        context,
                                        workspace,
                                        operation,
                                        namedItem,
                                      )
                                    : null,
                                child: const Text('Review draft'),
                              ),
                            TextButton(
                              onPressed: canRetry
                                  ? () {
                                      unawaited(queue!.retry(operation.id));
                                    }
                                  : null,
                              child: const Text('Retry'),
                            ),
                            TextButton(
                              onPressed: () =>
                                  _discard(context, workspace, operation),
                              child: const Text('Discard'),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
      ),
      actions: [
        if (queue?.storageError != null)
          TextButton(
            onPressed: workspace.repairStorage,
            child: const Text('Retry local storage'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
