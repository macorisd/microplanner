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
    final enabled = workspace.canWrite && !actionBlocked;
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
          title: const Text('Show completed deadlines'),
          subtitle: const Text(
            'Keep completed board tasks visible on their deadline day.',
          ),
          value: preferences.showCompletedDeadlines,
          onChanged: enabled
              ? (value) =>
                    _change(preferences.copyWith(showCompletedDeadlines: value))
              : null,
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Remember last selected view'),
          subtitle: const Text(
            'Return to your selected Plan or Deadline view on this device.',
          ),
          value: preferences.rememberLastView,
          onChanged: enabled
              ? (value) =>
                    _change(preferences.copyWith(rememberLastView: value))
              : null,
        ),
        if (Theme.of(context).platform == TargetPlatform.android)
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Remember flipped days'),
            subtitle: const Text(
              'Keep individual dates in their chosen view when you leave Weekly Plan.',
            ),
            value:
                preferences.rememberLastView && preferences.rememberFlippedDays,
            onChanged: enabled && preferences.rememberLastView
                ? (value) =>
                      _change(preferences.copyWith(rememberFlippedDays: value))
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
          title: const Text('Show week numbers'),
          subtitle: const Text('ISO week numbers alongside the date range.'),
          value: preferences.showWeekNumbers,
          onChanged: enabled
              ? (value) => _change(preferences.copyWith(showWeekNumbers: value))
              : null,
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
