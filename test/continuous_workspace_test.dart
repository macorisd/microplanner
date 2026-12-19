import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:microplanner/core/data/api_client.dart';
import 'package:microplanner/core/data/workspace_outbox.dart';
import 'package:microplanner/core/data/workspace_snapshot.dart';
import 'package:microplanner/core/data/workspace_submission.dart';
import 'package:microplanner/features/boards/data/models/board.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_actions.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_plan.dart';
import 'support/fakes.dart';
import 'package:microplanner/features/boards/data/models/subject.dart';
import 'package:microplanner/features/boards/data/models/board_task_type.dart';

import 'support/continuous_rig.dart';

void main() {
  for (final kind in [
    'boards',
    'tasks',
    'subjects',
    'boardTypes',
    'typeLists',
    'weeklyItems',
    'weeklyPreferences',
  ]) {
    test(
      'healthy waiting $kind commands preserve every original receipt',
      () async {
        final rig = Rig(
          snapshot('Board').upgraded().copyWith(
            tasks: [task('t')],
            subjects: const [
              Subject(
                id: 's',
                boardId: 'default-board',
                name: 'Subject',
                color: 0xff000000,
              ),
            ],
            weeklyItems: const [WeeklyItem(id: 'i', name: 'Item')],
          ),
        );
        final firstGate = Completer<void>(),
            secondGate = Completer<void>(),
            secondEntered = Completer<void>();
        rig.intercept = (body) async {
          final response = rig.cloud = WorkspaceSnapshot.fromJson({
            ...body['data'] as Map,
            'revision': (body['revision'] as int) + 1,
          });
          if (rig.sent.length == 1) {
            await firstGate.future;
          } else if (rig.sent.length == 2) {
            secondEntered.complete();
            await secondGate.future;
          }
          return response;
        };
        await rig.start();
        WorkspaceSubmission edit(int step) => rig.change((s) {
          final value = s.toJson();
          if (kind == 'weeklyPreferences') {
            value[kind] = {...value[kind] as Map, 'firstWeekday': step + 1};
          } else {
            final rows = (value[kind] as List)
                .map((r) => Map<String, dynamic>.from(r as Map))
                .toList();
            rows.first['name'] = 'Step $step';
            value[kind] = rows;
          }
          return WorkspaceSnapshot.fromJson(value);
        });
        final a = edit(1);
        expect(await a.accepted, isTrue);
        final b = edit(2);
        expect(await b.accepted, isTrue);
        final c = edit(3);
        expect(await c.accepted, isTrue);
        firstGate.complete();
        await secondEntered.future;
        final d = edit(4);
        expect(await d.accepted, isTrue);
        expect(rig.queue.operations, hasLength(3));
        secondGate.complete();
        expect(
          await Future.wait([a.result, b.result, c.result, d.result]),
          everyElement(isTrue),
        );
        expect(rig.sent, hasLength(4));
        expect(rig.queue.operations, isEmpty);
        rig.queue.dispose();
      },
    );
  }

  test(
    'ordinary edits of a blocked child never bypass an ancestor requiring explicit conflict review',
    () async {
      final rig = Rig(snapshot('Board').copyWith(tasks: [task('t')]));
      await rig.start(online: false);
      WorkspaceSubmission rename(String name) => rig.change(
        (s) => s.copyWith(tasks: [s.tasks.single.copyWith(name: name)]),
      );
      final root = rename('First local');
      expect(await root.accepted, isTrue);
      final child = rename('Second local');
      expect(await child.accepted, isTrue);
      rig.cloud = WorkspaceSnapshot.fromJson({
        ...rig.cloud
            .copyWith(
              tasks: [task('t').copyWith(name: 'Remote competing name')],
            )
            .data,
        'revision': 1,
      });
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(await root.result, isFalse);
      await rig.queue.idle;
      final latest = rename('Latest local');
      expect(await latest.accepted, isTrue);
      await rig.queue.idle;
      expect(rig.sent, isEmpty);
      expect(rig.cloud.tasks.single.name, 'Remote competing name');
      expect(rig.queue.projected.tasks.single.name, 'Latest local');
      expect(rig.queue.operations, hasLength(3));
      final review = rig.queue.resolveFailure(rig.queue.operations.first.id);
      expect(await review, isTrue);
      expect(rig.cloud.tasks.single.name, 'Latest local');
      rig.queue.dispose();
    },
  );

  test(
    'normal dependent completion waits are never mistaken for a failed repair branch',
    () async {
      final rig = Rig(
        snapshot('Board').upgraded().copyWith(
          weeklyItems: const [WeeklyItem(id: 'coding', name: 'Coding')],
          weeklyPlacements: const [
            WeeklyPlacement(
              id: 'last',
              itemId: 'coding',
              date: '2026-12-19',
              position: 0,
            ),
          ],
        ),
      );
      final firstGate = Completer<void>();
      final secondGate = Completer<void>();
      final secondEntered = Completer<void>();
      rig.intercept = (body) async {
        final response = rig.cloud = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        });
        if (rig.sent.length == 1) {
          await firstGate.future;
        } else if (rig.sent.length == 2) {
          secondEntered.complete();
          await secondGate.future;
        }
        return response;
      };
      await rig.start();
      WorkspaceSubmission toggle() => rig.change(
        (s) => s.copyWith(
          weeklyPlacements: [
            s.weeklyPlacements.single.copyWith(
              isCompleted: !s.weeklyPlacements.single.isCompleted,
            ),
          ],
        ),
      );
      final first = toggle();
      expect(await first.accepted, isTrue);
      final second = toggle();
      expect(await second.accepted, isTrue);
      final third = toggle();
      expect(await third.accepted, isTrue);
      firstGate.complete();
      await secondEntered.future;
      expect(
        rig.queue.operations.last.blockedBy,
        rig.queue.operations.first.id,
      );
      var thirdResultArrived = false;
      unawaited(
        third.result.then((_) {
          thirdResultArrived = true;
        }),
      );
      final fourth = toggle();
      expect(await fourth.accepted, isTrue);
      await settleAsync();
      expect(
        thirdResultArrived,
        isFalse,
        reason:
            'Waiting for an earlier successful save is not failure or supersession.',
      );
      expect(rig.queue.operations, hasLength(3));
      secondGate.complete();
      expect(
        await Future.wait([
          first.result,
          second.result,
          third.result,
          fourth.result,
        ]),
        everyElement(isTrue),
      );
      expect(rig.sent, hasLength(4));
      expect(rig.cloud.weeklyPlacements.single.isCompleted, isFalse);
      rig.queue.dispose();
    },
  );

  test(
    'rapid alternating completion of the last linked appearance never rejects a deliberate action',
    () async {
      final rig = Rig(
        snapshot('Board').upgraded().copyWith(
          weeklyItems: const [WeeklyItem(id: 'coding', name: 'Coding')],
          weeklyPlacements: const [
            WeeklyPlacement(
              id: 'first',
              itemId: 'coding',
              date: '2026-12-19',
              position: 0,
            ),
            WeeklyPlacement(
              id: 'middle',
              itemId: 'coding',
              date: '2026-12-19',
              position: 1,
            ),
            WeeklyPlacement(
              id: 'last',
              itemId: 'coding',
              date: '2026-12-19',
              position: 2,
            ),
          ],
        ),
      );
      final gate = Completer<void>();
      rig.intercept = (body) async {
        final response = rig.cloud = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        });
        if (rig.sent.length == 1) await gate.future;
        await Future<void>.delayed(Duration.zero);
        return response;
      };
      await rig.start();
      final receipts = <WorkspaceSubmission>[];
      for (var n = 0; n < 80; n++) {
        final action = rig.change(
          (s) => s.copyWith(
            weeklyPlacements: [
              for (final p in s.weeklyPlacements)
                p.id == 'last' ? p.copyWith(isCompleted: !p.isCompleted) : p,
            ],
          ),
        );
        receipts.add(action);
        expect(await action.accepted, isTrue, reason: 'accept $n');
        if (n == 8) gate.complete();
        if (n > 8 && n % 3 == 0) await settleAsync();
        expect(rig.queue.projected.weeklyPlacements.last.isCompleted, n.isEven);
      }
      expect(
        await Future.wait(receipts.map((r) => r.result)),
        everyElement(isTrue),
      );
      expect(rig.queue.hasFailures, isFalse);
      expect(rig.cloud.weeklyPlacements.last.isCompleted, isFalse);
      rig.queue.dispose();
    },
  );

  test(
    'applying a pending default list captures its values independently of the source failure and later edits',
    () async {
      final rig = Rig(snapshot('Board').upgraded());
      final gate = Completer<void>();
      rig.intercept = (body) async {
        if (rig.sent.length == 1) {
          await gate.future;
          throw const ApiException(400, 'validation', 'Rejected source list');
        }
        return rig.cloud = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        });
      };
      TaskTypeList list(String name) => TaskTypeList.fromJson({
        'id': 'list',
        'name': 'My list',
        'types': [
          {'name': name, 'icon': 'book'},
        ],
      });
      await rig.start();
      final source = rig.change(
        (s) => s.copyWith(typeLists: [list('Captured')]),
      );
      expect(await source.accepted, isTrue);
      final applied = rig.change(
        (s) => s.copyWith(
          boardTypes: [
            ...s.boardTypes,
            BoardTaskType(
              id: 'copied-type',
              boardId: 'default-board',
              name: s.typeLists.single.types.single.name,
              icon: 'book',
              sortOrder: 6,
            ),
          ],
        ),
      );
      expect(await applied.accepted, isTrue);
      final assigned = rig.change(
        (s) => s.copyWith(
          tasks: [task('assigned').copyWith(typeId: 'copied-type')],
        ),
      );
      expect(await assigned.accepted, isTrue);
      final edited = rig.change(
        (s) => s.copyWith(typeLists: [list('Later source')]),
      );
      expect(await edited.accepted, isTrue);
      expect(rig.sent, hasLength(1));
      gate.complete();
      expect(await source.result, isFalse);
      expect(await applied.result, isTrue);
      expect(await assigned.result, isTrue);
      await rig.queue.idle;
      expect(rig.cloud.boardTypes.last.name, 'Captured');
      expect(rig.cloud.tasks.single.typeId, 'copied-type');
      expect(rig.cloud.typeLists.any((l) => l.id == 'list'), isFalse);
      expect(
        rig.queue.projected.typeLists.single.types.single.name,
        'Later source',
      );
      final repair = rig.change(
        (s) => s.copyWith(typeLists: [list('Repaired source')]),
      );
      expect(await repair.accepted, isTrue);
      expect(await repair.result, isTrue);
      expect(rig.cloud.typeLists.single.types.single.name, 'Repaired source');
      expect(rig.cloud.boardTypes.last.name, 'Captured');
      expect(rig.queue.operations, isEmpty);
      rig.queue.dispose();
    },
  );

  test(
    'uncertain board creation is reconciled before its locally accepted cascade deletion',
    () async {
      final rig = Rig(snapshot('Board').upgraded());
      await rig.start();
      Map<String, dynamic>? recorded;
      rig.intercept = (body) async {
        if (recorded == null) {
          recorded = body;
          rig.cloud = WorkspaceSnapshot.fromJson({
            ...body['data'] as Map,
            'revision': 1,
          });
          throw const ApiException(0, 'offline', 'Lost creation receipt');
        }
        if (body['operationId'] == recorded!['operationId']) {
          expect(jsonEncode(body), jsonEncode(recorded));
          return rig.cloud;
        }
        return rig.cloud = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        });
      };
      final create = rig.change(
        (s) => s.copyWith(
          boards: [
            ...s.boards,
            Board(
              id: 'new-board',
              name: 'New board',
              createdAt: DateTime(2030),
              sortOrder: 1,
            ),
          ],
        ),
      );
      expect(await create.accepted, isTrue);
      await rig.queue.idle;
      final child = rig.change(
        (s) => s.copyWith(tasks: [task('child', board: 'new-board')]),
      );
      expect(await child.accepted, isTrue);
      final remove = rig.change(
        (s) => s.copyWith(
          boards: s.boards.where((b) => b.id != 'new-board').toList(),
          tasks: [],
        ),
      );
      expect(await remove.accepted, isTrue);
      expect(rig.queue.projected.boards, hasLength(1));
      expect(rig.queue.projected.tasks, isEmpty);
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(await create.result, isTrue);
      expect(await child.result, isTrue);
      expect(await remove.result, isTrue);
      expect(rig.sent, hasLength(4));
      expect(rig.cloud.boards, hasLength(1));
      expect(rig.cloud.tasks, isEmpty);
      expect(rig.queue.operations, isEmpty);
      rig.queue.dispose();
    },
  );

  test(
    'an invalid older category draft does not block independent edits',
    () async {
      BoardTaskType type(int n) => BoardTaskType(
        id: 'type-$n',
        boardId: 'default-board',
        name: 'Type $n',
        icon: 'book',
        sortOrder: n,
      );
      final base = snapshot('Board').upgraded().copyWith(
        tasks: [task('a')],
        boardTypes: List.generate(24, type),
      );
      final rig = Rig(base);
      await rig.start(online: false);
      final older = rig.change(
        (s) => s.copyWith(boardTypes: [...s.boardTypes, type(24)]),
      );
      expect(await older.accepted, isTrue);
      rig.cloud = WorkspaceSnapshot.fromJson({
        ...base.copyWith(boardTypes: [...base.boardTypes, type(25)]).data,
        'revision': 1,
      });
      rig.queue.updateConfirmed(rig.cloud, online: false);
      expect(rig.queue.projected.boardTypes, hasLength(26));
      final independent = rig.change(
        (s) => s.copyWith(
          tasks: [s.tasks.single.copyWith(name: 'Independent saved')],
        ),
      );
      expect(await independent.accepted, isTrue);
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(await older.result, isFalse);
      expect(await independent.result, isTrue);
      expect(rig.cloud.tasks.single.name, 'Independent saved');
      expect(rig.cloud.boardTypes, hasLength(25));
      expect(rig.queue.operations.single.failureCode, 'validation');
      expect(rig.queue.operations.single.failure, contains('25 task types'));
      final invalid = rig.change(
        (s) => s.copyWith(tasks: [s.tasks.single.copyWith(name: '')]),
      );
      expect(await invalid.accepted, isFalse);
      expect(rig.queue.projected.tasks.single.name, 'Independent saved');
      final repair = rig.change(
        (s) => s.copyWith(
          boardTypes: s.boardTypes.where((t) => t.id != 'type-24').toList(),
        ),
      );
      expect(await repair.accepted, isTrue);
      expect(await repair.result, isTrue);
      expect(rig.queue.operations, isEmpty);
      rig.queue.dispose();
    },
  );

  test(
    'local validation detects new dangling references on unchanged children',
    () async {
      final rig = Rig(
        snapshot('Board').copyWith(
          boards: [
            ...snapshot('Board').boards,
            Board(
              id: 'other',
              name: 'Other',
              sortOrder: 1,
              createdAt: DateTime(2030),
            ),
          ],
          tasks: [task('a')],
        ),
      );
      await rig.start(online: false);
      final invalid = rig.change(
        (s) => s.copyWith(
          boards: s.boards.where((b) => b.id != 'default-board').toList(),
        ),
      );
      expect(await invalid.accepted, isFalse);
      expect(rig.queue.operations, isEmpty);
      expect(rig.queue.projected.boards, hasLength(2));
      rig.queue.dispose();
    },
  );

  test(
    'an older journal checkpoint never replaces a newer verified account cache',
    () async {
      final old = WorkspaceSnapshot.fromJson({
        ...snapshot('Board').copyWith(tasks: [task('a')]).data,
        'revision': 1,
      });
      final rig = Rig(old);
      await rig.start(online: false);
      final edit = rig.change(
        (s) => s.copyWith(
          tasks: [
            s.tasks.single.copyWith(description: 'Local pending description'),
          ],
        ),
      );
      expect(await edit.accepted, isTrue);
      final journal = rig.journal.value;
      rig.queue.dispose();
      final newer = WorkspaceSnapshot.fromJson({
        ...old
            .copyWith(
              tasks: [old.tasks.single.copyWith(name: 'Newer cloud name')],
            )
            .data,
        'revision': 3,
      });
      final resumed = Rig(newer);
      resumed.journal.value = journal;
      await resumed.start(online: false);
      expect(resumed.queue.confirmed.revision, 3);
      expect(resumed.queue.confirmed.tasks.single.name, 'Newer cloud name');
      expect(resumed.queue.projected.tasks.single.name, 'Newer cloud name');
      expect(
        resumed.queue.projected.tasks.single.description,
        'Local pending description',
      );
      resumed.queue.dispose();
    },
  );
  test(
    'an uncovered acknowledgement failure keeps its exact receipt until storage repair',
    () async {
      final journal = AckFailureJournal();
      final rig = Rig(snapshot('Board'), journal: journal);
      rig.intercept = (body) async {
        if (rig.sent.length > 1) {
          expect(jsonEncode(body), jsonEncode(rig.sent.first));
          return rig.cloud;
        }
        return rig.cloud = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        });
      };
      await rig.start();
      final add = rig.change((s) => s.copyWith(tasks: [task('a')]));
      expect(await add.accepted, isTrue);
      await journal.entered.future;
      journal.release.complete();
      expect(await add.result, isTrue);
      await rig.queue.idle;
      expect(rig.queue.storageError, isNotNull);
      expect(rig.queue.operations.single.uncertain, isTrue);
      expect(await rig.queue.repairStorage(), isTrue);
      await rig.queue.idle;
      expect(rig.sent, hasLength(2));
      expect(rig.cloud.tasks.single.id, 'a');
      expect(rig.queue.operations, isEmpty);
      rig.queue.dispose();
    },
  );

  test(
    'failed discard restores the original ordering fence without losing its copy',
    () async {
      final rig = Rig(snapshot('Board'));
      await rig.start(online: false);
      final source = rig.change(
        (s) => s.copyWith(
          weeklyItems: const [WeeklyItem(id: 'i', name: 'Original')],
          weeklyPlacements: const [
            WeeklyPlacement(
              id: 'a',
              itemId: 'i',
              date: '2030-01-01',
              position: 0,
            ),
          ],
        ),
      );
      expect(await source.accepted, isTrue);
      final copy = rig.change(
        (s) => WeeklyData.duplicate(
          s,
          'a',
          false,
          newItemId: 'j',
          newPlacementId: 'b',
        )!,
      );
      expect(await copy.accepted, isTrue);
      rig.intercept = (body) async {
        if (rig.sent.length == 1) {
          throw const ApiException(400, 'invalid', 'Rejected');
        }
        return rig.cloud = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        });
      };
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(await source.result, isFalse);
      expect(await copy.result, isTrue);
      final root = rig.queue.operations.first.id;
      rig.journal.fail = true;
      await rig.queue.discardFailure(root);
      expect(rig.queue.storageError, isNotNull);
      expect(rig.queue.operations.last.settled, isTrue);
      expect(rig.queue.operations.last.failure, isNull);
      expect(
        WeeklyData.day(rig.queue.projected, '2030-01-01').map((p) => p.id),
        ['a', 'b'],
      );
      rig.journal.fail = false;
      expect(await rig.queue.repairStorage(), isTrue);
      expect(await rig.queue.retry(root), isTrue);
      expect(WeeklyData.day(rig.cloud, '2030-01-01').map((p) => p.id), [
        'a',
        'b',
      ]);
      rig.queue.dispose();
    },
  );
  test(
    'legacy import retains existing oversized subject names and lists',
    () async {
      final rig = Rig(snapshot('Existing'));
      await rig.start(online: false);
      final longName = 'Legacy subject '.padRight(80, 'x');
      final source = snapshot('Legacy imported board').copyWith(
        subjects: [
          for (var i = 0; i < 26; i++)
            Subject(
              id: 'legacy-$i',
              boardId: 'default-board',
              name: i == 0 ? longName : 'Subject $i',
              color: 0xff64b5f6,
            ),
        ],
      );
      final imported = WorkspaceSubmission.capture(
        () => rig.queue.enqueueImport(
          'b22247bc-fc6e-43fe-a8bf-5440a7eb07ac',
          source,
        ),
      );
      expect(await imported.accepted, isTrue);
      expect(rig.queue.projected.subjects, hasLength(26));
      expect(rig.queue.projected.subjects.first.name, longName);
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(await imported.result, isTrue);
      expect(rig.cloud.subjects, hasLength(26));
      expect(rig.cloud.subjects.first.name, longName);
      rig.queue.dispose();
    },
  );
  test(
    'acknowledgement flush failure never drops a concurrent accepted command',
    () async {
      final journal = AckFailureJournal();
      final rig = Rig(snapshot('Board'), journal: journal);
      await rig.start();
      final first = rig.change((s) => s.copyWith(tasks: [task('a')]));
      expect(await first.accepted, isTrue);
      await journal.entered.future;
      final later = rig.change(
        (s) => s.copyWith(
          tasks: [
            s.tasks.single.copyWith(name: 'Latest local name'),
            task('b'),
          ],
        ),
      );
      journal.release.complete();
      expect(await first.result, isTrue);
      expect(await later.accepted, isTrue);
      await settleAsync();
      await rig.queue.idle;
      expect(rig.queue.storageError, isNull);
      expect(
        rig.queue.projected.tasks.singleWhere((t) => t.id == 'a').name,
        'Latest local name',
      );
      expect(rig.queue.projected.tasks.any((t) => t.id == 'b'), isTrue);
      expect(rig.queue.operations, isEmpty);
      expect(rig.sent.length, 2);
      final durable = jsonDecode(journal.value!) as Map;
      expect((durable['operations'] as List), isEmpty);
      final savedTasks = ((durable['checkpoint'] as Map)['tasks'] as List)
          .cast<Map>();
      expect(
        savedTasks.singleWhere((t) => t['id'] == 'a')['name'],
        'Latest local name',
      );
      expect(savedTasks.any((t) => t['id'] == 'b'), isTrue);
      rig.queue.dispose();
    },
  );
  test(
    'confirmed independent copy keeps its position behind a failed source across restart and retry',
    () async {
      final rig = Rig(snapshot('Board'));
      await rig.start(online: false);
      final source = rig.change(
        (s) => s.copyWith(
          weeklyItems: const [WeeklyItem(id: 'original', name: 'Original')],
          weeklyPlacements: const [
            WeeklyPlacement(
              id: 'a',
              itemId: 'original',
              date: '2030-01-01',
              position: 0,
            ),
          ],
        ),
      );
      expect(await source.accepted, isTrue);
      final copied = rig.change(
        (s) => WeeklyData.duplicate(
          s,
          'a',
          false,
          newItemId: 'copy',
          newPlacementId: 'b',
        )!,
      );
      expect(await copied.accepted, isTrue);
      rig.intercept = (body) async {
        if (rig.sent.length == 1) {
          throw const ApiException(400, 'invalid', 'Rejected');
        }
        return rig.cloud = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        });
      };
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(await source.result, isFalse);
      expect(await copied.result, isTrue);
      expect(rig.cloud.weeklyPlacements.single.id, 'b');
      expect(
        WeeklyData.day(rig.queue.projected, '2030-01-01').map((p) => p.id),
        ['a', 'b'],
      );
      final failedId = rig.queue.operations.first.id;
      expect(rig.queue.operations.last.settled, isTrue);
      final journal = rig.journal.value;
      rig.queue.dispose();
      final remote = WorkspaceSnapshot.fromJson({
        ...rig.cloud
            .copyWith(
              weeklyItems: [
                rig.cloud.weeklyItems.single.copyWith(name: 'Remote copy name'),
              ],
            )
            .data,
        'revision': rig.cloud.revision + 1,
      });
      final resumed = Rig(remote);
      resumed.journal.value = journal;
      await resumed.start(online: false);
      expect(
        WeeklyData.day(resumed.queue.projected, '2030-01-01').map((p) => p.id),
        ['a', 'b'],
      );
      final retried = WorkspaceSubmission.capture(
        () => resumed.queue.retry(failedId),
      );
      expect(await retried.accepted, isTrue);
      resumed.queue.updateConfirmed(remote, online: true);
      expect(await retried.result, isTrue);
      expect(WeeklyData.day(resumed.cloud, '2030-01-01').map((p) => p.id), [
        'a',
        'b',
      ]);
      expect(
        resumed.cloud.weeklyItems.singleWhere((i) => i.id == 'copy').name,
        'Remote copy name',
      );
      expect(resumed.sent.length, 1);
      expect(resumed.queue.operations, isEmpty);
      resumed.queue.dispose();
    },
  );

  test(
    'a remote overlapping move requires review; explicit review preserves the local order',
    () async {
      final base = snapshot('Board').copyWith(
        weeklyItems: const [WeeklyItem(id: 'i', name: 'Item')],
        weeklyPlacements: [
          for (var i = 0; i < 3; i++)
            WeeklyPlacement(
              id: ['a', 'b', 'c'][i],
              itemId: 'i',
              date: '2030-01-01',
              position: i,
            ),
        ],
      );
      final rig = Rig(base);
      await rig.start(online: false);
      final move = rig.change(
        (s) => WeeklyData.move(s, 'c', '2030-01-01', beforeId: 'a')!,
      );
      expect(await move.accepted, isTrue);
      rig.cloud = WorkspaceSnapshot.fromJson({
        ...WeeklyData.move(base, 'c', '2030-01-01', beforeId: 'b')!.data,
        'revision': 1,
      });
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(await move.result, isFalse);
      expect(rig.sent, isEmpty);
      expect(
        WeeklyData.day(rig.queue.projected, '2030-01-01').map((p) => p.id),
        ['c', 'a', 'b'],
      );
      final review = WorkspaceSubmission.capture(
        () => rig.queue.resolveFailure(rig.queue.operations.first.id),
      );
      expect(await review.accepted, isTrue);
      expect(await review.result, isTrue);
      expect(WeeklyData.day(rig.cloud, '2030-01-01').map((p) => p.id), [
        'c',
        'a',
        'b',
      ]);
      rig.queue.dispose();
    },
  );
  test(
    'failed import and dependent edits repair as one stable-ID import',
    () async {
      final rig = Rig(snapshot('Existing board'));
      await rig.start(online: false);
      final original = task('source-task');
      final source = snapshot('Imported board').copyWith(
        tasks: [original.copyWith(isCompleted: true)],
        weeklyItems: [WeeklyItem.fromTask('source-content', original)],
        weeklyPlacements: const [
          WeeklyPlacement(
            id: 'source-one',
            itemId: 'source-content',
            date: '2030-01-01',
            position: 0,
            isCompleted: true,
          ),
          WeeklyPlacement(
            id: 'source-two',
            itemId: 'source-content',
            date: '2030-01-02',
            position: 0,
          ),
        ],
      );
      const sourceId = 'c76998bc-9fd5-49ba-8494-e70ab1c92b6d';
      final imported = WorkspaceSubmission.capture(
        () => rig.queue.enqueueImport(sourceId, source),
      );
      expect(await imported.accepted, isTrue);
      final taskId = rig.queue.projected.tasks.single.id;
      final placementIds = rig.queue.projected.weeklyPlacements
          .map((p) => p.id)
          .toSet();
      expect(taskId, isNot('source-task'));
      expect(rig.queue.projected.weeklyPlacements.map((p) => p.isCompleted), [
        true,
        false,
      ]);
      final edit = rig.change(
        (s) => s.copyWith(
          tasks: [
            s.tasks.single.copyWith(description: 'Edited while import waits'),
          ],
        ),
      );
      expect(await edit.accepted, isTrue);
      rig.intercept = (body) async {
        if (rig.sent.length == 1) {
          throw const ApiException(
            400,
            'duplicate_name',
            'Choose another name',
          );
        }
        expect(body['preparedImport'], isTrue);
        expect(body['sourceId'], sourceId);
        return rig.cloud = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        });
      };
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(await imported.result, isFalse);
      final fix = rig.change(
        (s) => s.copyWith(
          tasks: [s.tasks.single.copyWith(name: 'Corrected task')],
        ),
      );
      expect(await fix.accepted, isTrue);
      expect(await fix.result, isTrue);
      expect(rig.cloud.boards.length, 2);
      expect(rig.cloud.tasks.single.id, taskId);
      expect(rig.cloud.tasks.single.description, 'Edited while import waits');
      expect(rig.cloud.weeklyPlacements.map((p) => p.id).toSet(), placementIds);
      expect(rig.cloud.weeklyPlacements.map((p) => p.isCompleted), [
        true,
        false,
      ]);
      expect(await edit.result, isFalse);
      rig.queue.dispose();
    },
  );
  test(
    'last-board deletion waits for a failed replacement and joins its repair',
    () async {
      final rig = Rig(snapshot('Board'));
      await rig.start(online: false);
      final add = rig.change(
        (s) => s.copyWith(
          boards: [
            ...s.boards,
            Board.create(id: 'replacement', name: 'Replacement', sortOrder: 1),
          ],
        ),
      );
      expect(await add.accepted, isTrue);
      final remove = rig.change(
        (s) => s.copyWith(
          boards: s.boards.where((b) => b.id != 'default-board').toList(),
          boardTypes: s.boardTypes
              .where((t) => t.boardId != 'default-board')
              .toList(),
        ),
      );
      expect(await remove.accepted, isTrue);
      rig.intercept = (body) async {
        if (rig.sent.length == 1) {
          throw const ApiException(400, 'invalid', 'Rejected');
        }
        return rig.cloud = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        });
      };
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(await add.result, isFalse);
      await settleAsync();
      expect(rig.sent.length, 1);
      expect(
        rig.queue.operations.last.constraintBlockedBy,
        isNotNull,
        reason: jsonEncode(
          rig.queue.operations.map((o) => o.toJson()).toList(),
        ),
      );
      final fix = rig.change(
        (s) => s.copyWith(
          boards: [s.boards.single.copyWith(name: 'Fixed replacement')],
        ),
      );
      expect(await fix.accepted, isTrue);
      expect(await fix.result, isTrue);
      expect(rig.cloud.boards.single.id, 'replacement');
      expect(rig.cloud.boards.single.name, 'Fixed replacement');
      expect(await remove.result, isFalse);
      rig.queue.dispose();
    },
  );

  test(
    'explicit conflict review keeps latest descendants and unrelated cloud fields',
    () async {
      final rig = Rig(snapshot('Board').copyWith(tasks: [task('t')]));
      await rig.start(online: false);
      final a = rig.change(
        (s) =>
            s.copyWith(tasks: [s.tasks.single.copyWith(name: 'First local')]),
      );
      expect(await a.accepted, isTrue);
      final b = rig.change(
        (s) =>
            s.copyWith(tasks: [s.tasks.single.copyWith(name: 'Latest local')]),
      );
      expect(await b.accepted, isTrue);
      rig.cloud = WorkspaceSnapshot.fromJson({
        ...rig.cloud
            .copyWith(
              tasks: [
                task('t').copyWith(
                  name: 'Remote conflict',
                  description: 'Unrelated remote description',
                ),
              ],
            )
            .data,
        'revision': 1,
      });
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(await a.result, isFalse);
      final review = WorkspaceSubmission.capture(
        () => rig.queue.resolveFailure(rig.queue.operations.first.id),
      );
      expect(await review.accepted, isTrue);
      expect(await review.result, isTrue);
      expect(rig.cloud.tasks.single.name, 'Latest local');
      expect(
        rig.cloud.tasks.single.description,
        'Unrelated remote description',
      );
      expect(await b.result, isFalse);
      rig.queue.dispose();
    },
  );
  test(
    'create, edit twice and complete while the creation is in flight',
    () async {
      final rig = Rig(snapshot('Board'));
      final gate = Completer<void>();
      var first = true;
      rig.intercept = (body) async {
        if (first) {
          first = false;
          await gate.future;
        }
        return rig.cloud = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        });
      };
      await rig.start();
      final results = <WorkspaceSubmission>[];
      results.add(rig.change((s) => s.copyWith(tasks: [task('new')])));
      expect(await results.last.accepted, isTrue);
      for (final name in ['second', 'third']) {
        results.add(
          rig.change(
            (s) => s.copyWith(tasks: [s.tasks.single.copyWith(name: name)]),
          ),
        );
        expect(await results.last.accepted, isTrue);
      }
      results.add(
        rig.change(
          (s) =>
              s.copyWith(tasks: [s.tasks.single.copyWith(isCompleted: true)]),
        ),
      );
      expect(await results.last.accepted, isTrue);
      expect(rig.queue.projected.tasks.single.name, 'third');
      expect(rig.queue.projected.tasks.single.isCompleted, isTrue);
      expect(rig.sent.length, 1);
      gate.complete();
      expect(
        await Future.wait(results.map((r) => r.result)),
        everyElement(isTrue),
      );
      expect(rig.cloud.tasks.single.name, 'third');
      expect(jsonDecode(rig.journal.value!)['operations'], isEmpty);
      rig.queue.dispose();
    },
  );

  test(
    'failed parent holds its descendants, independent work never leaks the draft',
    () async {
      final rig = Rig(snapshot('Board'));
      await rig.start(online: false);
      final board = Board.create(
        id: 'local-board',
        name: 'Local',
        sortOrder: 1,
      );
      final parent = rig.change(
        (s) => s.copyWith(boards: [...s.boards, board]),
      );
      expect(await parent.accepted, isTrue);
      final child = rig.change(
        (s) => s.copyWith(tasks: [task('child', board: board.id)]),
      );
      expect(await child.accepted, isTrue);
      final independent = rig.change(
        (s) => s.copyWith(tasks: [...s.tasks, task('independent')]),
      );
      expect(await independent.accepted, isTrue);
      rig.intercept = (body) async {
        if (rig.sent.length == 1) {
          throw const ApiException(400, 'rejected', 'Board rejected');
        }
        return rig.cloud = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        });
      };
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(await parent.result, isFalse);
      expect(await independent.result, isTrue);
      await settleAsync();
      expect(rig.sent.length, 2);
      expect(rig.cloud.tasks.map((t) => t.id), ['independent']);
      expect(rig.cloud.boards.map((b) => b.id), ['default-board']);
      expect(rig.queue.projected.tasks.map((t) => t.id).toSet(), {
        'child',
        'independent',
      });
      expect(rig.queue.operations.last.blockedBy, isNotNull);
      final repaired = rig.change(
        (s) => s.copyWith(
          boards: [
            for (final b in s.boards)
              b.id == board.id ? b.copyWith(name: 'Corrected') : b,
          ],
        ),
      );
      expect(await repaired.accepted, isTrue);
      expect(await repaired.result, isTrue);
      expect(rig.cloud.tasks.map((t) => t.id).toSet(), {
        'child',
        'independent',
      });
      expect(rig.cloud.boards.last.name, 'Corrected');
      expect(
        await child.result,
        isFalse,
      ); // Superseded by the durable repair bundle.
      rig.queue.dispose();
    },
  );

  test(
    'repair retains all earlier unsaved fields and daily completion history',
    () async {
      final original = task('t');
      final base = snapshot('Board').copyWith(
        tasks: [original],
        weeklyItems: [WeeklyItem.fromTask('content', original)],
        weeklyPlacements: const [
          WeeklyPlacement(
            id: 'p',
            itemId: 'content',
            date: '2030-01-01',
            position: 0,
          ),
        ],
      );
      final rig = Rig(base);
      await rig.start(online: false);
      final first = rig.change(
        (s) => s.copyWith(
          tasks: [
            s.tasks.single.copyWith(
              name: 'Draft name',
              description: 'Earlier unsaved description',
              isCompleted: true,
            ),
          ],
        ),
      );
      expect(await first.accepted, isTrue);
      final reopen = rig.change(
        (s) => s.copyWith(tasks: [s.tasks.single.copyWith(isCompleted: false)]),
      );
      expect(await reopen.accepted, isTrue);
      rig.intercept = (body) async {
        if (rig.sent.length == 1) {
          throw const ApiException(400, 'invalid', 'Rejected');
        }
        return rig.cloud = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        });
      };
      rig.queue.updateConfirmed(base, online: true);
      expect(await first.result, isFalse);
      await settleAsync();
      final fix = rig.change(
        (s) => s.copyWith(tasks: [s.tasks.single.copyWith(name: 'Fixed')]),
      );
      expect(await fix.accepted, isTrue);
      expect(await fix.result, isTrue);
      expect(rig.cloud.tasks.single.description, 'Earlier unsaved description');
      expect(rig.cloud.tasks.single.isCompleted, isFalse);
      expect(rig.cloud.weeklyPlacements.single.isCompleted, isTrue);
      rig.queue.dispose();
    },
  );

  test(
    'remote overlapping field stays unresolved while local version remains editable',
    () async {
      final rig = Rig(snapshot('Board').copyWith(tasks: [task('t')]));
      await rig.start(online: false);
      final edit = rig.change(
        (s) => s.copyWith(tasks: [s.tasks.single.copyWith(name: 'Local')]),
      );
      expect(await edit.accepted, isTrue);
      rig.cloud = WorkspaceSnapshot.fromJson({
        ...rig.cloud.copyWith(tasks: [task('t').copyWith(name: 'Remote')]).data,
        'revision': 1,
      });
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(await edit.result, isFalse);
      expect(rig.sent, isEmpty);
      expect(rig.queue.projected.tasks.single.name, 'Local');
      expect(rig.queue.confirmed.tasks.single.name, 'Remote');
      rig.queue.dispose();
    },
  );

  test(
    'semantic reorder retains independent remote insertion and current positions',
    () async {
      final base = snapshot('Board').copyWith(
        weeklyItems: const [WeeklyItem(id: 'i', name: 'Item')],
        weeklyPlacements: [
          for (var i = 0; i < 3; i++)
            WeeklyPlacement(
              id: ['a', 'b', 'c'][i],
              itemId: 'i',
              date: '2030-01-01',
              position: i,
            ),
        ],
      );
      final rig = Rig(base);
      await rig.start(online: false);
      final move = rig.change(
        (s) => WeeklyData.move(s, 'c', '2030-01-01', beforeId: 'a')!,
      );
      expect(await move.accepted, isTrue);
      rig.cloud = WorkspaceSnapshot.fromJson({
        ...base
            .copyWith(
              weeklyPlacements: [
                base.weeklyPlacements[0],
                const WeeklyPlacement(
                  id: 'x',
                  itemId: 'i',
                  date: '2030-01-01',
                  position: 1,
                ),
                base.weeklyPlacements[1].copyWith(position: 2),
                base.weeklyPlacements[2].copyWith(position: 3),
              ],
            )
            .data,
        'revision': 1,
      });
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(await move.result, isTrue);
      expect(WeeklyData.day(rig.cloud, '2030-01-01').map((p) => p.id), [
        'c',
        'a',
        'x',
        'b',
      ]);
      rig.queue.dispose();
    },
  );

  test(
    'offline checkpoint and dependent commands survive process replacement',
    () async {
      final rig = Rig(snapshot('Board'));
      await rig.start(online: false);
      final add = rig.change((s) => s.copyWith(tasks: [task('t')]));
      expect(await add.accepted, isTrue);
      final edit = rig.change(
        (s) => s.copyWith(
          tasks: [s.tasks.single.copyWith(description: 'Saved offline')],
        ),
      );
      expect(await edit.accepted, isTrue);
      rig.queue.dispose();
      final resumed = WorkspaceOutbox(
        owner: 'owner',
        journal: rig.journal,
        initial: const WorkspaceSnapshot(),
        active: () => true,
        onOffline: (_) {},
        readCloud: () async => rig.cloud,
        onConfirmed: (_, _) async {},
        send: (body, _) async => rig.cloud = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        }),
      );
      await resumed.restore();
      expect(resumed.storageError, isNull);
      expect(resumed.projected.tasks.single.description, 'Saved offline');
      resumed.updateConfirmed(rig.cloud, online: true);
      await resumed.idle;
      expect(rig.cloud.tasks.single.description, 'Saved offline');
      expect(resumed.operations, isEmpty);
      resumed.dispose();
    },
  );

  test(
    'durability failure rejects receipt and never sends the unsaved command',
    () async {
      final rig = Rig(snapshot('Board'));
      await rig.start();
      rig.journal.fail = true;
      final add = rig.change((s) => s.copyWith(tasks: [task('draft')]));
      expect(await add.accepted, isFalse);
      await settleAsync();
      expect(rig.sent, isEmpty);
      expect(rig.queue.projected.tasks.single.id, 'draft');
      expect(rig.queue.storageError, isNotNull);
      rig.queue.dispose();
    },
  );

  test(
    'rate limit defers the exact request and permits independent work',
    () async {
      final rig = Rig(snapshot('Board'));
      await rig.start(online: false);
      final a = rig.change((s) => s.copyWith(tasks: [task('a')]));
      expect(await a.accepted, isTrue);
      final b = rig.change((s) => s.copyWith(tasks: [...s.tasks, task('b')]));
      expect(await b.accepted, isTrue);
      rig.intercept = (body) async {
        if (rig.sent.length == 1) {
          throw const ApiException(
            429,
            'rate_limited',
            'Slow down',
            retryAfter: Duration(milliseconds: 60),
          );
        }
        if (body['revision'] != rig.cloud.revision) {
          throw const ApiException(409, 'revision_conflict', 'Conflict');
        }
        return rig.cloud = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        });
      };
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(await b.result, isTrue);
      expect(rig.cloud.tasks.map((t) => t.id), ['b']);
      expect(await a.result, isTrue);
      expect(rig.cloud.tasks.map((t) => t.id).toSet(), {'a', 'b'});
      rig.queue.dispose();
    },
  );

  test(
    'long offline same-task sequence matches its independent reference model',
    () async {
      final rig = Rig(snapshot('Board').copyWith(tasks: [task('t')]));
      await rig.start(online: false);
      var name = 't';
      String? description;
      var complete = false;
      final receipts = <WorkspaceSubmission>[];
      for (var i = 0; i < 120; i++) {
        switch (i % 3) {
          case 0:
            name = 'Name $i';
          case 1:
            description = 'Description $i';
          case 2:
            complete = !complete;
        }
        final expectedName = name,
            expectedDescription = description,
            expectedComplete = complete;
        final action = rig.change(
          (s) => s.copyWith(
            tasks: [
              s.tasks.single.copyWith(
                name: expectedName,
                description: expectedDescription,
                isCompleted: expectedComplete,
              ),
            ],
          ),
        );
        receipts.add(action);
        expect(await action.accepted, isTrue, reason: 'step $i');
        expect(rig.queue.projected.tasks.single.name, name);
        expect(rig.queue.projected.tasks.single.description, description);
        expect(rig.queue.projected.tasks.single.isCompleted, complete);
      }
      rig.queue.updateConfirmed(rig.cloud, online: true);
      expect(
        await Future.wait(receipts.map((r) => r.result)),
        everyElement(isTrue),
      );
      expect(rig.cloud.tasks.single.name, name);
      expect(rig.cloud.tasks.single.description, description);
      expect(rig.cloud.tasks.single.isCompleted, complete);
      expect(rig.cloud.revision, 120);
      rig.queue.dispose();
    },
  );
}
