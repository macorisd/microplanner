import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/data/workspace_limits.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/input_mode.dart';
import '../../../../core/widgets/limited_text_field.dart';

/// A compact trailing control with the same inset as the form dropdown arrows.
class DescriptionExpandButton extends StatelessWidget {
  final VoidCallback? onPressed;
  const DescriptionExpandButton({super.key, this.onPressed});

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 56,
    child: Center(
      widthFactor: 1,
      heightFactor: 1,
      child: IconButton(
        tooltip: 'Expand description',
        onPressed: onPressed,
        icon: const Icon(Icons.open_in_full_rounded, size: 20),
        style: IconButton.styleFrom(
          foregroundColor: AppColors.textSecondary,
          padding: EdgeInsets.zero,
        ),
      ),
    ),
  );
}

/// A second view of the same draft, within the original form's dialog frame.
Future<bool> expandDescription(
  BuildContext context,
  TextEditingController controller, {
  required String taskName,
  String emptyName = 'New Task',
  required GlobalKey panelKey,
  GlobalKey? footerKey,
  required bool Function() canSubmit,
}) async {
  // Measure the full form content, not its keyboard-constrained scroll viewport.
  // Dialog applies the live available height while Android dismisses the IME.
  final panel = panelKey.currentContext?.findRenderObject() as RenderBox?;
  final footer = footerKey?.currentContext?.findRenderObject() as RenderBox?;
  final panelSize = panel == null
      ? const Size(480, 600)
      : Size(panel.size.width, panel.size.height + (footer?.size.height ?? 0));
  FocusManager.instance.primaryFocus?.unfocus();
  final submit = await showDialog<bool>(
    context: context,
    // The parent form already provides the modal scrim.
    barrierColor: Colors.transparent,
    builder: (_) => _ExpandedDescription(
      controller: controller,
      taskName: taskName.trim().isEmpty ? emptyName : taskName.trim(),
      panelSize: panelSize,
      canSubmit: canSubmit,
    ),
  );
  if (context.mounted) FocusManager.instance.primaryFocus?.unfocus();
  return submit == true;
}

class _ExpandedDescription extends StatelessWidget {
  final TextEditingController controller;
  final String taskName;
  final Size panelSize;
  final bool Function() canSubmit;
  const _ExpandedDescription({
    required this.controller,
    required this.taskName,
    required this.panelSize,
    required this.canSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final compact =
        usesTouchControls(context) || MediaQuery.sizeOf(context).width < 600;
    final short = MediaQuery.sizeOf(context).height < 420;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
          if (canSubmit() &&
              Theme.of(context).platform == TargetPlatform.windows) {
            Navigator.of(context).pop(true);
          }
        },
        const SingleActivator(
          LogicalKeyboardKey.numpadEnter,
          control: true,
        ): () {
          if (canSubmit() &&
              Theme.of(context).platform == TargetPlatform.windows) {
            Navigator.of(context).pop(true);
          }
        },
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Focus(
        autofocus: true,
        child: Dialog(
          insetPadding: EdgeInsets.symmetric(
            horizontal: compact ? 16 : 40,
            vertical: short ? 12 : 24,
          ),
          child: SizedBox(
            key: const ValueKey('expanded-description-panel'),
            width: panelSize.width,
            height: panelSize.height,
            child: Padding(
              padding: EdgeInsets.all(compact ? 16 : AppTheme.spacingLarge),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      SizedBox(
                        width: 40,
                        height: 40,
                        child: BackButton(
                          color: AppColors.textSecondary,
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ),
                      const SizedBox(width: AppTheme.spacingMedium),
                      Expanded(
                        child: Text(
                          taskName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppTheme.spacingLarge),
                  Expanded(
                    child: ScrollbarTheme(
                      data: const ScrollbarThemeData(crossAxisMargin: -4),
                      child: LimitedTextField(
                        controller: controller,
                        limit: WorkspaceLimits.description,
                        validator: WorkspaceLimits.descriptionError,
                        maxLines: null,
                        expands: true,
                        keyboardType: TextInputType.multiline,
                        decoration: const InputDecoration(
                          labelText: 'Description (optional)',
                          hintText: 'Add details about this task...',
                          alignLabelWithHint: true,
                        ),
                      ),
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
}
