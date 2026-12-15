import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/data/workspace_controller.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_motion.dart';
import 'failed_actions_dialog.dart';

/// Keeps general errors above the form without reserving or moving its content.
class TaskFormErrorNotice extends StatefulWidget {
  const TaskFormErrorNotice({
    super.key,
    required this.child,
    required this.pending,
    this.error,
    this.onRetry,
    this.attempt = 0,
  });

  final Widget child;
  final bool pending;
  final String? error;
  final Future<void> Function()? onRetry;
  final int attempt;

  @override
  State<TaskFormErrorNotice> createState() => _TaskFormErrorNoticeState();
}

class _TaskFormErrorNoticeState extends State<TaskFormErrorNotice> {
  String? _lastMessage;
  bool _dismissed = false;
  bool _working = false;

  @override
  void didUpdateWidget(covariant TaskFormErrorNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attempt != widget.attempt ||
        (!oldWidget.pending && widget.pending)) {
      _dismissed = false;
    }
  }

  Future<void> _act(Future<void> Function() action) async {
    if (_working) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _working = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final workspace = context.watch<WorkspaceController>();
    final message = workspace.error ?? widget.error;
    if (message != _lastMessage) {
      _lastMessage = message;
      _dismissed = false;
    }
    final visible = message != null && !_dismissed && !widget.pending;
    final failures = workspace.outbox?.hasFailures ?? false;
    late final String actionLabel;
    late final Future<void> Function()? action;
    if (workspace.outbox?.storageError != null) {
      actionLabel = 'Retry';
      action = () async {
        await workspace.repairStorage();
      };
    } else if (failures && workspace.ownerId != null) {
      actionLabel = 'Review';
      action = () => showMotionDialog<void>(
        context: context,
        builder: (_) => FailedActionsDialog(owner: workspace.ownerId!),
      );
    } else if (!workspace.canWrite) {
      actionLabel = 'Refresh';
      action = workspace.refresh;
    } else {
      actionLabel = 'Try again';
      action = widget.onRetry;
    }

    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          Positioned(
            top: 8,
            left: 16,
            right: 16,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 560,
                  maxHeight: math.max(
                    0,
                    math.min(
                      200,
                      constraints.maxHeight -
                          MediaQuery.viewInsetsOf(context).bottom -
                          16,
                    ),
                  ),
                ),
                child: IgnorePointer(
                  ignoring: !visible,
                  child: MotionSwap(
                    alignment: Alignment.topCenter,
                    slideOffset: const Offset(0, -0.12),
                    child: !visible
                        ? const SizedBox.shrink(
                            key: ValueKey('task-error-idle'),
                          )
                        : Semantics(
                            key: const ValueKey('task-form-error-notice'),
                            liveRegion: true,
                            container: true,
                            child: Material(
                              color: AppColors.surface,
                              elevation: 8,
                              shadowColor: AppColors.textPrimary.withValues(
                                alpha: 0.12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                                side: BorderSide(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.error.withValues(alpha: 0.2),
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: SingleChildScrollView(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.error_outline_rounded,
                                            color: AppColors.textPrimary,
                                            size: 22,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              widget.error != null
                                                  ? "Couldn't save your task"
                                                  : 'Task needs attention',
                                              style: Theme.of(
                                                context,
                                              ).textTheme.titleMedium,
                                            ),
                                          ),
                                          if (action != null)
                                            TextButton(
                                              onPressed: _working
                                                  ? null
                                                  : () => _act(action!),
                                              style: TextButton.styleFrom(
                                                foregroundColor:
                                                    AppColors.textPrimary,
                                              ),
                                              child: Text(actionLabel),
                                            ),
                                          IconButton(
                                            tooltip: 'Dismiss error',
                                            onPressed: () => setState(
                                              () => _dismissed = true,
                                            ),
                                            icon: const Icon(
                                              Icons.close_rounded,
                                              size: 20,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        message,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: AppColors.textPrimary,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
