import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/data/workspace_controller.dart';
import '../../../core/theme/app_motion.dart';
import '../../tasks/data/models/task.dart';
import '../../tasks/presentation/widgets/action_confirmation_dialog.dart';
import '../../tasks/presentation/widgets/add_task_dialog.dart';
import '../../tasks/presentation/widgets/edit_task_dialog.dart';
import '../../tasks/presentation/widgets/form_dialog.dart';
import '../data/weekly_actions.dart';
import 'weekly_dialogs.dart';

enum WeeklyDropAction {
  complete,
  duplicate,
  board,
  remove;

  String label(bool linked, {bool completed = false}) => switch (this) {
    complete => completed ? 'Mark as incomplete' : 'Mark as completed',
    remove => 'Delete',
    duplicate => 'Copy',
    board => linked ? 'Edit task' : 'Add to board',
  };

  IconData icon(bool linked, {bool completed = false}) => switch (this) {
    complete => completed ? Icons.undo_rounded : Icons.check_rounded,
    remove => Icons.delete_outline_rounded,
    duplicate => Icons.content_copy_rounded,
    board => linked ? Icons.edit_outlined : Icons.dashboard_outlined,
  };
}

Future<bool?> chooseWeeklyDuplicate(
  BuildContext context,
) => showMotionDialog<bool>(
  context: context,
  builder: (context) => FormDialog(
    title: const Text('Copy item'),
    compactFooter: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          minVerticalPadding: 4,
          leading: const Icon(Icons.link_rounded),
          title: const Text('Copy with link'),
          subtitle: const Text(
            'Share content and color. Complete and plan each appearance separately.',
          ),
          onTap: () => Navigator.pop(context, true),
        ),
        ListTile(
          minVerticalPadding: 4,
          leading: const Icon(Icons.content_copy_rounded),
          title: const Text('Copy without link'),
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
);

/// Opens the existing task workflows from the canonical dropped appearance.
Future<void> performWeeklyDropAction(
  BuildContext context,
  String placementId,
  WeeklyDropAction action, {
  required ValueChanged<Future<bool>> onWrite,
}) async {
  final actions = WeeklyActions(context.read<WorkspaceController>());
  final original = actions.data.clone();
  final placement = original.weeklyPlacements
      .where((p) => p.id == placementId)
      .firstOrNull;
  if (placement == null ||
      actions.itemLocked(placement.itemId) ||
      actions.dayLocked(placement.date)) {
    return;
  }
  final stored = original.weeklyItems
      .where((i) => i.id == placement.itemId)
      .firstOrNull;
  if (stored == null) return;
  final item = WeeklyData.resolve(original, stored);
  switch (action) {
    case WeeklyDropAction.complete:
      onWrite(actions.toggleCompletion(placementId));
    case WeeklyDropAction.remove:
      await showMotionDialog<void>(
        context: context,
        builder: (_) => ActionConfirmationDialog(
          title: 'Remove from plan?',
          message:
              'Remove this appearance? Other planned appearances and its board task will be kept.',
          actionLabel: 'Delete',
          pendingLabel: 'Deleting…',
          destructive: true,
          onConfirm: () => actions.remove(placementId),
        ),
      );
    case WeeklyDropAction.duplicate:
      final linked = await chooseWeeklyDuplicate(context);
      if (linked != null && context.mounted && actions.active) {
        onWrite(actions.duplicate(placementId, linked));
      }
    case WeeklyDropAction.board:
      final source = original.tasks
          .where((t) => t.id == item.taskId)
          .firstOrNull;
      if (source != null) {
        await showMotionDialog<void>(
          context: context,
          builder: (_) => EditTaskDialog(
            task: source,
            onSave: (updated) => actions.saveTask(
              original,
              updated,
              item.id,
              item.textColor,
              placementId: placementId,
              date: placement.date,
            ),
          ),
        );
        return;
      }
      final boardId = await chooseWeeklyBoard(
        context,
        appearances: original.weeklyPlacements
            .where((p) => p.itemId == item.id)
            .length,
      );
      if (boardId == null || !context.mounted || !actions.active) return;
      final draft = Task.create(
        id: const Uuid().v4(),
        name: item.name,
        description: item.description,
        boardId: boardId,
        deadline: DateTime.now().add(const Duration(days: 1)),
        type: TaskType.unassigned,
        priority: TaskPriority.values[item.priorityIndex],
      );
      await showMotionDialog<void>(
        context: context,
        builder: (_) => AddTaskDialog(
          draft: draft,
          onSave:
              ({
                required name,
                required deadline,
                required type,
                required priority,
                isCompleted = false,
                subjectId,
                description,
              }) => actions.convert(
                original,
                item,
                draft.copyWith(
                  name: name,
                  deadline: deadline,
                  type: type,
                  priority: priority,
                  isCompleted: isCompleted,
                  subjectId: subjectId,
                  description: description,
                ),
                placementId: placementId,
                date: placement.date,
                isCompleted: isCompleted,
              ),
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
              }) => actions.convert(
                original,
                item,
                draft.copyWith(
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
                placementId: placementId,
                date: placement.date,
                isCompleted: isCompleted,
              ),
        ),
      );
  }
}
