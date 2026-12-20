import 'dart:async';

/// A receipt belongs to the command issued by this submission, never to an
/// operation discovered by comparing the contents of a shared global queue.
class WorkspaceAcceptance {
  const WorkspaceAcceptance({
    required this.id,
    required this.owner,
    required this.durable,
    required this.active,
  });

  final String id;
  final String owner;
  final Future<bool> durable;
  final bool Function() active;
}

/// Carries the acceptance receipt through existing async domain callbacks.
/// Dart zones preserve this binding across awaits without sharing it with an
/// unrelated form, preference control or background operation.
class WorkspaceSubmission {
  WorkspaceSubmission._(this.result, this.accepted, this._queued);

  static final _scope = Object();
  final Future<bool> result;
  final Future<bool> accepted;
  final bool Function() _queued;
  bool get queued => _queued();

  static WorkspaceSubmission capture(
    Future<bool> Function() action, {
    void Function()? onQueued,
  }) {
    final receipt = Completer<WorkspaceAcceptance>();
    var count = 0;
    Future<bool> invoke() async => action();
    final result = runZoned(
      invoke,
      zoneValues: {
        _scope: (WorkspaceAcceptance value) {
          count++;
          if (!receipt.isCompleted) receipt.complete(value);
          onQueued?.call();
        },
      },
    );
    final finished = result.then<bool>((saved) async {
      if (!receipt.isCompleted) return saved;
      final value = await receipt.future;
      return count == 1 && await value.durable && value.active();
    }, onError: (Object _) => false);
    final locallyAccepted = receipt.future.then<bool>((value) async {
      final saved = await value.durable;
      return saved && count == 1 && value.active();
    });
    return WorkspaceSubmission._(
      result,
      Future.any([locallyAccepted, finished]),
      () => count != 0,
    );
  }

  static void publish(WorkspaceAcceptance receipt) {
    final accept = Zone.current[_scope];
    if (accept is void Function(WorkspaceAcceptance)) accept(receipt);
  }
}
