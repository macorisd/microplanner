import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../core/data/workspace_controller.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/disclosure_icon.dart';
import '../../../core/widgets/pending_action.dart';
import '../../tasks/presentation/widgets/save_status.dart';
import '../data/weekly_actions.dart';
import '../data/weekly_plan.dart';

class WeeklySettingsPage extends StatefulWidget {
  const WeeklySettingsPage({super.key});
  @override
  State<WeeklySettingsPage> createState() => _WeeklySettingsPageState();
}

class _WeeklySettingsPageState extends State<WeeklySettingsPage>
    with PendingActionState<WeeklySettingsPage> {
  Future<void> _change(WeeklyPreferences next) async {
    await submitOnce(
      () =>
          WeeklyActions(context.read<WorkspaceController>()).preferences(next),
      lockAfterSuccess: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final workspace = context.watch<WorkspaceController>();
    final preferences =
        (workspace.outbox?.projected ?? workspace.snapshot).weeklyPreferences;
    final pending =
        workspace.outbox?.operations.any(
          (operation) =>
              operation.failure == null &&
              operation.delta.items.any(
                (item) => item.kind == 'weeklyPreferences',
              ),
        ) ??
        workspace.isSaving;
    final enabled = workspace.canWrite && !actionBlocked && !pending;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Make the week fit the way you plan.',
          style: TextStyle(color: AppColors.textSecondary),
        ),
        const SizedBox(height: 16),
        _selector<int>(
          'Week starts on',
          preferences.firstWeekday,
          [
            for (var day = 1; day <= 7; day++)
              DropdownMenuItem(
                value: day,
                child: Text(
                  DateFormat.EEEE().format(DateTime(2026, 12, 7 + day - 1)),
                ),
              ),
          ],
          enabled
              ? (value) => _change(preferences.copyWith(firstWeekday: value))
              : null,
        ),
        const SizedBox(height: 12),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Show completed items'),
          subtitle: const Text(
            'Hidden items keep their planned day and order.',
          ),
          value: preferences.showCompleted,
          onChanged: enabled
              ? (value) => _change(preferences.copyWith(showCompleted: value))
              : null,
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Complete linked plan items'),
          subtitle: const Text(
            'When a board task is marked as completed, also complete its linked items in the weekly plan.',
          ),
          value: preferences.completeLinkedItems,
          onChanged: enabled
              ? (value) =>
                    _change(preferences.copyWith(completeLinkedItems: value))
              : null,
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Reopen linked plan items',
            style: TextStyle(color: AppColors.textPrimary),
          ),
          subtitle: Text(
            preferences.completeLinkedItems
                ? 'When a board task is marked as incomplete, also mark its linked weekly plan items as incomplete.'
                : 'Enable Complete linked plan items to use this option.',
            style: const TextStyle(color: AppColors.textSecondary),
          ),
          value:
              preferences.completeLinkedItems && preferences.reopenLinkedItems,
          onChanged: enabled && preferences.completeLinkedItems
              ? (value) =>
                    _change(preferences.copyWith(reopenLinkedItems: value))
              : null,
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Show week numbers'),
          subtitle: const Text('ISO week numbers alongside the date range.'),
          value: preferences.showWeekNumbers,
          onChanged: enabled
              ? (value) => _change(preferences.copyWith(showWeekNumbers: value))
              : null,
        ),
        const SizedBox(height: 16),
        _selector<int>(
          'Default item priority',
          preferences.defaultPriorityIndex,
          const [
            DropdownMenuItem(value: 0, child: Text('Low')),
            DropdownMenuItem(value: 1, child: Text('Medium')),
            DropdownMenuItem(value: 2, child: Text('High')),
          ],
          enabled
              ? (value) =>
                    _change(preferences.copyWith(defaultPriorityIndex: value))
              : null,
        ),
        const SizedBox(height: 6),
        const Text(
          'Applies to new items without a board.',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
        const SizedBox(height: 16),
        _selector<bool>(
          'On opening Weekly Plan',
          preferences.openLastWeek,
          const [
            DropdownMenuItem(value: false, child: Text('Current week')),
            DropdownMenuItem(value: true, child: Text('Last viewed week')),
          ],
          enabled
              ? (value) => _change(preferences.copyWith(openLastWeek: value))
              : null,
        ),
        const SizedBox(height: 16),
        const Text(
          'Preferences sync with your account. Your viewed week and scroll position stay on this device.',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
        SaveStatus(error: submissionError),
      ],
    );
  }

  Widget _selector<T>(
    String label,
    T value,
    List<DropdownMenuItem<T>> items,
    ValueChanged<T>? onChanged,
  ) => DropdownButtonFormField<T>(
    initialValue: value,
    key: ValueKey('$label:$value'),
    decoration: InputDecoration(labelText: label),
    icon: const DisclosureIcon(),
    isExpanded: true,
    items: items,
    onChanged: onChanged == null
        ? null
        : (next) {
            if (next != null) onChanged(next);
          },
  );
}
