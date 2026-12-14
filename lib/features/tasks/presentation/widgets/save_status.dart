import '../../../../core/widgets/form_message.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../../core/data/workspace_controller.dart';

class SaveStatus extends StatelessWidget {
  final String? error;
  final String? validationError;
  const SaveStatus({super.key, this.error, this.validationError});
  @override
  Widget build(BuildContext context) {
    final workspace = context.watch<WorkspaceController>();
    final message = validationError ?? workspace.error ?? error;
    return FormMessage(message: message);
  }
}
