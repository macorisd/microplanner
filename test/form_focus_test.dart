import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:microplanner/core/constants/app_constants.dart';
import 'package:microplanner/core/data/workspace_controller.dart';
import 'package:microplanner/core/theme/app_motion.dart';
import 'package:microplanner/features/boards/data/models/subject.dart';
import 'package:microplanner/features/boards/providers/boards_provider.dart';
import 'package:microplanner/features/tasks/data/models/task.dart';
import 'package:microplanner/features/tasks/presentation/widgets/add_task_dialog.dart';
import 'package:microplanner/features/tasks/presentation/widgets/edit_task_dialog.dart';
import 'package:microplanner/features/tasks/presentation/widgets/subject_dialog.dart';
import 'package:microplanner/features/tasks/presentation/widgets/subject_dropdown.dart';
import 'support/fakes.dart';

void main() {
  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    for (final editing in [false, true]) {
      Widget form(_Fixture f, Future<bool> Function() save) => editing
          ? EditTaskDialog(task: f.task, onSave: (_) => save())
          : AddTaskDialog(
              onSave:
                  ({
                    required name,
                    required deadline,
                    required type,
                    required priority,
                    isCompleted = false,
                    subjectId,
                    description,
                  }) => save(),
            );
      testWidgets(
        '$platform ${editing ? "edit" : "new"} Enter saves after every picker',
        (tester) async {
          _viewport(tester);
          final f = _Fixture();
          await tester.runAsync(f.initialize);
          var calls = 0;
          await _open(
            tester,
            f,
            platform,
            form(f, () async {
              calls++;
              return false;
            }),
          );
          await tester.enterText(
            find.byType(TextFormField).first,
            'Changed title',
          );
          await tester.pump();
          for (final picker in ['Deadline', 'Time']) {
            await tester.tap(find.text(picker));
            await tester.pumpAndSettle();
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pumpAndSettle();
            expect(
              calls,
              0,
              reason: 'Picker Enter must not submit its parent.',
            );
            expect(
              find.text('OK'),
              findsNothing,
              reason: 'Enter must confirm the picker.',
            );
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pumpAndSettle();
            expect(
              calls,
              1,
              reason: 'Enter must reach the form after $picker.',
            );
            calls = 0;
          }
          await tester.pumpWidget(const SizedBox());
          f.dispose();
        },
      );

      testWidgets(
        '$platform ${editing ? "edit" : "new"} expanded description preserves draft and keyboard rules',
        (tester) async {
          _viewport(tester);
          final f = _Fixture();
          await tester.runAsync(f.initialize);
          var calls = 0;
          await _open(
            tester,
            f,
            platform,
            form(f, () async {
              calls++;
              return false;
            }),
          );
          await tester.enterText(
            find.byType(TextFormField).first,
            'Retained task title',
          );
          await tester.enterText(
            find.byType(TextFormField).last,
            'Original draft',
          );
          final originalSize = tester.getSize(
            find.byKey(const ValueKey('task-form-panel')),
          );
          await tester.tap(find.byTooltip('Expand description'));
          await tester.pumpAndSettle();
          final expanded = find.byKey(
            const ValueKey('expanded-description-panel'),
          );
          expect(tester.getSize(expanded), originalSize);
          expect(
            find.descendant(
              of: expanded,
              matching: find.text('Retained task title'),
            ),
            findsOneWidget,
          );
          final description = find.descendant(
            of: expanded,
            matching: find.byType(TextFormField),
          );
          expect(description, findsOneWidget);
          await tester.enterText(description, 'Expanded text\nSecond line');
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          expect(calls, 0);
          expect(expanded, findsOneWidget);
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          expect(find.text('Retained task title'), findsOneWidget);
          expect(find.text('Expanded text\nSecond line'), findsOneWidget);
          expect(tester.testTextInput.isVisible, isFalse);
          expect(calls, 0);
          await tester.tap(find.byTooltip('Expand description'));
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: expanded,
              matching: find.text('Expanded text\nSecond line'),
            ),
            findsOneWidget,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(find.byTooltip('Expand description'), findsOneWidget);
          if (platform == TargetPlatform.windows) {
            await tester.tap(find.byTooltip('Expand description'));
            await tester.pumpAndSettle();
            await tester.tap(
              find.descendant(
                of: expanded,
                matching: find.byType(TextFormField),
              ),
            );
            await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
            await tester.pumpAndSettle();
            expect(calls, 1);
            expect(expanded, findsNothing);
          }
          await tester.pumpWidget(const SizedBox());
          f.dispose();
        },
      );

      if (platform == TargetPlatform.windows && editing) {
        testWidgets(
          'Ctrl+Enter sees changes made only in expanded description',
          (tester) async {
            _viewport(tester);
            final f = _Fixture();
            await tester.runAsync(f.initialize);
            var calls = 0;
            await _open(
              tester,
              f,
              platform,
              form(f, () async {
                calls++;
                return false;
              }),
            );
            await tester.tap(find.byTooltip('Expand description'));
            await tester.pumpAndSettle();
            final expanded = find.byKey(
              const ValueKey('expanded-description-panel'),
            );
            await tester.enterText(
              find.descendant(
                of: expanded,
                matching: find.byType(TextFormField),
              ),
              'New description',
            );
            await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
            await tester.pumpAndSettle();
            expect(calls, 1);
            await tester.pumpWidget(const SizedBox());
            f.dispose();
          },
        );
      }

      for (final focusedField in [0, 1]) {
        testWidgets(
          '$platform ${editing ? "edit" : "new"} expansion recovers full frame after keyboard in field $focusedField',
          (tester) async {
            _viewport(tester);
            tester.view.physicalSize = const Size(360, 800);
            addTearDown(tester.view.resetViewInsets);
            final f = _Fixture();
            await tester.runAsync(f.initialize);
            var calls = 0;
            await _open(
              tester,
              f,
              platform,
              form(f, () async {
                calls++;
                return false;
              }),
            );
            await tester.enterText(
              find.byType(TextFormField).first,
              'Keyboard task',
            );
            await tester.enterText(
              find.byType(TextFormField).last,
              'Retained description',
            );
            await tester.pumpAndSettle();
            final fullFrame = tester.getRect(
              find.byKey(const ValueKey('task-form-panel')),
            );
            await tester.showKeyboard(
              find.byType(TextFormField).at(focusedField),
            );
            tester.view.viewInsets = const FakeViewPadding(bottom: 320);
            await tester.pumpAndSettle();
            expect(tester.testTextInput.isVisible, isTrue);
            expect(
              tester
                  .getSize(find.byKey(const ValueKey('task-form-panel')))
                  .height,
              lessThan(fullFrame.height),
            );
            await tester.tap(find.byTooltip('Expand description'));
            await tester.pumpAndSettle();
            // Android reports the closing keyboard's metrics after navigation.
            tester.view.resetViewInsets();
            await tester.pumpAndSettle();
            final expanded = find.byKey(
              const ValueKey('expanded-description-panel'),
            );
            expect(tester.getRect(expanded), fullFrame);
            expect(tester.testTextInput.isVisible, isFalse);
            expect(tester.takeException(), isNull);
            await tester.tap(find.byType(BackButton));
            await tester.pumpAndSettle();
            expect(find.text('Keyboard task'), findsOneWidget);
            expect(find.text('Retained description'), findsOneWidget);
            expect(tester.testTextInput.isVisible, isFalse);
            expect(calls, 0);
            await tester.pumpWidget(const SizedBox());
            f.dispose();
          },
        );
      }
    }
  }

  testWidgets(
    'Windows dropdowns remain usable with Tab, Space and arrow keys',
    (tester) async {
      _viewport(tester);
      final f = _Fixture();
      await tester.runAsync(f.initialize);
      await _open(tester, f, TargetPlatform.windows, f.add);
      await tester.enterText(
        find.byType(TextFormField).first,
        'Keyboard navigation',
      );
      await tester.pump();
      bool inSubject() =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<DropdownButton<String?>>() !=
          null;
      for (var i = 0; i < 6 && !inSubject(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(inSubject(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        tester.widget<SubjectDropdown>(find.byType(SubjectDropdown)).value,
        'subject',
      );
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.pumpWidget(const SizedBox());
      f.dispose();
    },
  );
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    for (final editing in [false, true]) {
      for (final field in [0, 1]) {
        testWidgets(
          '$platform ${editing ? 'edit' : 'new'} field $field stays unfocused after date/time pickers',
          (tester) async {
            _viewport(tester);
            final f = _Fixture();
            await tester.runAsync(f.initialize);
            await _open(tester, f, platform, editing ? f.edit : f.add);
            final source = find.byType(TextFormField).at(field);
            final focus = tester
                .widget<EditableText>(
                  find.descendant(
                    of: source,
                    matching: find.byType(EditableText),
                  ),
                )
                .focusNode;
            for (final selector in ['Deadline', 'Time']) {
              for (final outcome in ['Cancel', 'OK']) {
                await tester.enterText(source, 'Unsaved text');
                await tester.pump();
                expect(focus.hasFocus, isTrue);
                expect(tester.testTextInput.isVisible, isTrue);
                await tester.tap(find.text(selector));
                await tester.pumpAndSettle();
                if (outcome == 'Cancel') {
                  await tester.tap(find.text('Cancel').last);
                } else {
                  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
                }
                await tester.pumpAndSettle();
                expect(
                  focus.hasFocus,
                  isFalse,
                  reason: '$selector/$outcome must not restore the old input.',
                );
                expect(tester.testTextInput.isVisible, isFalse);
                expect(find.text('Unsaved text'), findsOneWidget);
              }
            }
            if (platform == TargetPlatform.windows) {
              for (var i = 0; i < 5 && !tester.testTextInput.isVisible; i++) {
                await tester.sendKeyEvent(LogicalKeyboardKey.tab);
                await tester.pump();
              }
              expect(
                tester.testTextInput.isVisible,
                isTrue,
                reason: 'Tab must still reach editable fields.',
              );
            }
            await tester.pumpWidget(const SizedBox());
            f.dispose();
          },
        );
      }

      testWidgets(
        '$platform ${editing ? 'edit' : 'new'} non-text task controls release the keyboard',
        (tester) async {
          _viewport(tester);
          final f = _Fixture();
          await tester.runAsync(f.initialize);
          await _open(tester, f, platform, editing ? f.edit : f.add);
          final source = find.byType(TextFormField).first;
          for (final control in ['subject', 'type', 'priority']) {
            await tester.enterText(source, 'Retained title');
            await tester.pump();
            if (control == 'subject') {
              await tester.tap(find.byType(SubjectDropdown));
              await tester.pumpAndSettle();
              await tester.tap(find.text('Math').last);
            } else if (control == 'type') {
              await tester.tap(find.byType(DropdownButton<String>).first);
              await tester.pumpAndSettle();
              await tester.tap(find.text(TaskType.presentation.label).last);
            } else {
              await tester.tap(find.text('High'));
            }
            await tester.pumpAndSettle();
            expect(tester.testTextInput.isVisible, isFalse, reason: control);
            expect(find.text('Retained title'), findsOneWidget);
          }
          // Explicitly tapping an input must still open it again.
          await tester.tap(source);
          await tester.pump();
          expect(tester.testTextInput.isVisible, isTrue);
          await tester.pumpWidget(const SizedBox());
          f.dispose();
        },
      );
    }

    testWidgets(
      '$platform choosing a subject color does not retain name focus',
      (tester) async {
        _viewport(tester);
        final f = _Fixture();
        await tester.runAsync(f.initialize);
        await _open(
          tester,
          f,
          platform,
          SubjectDialog(
            title: 'Edit Subject',
            initialName: 'Math',
            initialColor: 0xffe57373,
            onSave: (_, _) async => false,
          ),
        );
        await tester.enterText(find.byType(TextFormField), 'Retained subject');
        await tester.pump();
        await tester.tap(
          find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).color ==
                    const Color(0xfff06292),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isFalse);
        expect(find.text('Retained subject'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        f.dispose();
      },
    );
  }
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(900, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _open(
  WidgetTester tester,
  _Fixture f,
  TargetPlatform platform,
  Widget dialog,
) async {
  await tester.pumpWidget(
    f.app(
      platform,
      Builder(
        builder: (context) => TextButton(
          onPressed: () =>
              showMotionDialog(context: context, builder: (_) => dialog),
          child: const Text('Open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

class _Fixture {
  final h = Harness();
  late final boards = BoardsProvider(h.workspace);
  final task = Task(
    id: 'task',
    name: 'Sample',
    description: 'Description',
    deadline: DateTime(2030),
    createdAt: DateTime(2026),
    typeIndex: 0,
    priorityIndex: 0,
    subject: '',
    boardId: 'default-board',
    subjectId: 'subject',
  );
  Future<void> initialize() async {
    await h.initialize();
    await h.login('A');
    boards;
    await h.workspace.mutate(
      (s) => s.copyWith(
        subjects: [
          const Subject(id: 'subject', name: 'Math', boardId: 'default-board'),
        ],
      ),
    );
  }

  Widget get add => AddTaskDialog(
    onSave:
        ({
          required name,
          required deadline,
          required type,
          required priority,
          isCompleted = false,
          subjectId,
          description,
        }) async => false,
  );
  Widget get edit => EditTaskDialog(task: task, onSave: (_) async => false);
  Widget app(TargetPlatform platform, Widget child) => MultiProvider(
    providers: [
      ChangeNotifierProvider<WorkspaceController>.value(value: h.workspace),
      ChangeNotifierProvider<BoardsProvider>.value(value: boards),
    ],
    child: MaterialApp(
      theme: ThemeData(platform: platform),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en', 'GB')],
      home: Scaffold(body: child),
    ),
  );
  void dispose() {
    boards.dispose();
    h.dispose();
  }
}
