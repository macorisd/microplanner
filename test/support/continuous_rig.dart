import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:microplanner/core/constants/app_constants.dart';
import 'package:microplanner/core/data/workspace_limits.dart';
import 'package:microplanner/core/data/workspace_outbox.dart';
import 'package:microplanner/core/data/workspace_snapshot.dart';
import 'package:microplanner/core/data/workspace_storage.dart';
import 'package:microplanner/core/data/workspace_submission.dart';
import 'package:microplanner/core/data/workspace_delta.dart';
import 'package:microplanner/features/tasks/data/models/task.dart';
import 'fakes.dart';

class Journal implements WorkspaceJournal {
  String? value;
  bool fail = false;
  @override
  Future<String?> readJournal(String ownerId) async => value;
  @override
  Future<void> writeJournal(String ownerId, String value) async {
    if (fail) throw StateError('disk');
    this.value = value;
  }
}

class AckFailureJournal extends Journal {
  final entered = Completer<void>();
  final release = Completer<void>();
  Future<void> tail = Future.value();
  bool armed = true;
  @override
  Future<void> writeJournal(String ownerId, String value) {
    final write = tail.catchError((Object _) {}).then((_) async {
      final data = jsonDecode(value) as Map;
      if (armed && ((data['checkpoint'] as Map)['revision'] as int) > 0) {
        armed = false;
        entered.complete();
        await release.future;
        throw StateError('acknowledgement flush failed');
      }
      await super.writeJournal(ownerId, value);
    });
    tail = write;
    return write;
  }
}

Task task(String id, {String board = 'default-board'}) => Task.create(
  id: id,
  name: id,
  boardId: board,
  deadline: DateTime(2030),
  type: TaskType.unassigned,
  priority: TaskPriority.low,
);

class Rig {
  final Journal journal;
  late WorkspaceSnapshot cloud;
  late WorkspaceOutbox queue;
  final sent = <Map<String, dynamic>>[];
  Future<WorkspaceSnapshot> Function(Map<String, dynamic>)? intercept;
  Rig(WorkspaceSnapshot base, {Journal? journal})
    : journal = journal ?? Journal() {
    cloud = base;
    queue = WorkspaceOutbox(
      owner: 'owner',
      journal: this.journal,
      initial: base,
      active: () => true,
      onOffline: (_) {},
      readCloud: () async => cloud,
      onConfirmed: (_, _) async {},
      send: (body, _) async {
        sent.add(jsonDecode(jsonEncode(body)) as Map<String, dynamic>);
        if (intercept != null) return intercept!(body);
        final next = WorkspaceSnapshot.fromJson({
          ...body['data'] as Map,
          'revision': (body['revision'] as int) + 1,
        });
        expect(
          WorkspaceLimits.validate(
            next,
            previous: cloud,
            importedBoardIds: body['preparedImport'] == true
                ? {
                    for (final b in next.boards)
                      if (!cloud.boards.any((old) => old.id == b.id)) b.id,
                  }
                : const {},
          ),
          isNull,
        );
        cloud = next;
        return next;
      },
    );
  }
  Future<void> start({bool online = true}) async {
    await queue.restore();
    queue.updateConfirmed(cloud, online: online);
    await settleAsync();
  }

  WorkspaceSubmission change(
    WorkspaceSnapshot Function(WorkspaceSnapshot) reduce,
  ) => WorkspaceSubmission.capture(() {
    final before = queue.projected;
    return queue.enqueue(WorkspaceDelta.between(before, reduce(before)));
  });
}
