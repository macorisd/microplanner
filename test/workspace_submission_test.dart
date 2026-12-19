import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:microplanner/core/data/workspace_submission.dart';

void main() {
  test('each async submission receives only its own durable receipt', () async {
    final firstDisk = Completer<bool>();
    final secondDisk = Completer<bool>();
    final cloud = Completer<bool>();
    final first = WorkspaceSubmission.capture(() async {
      await Future<void>.delayed(Duration.zero);
      WorkspaceSubmission.publish(
        WorkspaceAcceptance(
          id: 'first',
          owner: 'A',
          durable: firstDisk.future,
          active: () => true,
        ),
      );
      return cloud.future;
    });
    final second = WorkspaceSubmission.capture(() {
      WorkspaceSubmission.publish(
        WorkspaceAcceptance(
          id: 'second',
          owner: 'A',
          durable: secondDisk.future,
          active: () => true,
        ),
      );
      return cloud.future;
    });
    var firstAccepted = false;
    unawaited(first.accepted.then((value) => firstAccepted = value));
    secondDisk.complete(true);
    expect(await second.accepted, isTrue);
    expect(firstAccepted, isFalse);
    firstDisk.complete(true);
    expect(await first.accepted, isTrue);
    cloud.complete(false);
    expect(await first.result, isFalse);
    expect(await second.result, isFalse);
  });

  test(
    'failed durability and changed owner cannot be reported accepted',
    () async {
      for (final disk in [false, true]) {
        final submission = WorkspaceSubmission.capture(() {
          WorkspaceSubmission.publish(
            WorkspaceAcceptance(
              id: 'owner-fence',
              owner: 'A',
              durable: Future.value(disk),
              active: () => false,
            ),
          );
          return Future.value(true);
        });
        expect(await submission.accepted, isFalse);
      }
    },
  );

  test('non-workspace callbacks retain their actual result', () async {
    expect(
      await WorkspaceSubmission.capture(() async => true).accepted,
      isTrue,
    );
    expect(
      await WorkspaceSubmission.capture(() async => false).accepted,
      isFalse,
    );
    expect(
      await WorkspaceSubmission.capture(
        () async => throw StateError('failed'),
      ).accepted,
      isFalse,
    );
  });
}
