import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Shared leading treatment for form titles, matching the task editors.
class FormIcon extends StatelessWidget {
  const FormIcon(this.icon, {super.key});

  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(
      color: AppColors.primaryLight,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Icon(icon, color: AppColors.primary),
  );
}

class FormHeading extends StatelessWidget {
  const FormHeading({
    super.key,
    required this.title,
    required this.icon,
    this.leading,
    this.trailing,
  });

  final Widget title;
  final IconData icon;
  final Widget? leading, trailing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      leading ?? FormIcon(icon),
      const SizedBox(width: 16),
      Expanded(
        child: DefaultTextStyle(
          style: Theme.of(context).textTheme.headlineSmall!,
          child: title,
        ),
      ),
      if (trailing != null) trailing!,
    ],
  );
}
