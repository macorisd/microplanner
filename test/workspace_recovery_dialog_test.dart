import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:microplanner/core/data/workspace_controller.dart';
import 'package:microplanner/core/data/workspace_storage.dart';
import 'package:microplanner/features/tasks/presentation/widgets/workspace_recovery_dialog.dart';
import 'support/continuous_rig.dart' show task;
import 'support/fakes.dart';

class _Journal extends MemoryCache implements WorkspaceJournal {
  final entries = <String, String>{};
  @override
  Future<String?> readJournal(String ownerId) async => entries[ownerId];
  @override
  Future<void> writeJournal(String ownerId, String value) async {
    entries[ownerId] = value;
  }
}

class _RejectGroup extends FakeServer {
  bool reject = true;
  @override
  Future<http.Response> handle(http.Request request) async {
    if (reject &&
        request.method == 'PUT' &&
        (jsonDecode(request.body)['data']['tasks'] as List).length == 40) {
      reject = false;
      return jsonResponse({
        'code': 'validation',
        'message': 'Injected group rejection',
      }, 400);
    }
    return super.handle(request);
  }
}

void main() {
  testWidgets(
    'large recovery groups are bounded and field errors preserve the fixed footer',
    (tester) async {
      tester.view.physicalSize = const Size(440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final h = Harness(cache: _Journal(), server: _RejectGroup());
      await tester.runAsync(() async {
        await h.initialize();
        await h.login('A');
      });
      await tester.runAsync(() async {
        final result = h.workspace.mutate(
          (s) => s.copyWith(tasks: List.generate(40, (n) => task('t$n'))),
        );
        await settleAsync();
        expect(await result, isFalse);
        await h.workspace.outbox!.idle;
      });
      final id = h.workspace.outbox!.operations.single.id;
      await tester.pumpWidget(
        ChangeNotifierProvider<WorkspaceController>.value(
          value: h.workspace,
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.android),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) =>
                        WorkspaceRecoveryDialog(owner: 'A', operationId: id),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byType(TextFormField).evaluate().length, lessThan(40));
      final footer = tester.getRect(find.text('Use saved changes'));
      await tester.enterText(find.byType(TextFormField).first, '');
      await tester.tap(find.text('Use saved changes'));
      await tester.pumpAndSettle();
      expect(find.text('Please enter a name.'), findsOneWidget);
      expect(tester.getRect(find.text('Use saved changes')), footer);
      expect(h.workspace.outbox!.hasFailures, isTrue);
      expect(tester.takeException(), isNull);
      await tester.enterText(
        find.byType(TextFormField).first,
        'Repaired latest name',
      );
      await tester.tap(find.text('Use saved changes'));
      await tester.pump();
      await tester.runAsync(settleAsync);
      await tester.pumpAndSettle();
      expect(find.byType(WorkspaceRecoveryDialog), findsNothing);
      expect(h.workspace.snapshot.tasks.first.name, 'Repaired latest name');
      expect(h.workspace.snapshot.tasks, hasLength(40));
      expect(h.workspace.outbox!.hasFailures, isFalse);
      await tester.pumpWidget(const SizedBox());
      h.dispose();
    },
  );
}
