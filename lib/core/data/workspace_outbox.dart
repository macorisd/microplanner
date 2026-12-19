import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'api_client.dart';
import 'workspace_delta.dart';
import 'workspace_operation.dart';
import 'workspace_snapshot.dart';
import 'workspace_storage.dart';
import 'workspace_submission.dart';
import 'workspace_intent.dart';
import 'workspace_import.dart';
import 'workspace_limits.dart';

/// Serializes durable intents for one account, while keeping uncertain requests
/// intact until a retry can establish whether the server committed them.
class WorkspaceOutbox extends ChangeNotifier {
  final String owner;
  final WorkspaceJournal journal;
  final Future<WorkspaceSnapshot> Function() readCloud;
  final Future<WorkspaceSnapshot> Function(
    Map<String, dynamic> body,
    String? sourceId,
  )
  send;
  final bool Function() active;
  final bool Function()? canSend;
  final void Function(String message) onOffline;
  final Future<void> Function(
    WorkspaceSnapshot snapshot,
    WorkspaceOperation? operation,
  )
  onConfirmed;
  WorkspaceSnapshot _confirmed;
  final _operations = <WorkspaceOperation>[];
  final _results = <String, Completer<bool>>{};
  final _durability = <String, Future<bool>>{};
  bool _alive = true;
  bool _working = false;
  Completer<void>? _idle;
  bool _online = false;
  String? rejection;
  Timer? _retryTimer;
  String? storageError;
  bool _unreadable = false;
  Set<String>? _pendingTaskIds;
  Set<String>? _pendingBoardIds;
  WorkspaceSnapshot? _projected;
  bool _restored = false;
  bool _restoredCheckpoint = false;
  int _localSequence = 0;
  int _commandSequence = 0;
  int _lastDurableSequence = 0;
  Future<void> _journalTail = Future.value();
  Future<void> _latestWrite = Future.value();
  static const maxOperations = 13300;
  static const maxJournalBytes = 64 * 1024 * 1024;
  WorkspaceSnapshot get confirmed => _confirmed;
  bool get ready => _restored && storageError == null;
  bool get hasCheckpoint => _restoredCheckpoint;
  bool get canRecoverPrevious =>
      _unreadable && journal is WorkspaceJournalRecovery;

  void _invalidate() {
    _pendingTaskIds = null;
    _pendingBoardIds = null;
    _projected = null;
  }

  @override
  void notifyListeners() => _notifyWithProjection(null);

  void _notifyWithProjection(WorkspaceSnapshot? value) {
    _invalidate();
    _projected = value;
    super.notifyListeners();
  }

  void _storageFailed() {
    if (!_valid) return;
    storageError =
        'Pending actions could not be stored. Review them before closing the app.';
    for (final operation in _operations) {
      if (!operation.settled &&
          operation.request == null &&
          operation.failure == null) {
        operation.failure = 'This action could not be stored on this device.';
        _finish(operation, false);
      }
    }
    notifyListeners();
  }

  void _persistAcceptance(WorkspaceOperation operation) {
    final saved = _persist().then(
      (_) => true,
      onError: (Object _) {
        _storageFailed();
        return false;
      },
    );
    _durability[operation.id] = saved;
    if (operation.failure == null) {
      WorkspaceSubmission.publish(
        WorkspaceAcceptance(
          id: operation.id,
          owner: owner,
          durable: saved,
          active: () => _valid,
        ),
      );
    }
  }

  /// An action is accepted only after its encrypted journal write completes.
  Future<bool> durable(String id) => _durability[id] ?? Future.value(false);

  WorkspaceOutbox({
    required this.owner,
    required this.journal,
    required this.readCloud,
    required this.send,
    required this.active,
    this.canSend,
    required this.onOffline,
    required this.onConfirmed,
    required WorkspaceSnapshot initial,
  }) : _confirmed = initial.schemaVersion < 2 ? initial.upgraded() : initial;

  List<WorkspaceOperation> get operations => List.unmodifiable(_operations);
  bool get working => _working;
  Future<void> get idle => _idle?.future ?? Future<void>.value();
  bool get hasPending => _operations.any(
    (operation) =>
        !operation.settled &&
        operation.failure == null &&
        operation.blockedBy == null,
  );
  bool get hasFailures =>
      _operations.any((operation) => operation.failure != null);
  bool get hasPendingBoardReorder => _operations.any(
    (operation) => operation.failure == null && operation.delta.reordersBoards,
  );
  bool get waitingForConnection => hasPending && !_online;
  bool get _valid => _alive && active();

  Set<String> get pendingTaskIds => _pendingTaskIds ??= Set.unmodifiable({
    for (final operation in _operations)
      for (final item in operation.delta.items)
        if (item.kind == 'tasks') item.id,
  });

  Set<String> get pendingBoardIds => _pendingBoardIds ??= Set.unmodifiable({
    for (final operation in _operations)
      if (operation.failure == null) ...operation.delta.savingBoardIds,
  });

  WorkspaceSnapshot get projected {
    if (_projected != null) return _projected!;
    var value = _confirmed;
    for (final operation in _operations) {
      if (operation.settled) {
        final rows = WorkspaceIntent.rows(value);
        final orders = operation.ordering.where((o) {
          final row = rows['${o.kind}:${o.id}'];
          return row != null && (o.kind == 'boards' || row['date'] == o.date);
        }).toList();
        value =
            WorkspaceIntent.compile(
              value,
              const WorkspaceDelta([]),
              orders,
              draft: true,
              completeCreatedTasks: false,
            ) ??
            value;
        continue;
      }
      if (!operation.semanticOrdering) {
        value = WorkspaceIntent.project(
          value,
          operation.delta,
          operation.context,
        );
        continue;
      }
      final hydrated = WorkspaceIntent.project(
        value,
        const WorkspaceDelta([]),
        operation.context,
      );
      value =
          WorkspaceIntent.compile(
            hydrated,
            operation.delta,
            operation.ordering,
            draft: true,
            completeCreatedTasks: operation.sourceId == null,
          ) ??
          WorkspaceIntent.project(hydrated, operation.delta, const []);
    }
    return _projected = value;
  }

  Future<void> restore() async {
    try {
      final raw = await journal.readJournal(owner);
      if (!_valid || raw == null) return;
      if (utf8.encode(raw).length > maxJournalBytes) {
        throw const FormatException(
          'Operation journal exceeds its storage limit',
        );
      }
      final data = jsonDecode(raw);
      WorkspaceSnapshot? checkpoint;
      if (data is! Map ||
          ![1, 2].contains(data['version']) ||
          data['operations'] is! List ||
          (data['operations'] as List).length > 13300) {
        throw const FormatException('Invalid operation journal');
      }
      if (data['version'] == 2) {
        if (data['owner'] != owner ||
            data['checkpoint'] is! Map ||
            data['sequence'] is! int ||
            (data['sequence'] as int) < 0) {
          throw const FormatException('Invalid workspace checkpoint');
        }
        checkpoint = WorkspaceSnapshot.fromJson(
          Map<String, dynamic>.from(data['checkpoint'] as Map),
        );
        if (WorkspaceLimits.validate(checkpoint, previous: checkpoint) !=
            null) {
          throw const FormatException('Invalid workspace checkpoint data');
        }
      }
      final restored = (data['operations'] as List)
          .map(
            (value) => WorkspaceOperation.fromJson(
              Map<String, dynamic>.from(value as Map),
            ),
          )
          .toList();
      final ids = <String>{};
      var commandSequence = 0;
      for (final operation in restored) {
        if (operation.sequence == 0) {
          operation.sequence = ++commandSequence;
        } else if (operation.sequence <= commandSequence) {
          throw const FormatException('Invalid command sequence');
        } else {
          commandSequence = operation.sequence;
        }
        final request = operation.request;
        if (operation.id.isEmpty ||
            operation.id.length > 150 ||
            operation.sequence < 0 ||
            !ids.add(operation.id) ||
            operation.conflicts < 0 ||
            (operation.sourceId == null) != (operation.importData == null) ||
            (operation.sourceId == null &&
                operation.delta.items.isEmpty &&
                !operation.settled) ||
            (operation.settled &&
                (operation.delta.items.isNotEmpty ||
                    operation.request != null ||
                    operation.uncertain ||
                    operation.failure != null ||
                    operation.sourceId != null)) ||
            (request != null &&
                (request['operationId'] != operation.id ||
                    request['revision'] is! int ||
                    (request['revision'] as int) < 0 ||
                    request['data'] is! Map ||
                    request['sourceId'] != operation.sourceId))) {
          throw const FormatException('Invalid saved operation');
        }
        if (operation.importIds case final ids?) {
          final source = operation.importData!;
          final keys = <String>{
            for (final kind in WorkspaceImport.kinds)
              for (final row in source[kind] as List? ?? const [])
                '$kind:${row['id']}',
          };
          if (ids.length != keys.length ||
              !keys.every(ids.containsKey) ||
              ids.values.toSet().length != ids.length ||
              ids.values.any((id) => !RegExp(r'^[\w-]{1,150}$').hasMatch(id))) {
            throw const FormatException('Invalid saved import identities');
          }
        }
        if (operation.dependencies.any(
          (id) => !ids.contains(id) || id == operation.id,
        )) {
          throw const FormatException('Invalid action dependency');
        }
        // Legacy journals did not allow overlapping writes. Dependencies can
        // still arise from a newly created parent; reconstruct those edges.
        if (data['version'] == 1) {
          for (final prior in restored.takeWhile((p) => p.id != operation.id)) {
            if (WorkspaceIntent.dependsOn(operation.delta, prior.delta)) {
              operation.dependencies.add(prior.id);
            }
          }
        }
      }
      if (!_valid) return;
      final savedSequence = data['commandSequence'];
      if (savedSequence != null &&
          (savedSequence is! int || savedSequence < commandSequence)) {
        throw const FormatException('Invalid command sequence checkpoint');
      }
      if (checkpoint != null) {
        if (checkpoint.revision > _confirmed.revision ||
            checkpoint.revision == _confirmed.revision &&
                checkpoint.schemaVersion >= _confirmed.schemaVersion) {
          _confirmed = checkpoint;
        }
        _localSequence = data['sequence'] as int;
        _restoredCheckpoint = checkpoint.boards.isNotEmpty;
      }
      _commandSequence = savedSequence as int? ?? commandSequence;
      for (final operation in restored) {
        // A recorded request may have reached the server before process death.
        if (operation.request != null && operation.failure == null) {
          operation.uncertain = true;
        }
      }
      _operations.addAll(restored);
      notifyListeners();
    } catch (_) {
      if (_valid) {
        _unreadable = true;
        storageError =
            'Pending actions could not be read. Their local copy was kept.';
        notifyListeners();
      }
    } finally {
      if (_valid) _restored = true;
    }
  }

  Future<bool> repairStorage() async {
    if (!_valid) return false;
    if (storageError == null) return true;
    if (_unreadable) {
      storageError = null;
      _unreadable = false;
      await restore();
      if (!_valid || storageError != null) return false;
    } else {
      try {
        await _persist();
      } catch (_) {
        _storageFailed();
        return false;
      }
      if (!_valid) return false;
      storageError = null;
    }
    notifyListeners();
    if (_online) unawaited(_pump());
    return true;
  }

  Future<bool> recoverPrevious() async {
    final storage = journal;
    if (!_valid ||
        !canRecoverPrevious ||
        storage is! WorkspaceJournalRecovery) {
      return false;
    }
    try {
      if (!await (storage as WorkspaceJournalRecovery).restorePreviousJournal(
            owner,
          ) ||
          !_valid) {
        return false;
      }
      storageError = null;
      _unreadable = false;
      await restore();
      if (!_valid || storageError != null) return false;
      notifyListeners();
      if (_online) unawaited(_pump());
      return true;
    } catch (_) {
      _storageFailed();
      return false;
    }
  }

  void updateConfirmed(WorkspaceSnapshot snapshot, {required bool online}) {
    if (!_valid) return;
    if (snapshot.schemaVersion < 2) snapshot = snapshot.upgraded();
    if (snapshot.revision >= _confirmed.revision) _confirmed = snapshot;
    _invalidate();
    _online = online;
    notifyListeners();
    if (online) unawaited(_pump());
  }

  Future<bool> enqueue(WorkspaceDelta delta) {
    if (!_valid || storageError != null || delta.items.isEmpty) {
      return Future.value(false);
    }
    final before = projected;
    final strictNext = delta.apply(before, validate: false);
    final next = strictNext ?? delta.apply(before, draft: true);
    if (next == null) {
      return _reject(
        'This item changed while the editor was open. Your draft is kept. Review the latest version before saving.',
      );
    }
    final invalid = WorkspaceLimits.validate(
      next,
      previous: before,
      local: true,
    );
    if (invalid != null) return _reject('$invalid Your draft is kept.');
    {
      // Capture derived daily history at acceptance. A later reopen, retry or
      // bundle repair must never erase the earlier day's completed work.
      final effects = {
        for (final item in WorkspaceDelta.between(before, next).items)
          if (item.kind == 'weeklyPlacements') item.key: item,
      };
      final written = delta.items.map((item) => item.key).toSet();
      delta = WorkspaceDelta([
        for (final item in delta.items)
          if (item.kind == 'weeklyPlacements' &&
              item.after != null &&
              effects[item.key]?.after != null)
            WorkspaceDeltaItem(item.kind, item.id, item.before, {
              ...item.after!,
              'isCompleted': effects[item.key]!.after!['isCompleted'],
            })
          else
            item,
        for (final item in effects.values)
          if (!written.contains(item.key)) item,
      ]);
    }
    // Saving an editable rejected draft carries the entire unresolved bundle,
    // including fields from an earlier form, rather than only the newest fix.
    final repairs = <WorkspaceOperation>{};
    final touched = delta.items.map((item) => item.key).toSet();
    final indexed = {for (final op in _operations) op.id: op};
    final repairability = <String, bool>{};
    bool repairableBranch(WorkspaceOperation candidate) =>
        repairability.putIfAbsent(candidate.id, () {
          var hasRejectedAncestor = false;
          final visited = <String>{};
          final pending = [candidate];
          while (pending.isNotEmpty) {
            final prior = pending.removeLast();
            if (!visited.add(prior.id)) continue;
            if (prior.uncertain) return false;
            if (prior.failure != null) {
              if ((prior.sourceId != null && prior.importIds == null) ||
                  const {
                    'revision_conflict',
                    'local_conflict',
                    'dependency_discarded',
                    'already_imported',
                    'operation_id_reused',
                  }.contains(prior.failureCode)) {
                return false;
              }
              hasRejectedAncestor = true;
            }
            for (final id in {
              ...prior.dependencies,
              if (prior.constraintBlockedBy != null) prior.constraintBlockedBy!,
            }) {
              final parent = indexed[id];
              if (parent != null) pending.add(parent);
            }
          }
          return hasRejectedAncestor;
        });
    // A normal causal wait is not a failure. Never supersede its command or
    // complete its original caller with false when another edit arrives.
    if (hasFailures) {
      for (final prior in _operations) {
        if (prior.request == null &&
            repairableBranch(prior) &&
            prior.delta.items.any((item) => touched.contains(item.key))) {
          repairs.add(prior);
        }
      }
    }
    if (repairs.isNotEmpty) {
      var expanded = true;
      while (expanded) {
        expanded = false;
        for (final prior in _operations) {
          if (!repairs.contains(prior) &&
              prior.request == null &&
              repairableBranch(prior) &&
              (repairs.any((p) => p.dependencies.contains(prior.id)) ||
                  repairs.any((p) => prior.constraintBlockedBy == p.id) ||
                  prior.dependencies.any(
                    (id) => repairs.any((p) => p.id == id),
                  ))) {
            repairs.add(prior);
            expanded = true;
          }
        }
      }
      delta = _compose([
        for (final prior in _operations)
          if (repairs.contains(prior)) prior.delta,
        delta,
      ]);
    }
    if (_operations.length - repairs.length >= maxOperations) {
      return _reject(
        'The saved action queue is full. Sync or resolve existing actions before adding more. Your draft is kept.',
      );
    }
    final orders = WorkspaceIntent.ordering(before, next, delta);
    final operation = WorkspaceOperation(
      id: const Uuid().v4(),
      delta: delta,
      createdAt: DateTime.now(),
      context: WorkspaceIntent.context(before, delta),
      ordering: orders,
      sourceId: repairs.where((o) => o.sourceId != null).firstOrNull?.sourceId,
      importData: repairs
          .where((o) => o.sourceId != null)
          .firstOrNull
          ?.importData,
      importIds: repairs
          .where((o) => o.sourceId != null)
          .firstOrNull
          ?.importIds,
      dependencies: {
        for (final previous in _operations)
          if (!repairs.contains(previous) &&
              WorkspaceIntent.dependsOn(
                delta,
                previous.delta,
                laterOrder: orders,
                earlierOrder: previous.semanticOrdering
                    ? previous.ordering
                    : null,
              ))
            previous.id,
      },
    );
    operation.ordering = [
      for (final prior in _operations)
        if (repairs.contains(prior)) ...prior.ordering,
      ...orders,
    ];
    if (strictNext == null) {
      // A stale editor's valid draft is recoverable, but cannot overwrite a
      // genuinely overlapping change without the user's explicit review.
      if (!_fits(operation)) {
        return _reject(
          'The saved action queue is full. Your draft is kept in the editor.',
        );
      }
      operation.failure =
          'This item changed elsewhere. Review the saved draft.';
      operation.failureCode = 'local_conflict';
      operation.sequence = ++_commandSequence;
      _operations.add(operation);
      notifyListeners();
      _persistAcceptance(operation);
      return Future.value(false);
    }
    if (repairs.isNotEmpty) {
      final old = _operations.toList();
      _operations.removeWhere(repairs.contains);
      // The replacement is persisted atomically with removing the old drafts.
      // Rejection before persistence restores the original recovery records.
      if (!_fits(operation)) {
        _operations
          ..clear()
          ..addAll(old);
        return Future.value(false);
      }
      for (final prior in repairs) {
        _finish(prior, false);
      }
    }
    return _accept(operation, projection: repairs.isEmpty ? next : null);
  }

  static WorkspaceDelta _compose(List<WorkspaceDelta> deltas) {
    final combined = <String, WorkspaceDeltaItem>{};
    for (final delta in deltas) {
      for (final item in WorkspaceIntent.semanticDelta(delta).items) {
        final first = combined[item.key];
        if (first == null) {
          combined[item.key] = item;
          continue;
        }
        Map<String, dynamic>? after = item.after;
        if (first.after != null &&
            item.before != null &&
            item.after != null &&
            !item.fields.contains('*')) {
          after = Map.of(first.after!);
          for (final key in item.fields) {
            if (item.after!.containsKey(key)) {
              after[key] = item.after![key];
            } else {
              after.remove(key);
            }
          }
        }
        if (first.before == null && after == null) {
          combined.remove(item.key);
        } else {
          combined[item.key] = WorkspaceDeltaItem(
            item.kind,
            item.id,
            first.before,
            after,
          );
        }
      }
    }
    return WorkspaceDelta(combined.values.toList());
  }

  bool _fits(
    WorkspaceOperation operation, {
    List<WorkspaceOperation> excluding = const [],
  }) =>
      utf8
          .encode(
            jsonEncode({
              'checkpoint': _confirmed.toJson(),
              'version': 2,
              'owner': owner,
              'sequence': _localSequence + 1,
              'commandSequence': _commandSequence + 1,
              'operations': [
                ..._operations.where((o) => !excluding.contains(o)),
                operation,
              ].map((o) => o.toJson()).toList(),
            }),
          )
          .length <=
      // Leave space for the exact in-flight body and its next confirmed copy.
      maxJournalBytes - 2 * WorkspaceLimits.bytes;

  Future<bool> _reject(String message) {
    rejection = message;
    if (_valid) notifyListeners();
    return Future.value(false);
  }

  Future<bool> enqueueImport(String sourceId, WorkspaceSnapshot data) {
    if (!_valid ||
        storageError != null ||
        _operations.any(
          (item) => item.sourceId == sourceId && item.failure == null,
        )) {
      return Future.value(false);
    }
    final source = WorkspaceImport.source(data);
    final ids = WorkspaceImport.allocate(source);
    final before = projected;
    final next = WorkspaceImport.merge(before, source, ids);
    final importedBoards = {
      for (final entry in ids.entries)
        if (entry.key.startsWith('boards:')) entry.value,
    };
    final invalid = WorkspaceLimits.validate(
      next,
      previous: before,
      importedBoardIds: importedBoards,
      local: true,
    );
    if (invalid != null) {
      return _reject('$invalid The original local copy is kept.');
    }
    if (_operations.length >= maxOperations) {
      return _reject(
        'The saved action queue is full. Sync or resolve existing actions before importing.',
      );
    }
    final delta = WorkspaceDelta.between(before, next);
    return _accept(
      WorkspaceOperation(
        id: const Uuid().v4(),
        delta: delta,
        createdAt: DateTime.now(),
        sourceId: sourceId,
        importData: source.data,
        importIds: ids,
        dependencies: {
          for (final prior in _operations)
            if (WorkspaceIntent.dependsOn(delta, prior.delta)) prior.id,
        },
      ),
    );
  }

  Future<bool> _accept(
    WorkspaceOperation operation, {
    WorkspaceSnapshot? projection,
  }) {
    if (operation.sequence == 0) operation.sequence = ++_commandSequence;
    // Refuse capacity growth before publishing or exposing a new local draft.
    if (!_fits(operation)) {
      return _reject(
        'The saved action queue is full. Sync or resolve existing actions before adding more. Your draft is kept.',
      );
    }
    rejection = null;
    final result = Completer<bool>();
    _operations.add(operation);
    _results[operation.id] = result;
    _notifyWithProjection(projection);
    // Persist every acceptance, including those queued behind a slow request.
    _persistAcceptance(operation);
    unawaited(_pump());
    return result.future;
  }

  Future<bool> retry(String id) {
    final operation = _operations.where((item) => item.id == id).firstOrNull;
    if (!_valid ||
        operation == null ||
        operation.failure == null ||
        storageError != null ||
        operation.uncertain) {
      return Future.value(false);
    }
    operation.failure = null;
    operation.request = null;
    operation.uncertain = false;
    operation.conflicts = 0;
    operation.failureCode = null;
    operation.blockedBy = null;
    final result = Completer<bool>();
    _results[id] = result;
    notifyListeners();
    _persistAcceptance(operation);
    unawaited(_pump());
    return result.future;
  }

  /// Replace a definitively failed intent only after the user reviews its draft.
  /// The journal persists the replacement before the writer can transmit it.
  Future<bool> replaceFailure(String id, WorkspaceDelta replacement) {
    final operation = _operations.where((item) => item.id == id).firstOrNull;
    if (!_valid ||
        storageError != null ||
        operation?.failure == null ||
        replacement.items.isEmpty ||
        operation!.uncertain) {
      return Future.value(false);
    }
    operation.delta = replacement;
    final next = replacement.apply(_confirmed);
    operation.ordering = next == null
        ? []
        : WorkspaceIntent.ordering(_confirmed, next, replacement);
    operation.failure = null;
    operation.request = null;
    operation.uncertain = false;
    operation.conflicts = 0;
    operation.failureCode = null;
    operation.blockedBy = null;
    final result = Completer<bool>();
    _results[id] = result;
    notifyListeners();
    _persistAcceptance(operation);
    unawaited(_pump());
    return result.future;
  }

  List<WorkspaceOperation> recoveryGroup(String id) {
    final selected = <String>{id};
    var changed = true;
    while (changed) {
      changed = false;
      for (final operation in _operations) {
        if (!selected.contains(operation.id) &&
            (operation.dependencies.any(selected.contains) ||
                selected.contains(operation.constraintBlockedBy))) {
          selected.add(operation.id);
          changed = true;
        }
      }
    }
    return _operations.where((o) => selected.contains(o.id)).toList();
  }

  /// Explicit conflict review is the only path that changes the cloud
  /// preconditions of a rejected intent. It preserves the entire latest group.
  Future<bool> resolveFailure(
    String id, {
    bool restoreMissing = false,
    Map<String, Map<String, dynamic>> edits = const {},
  }) {
    final group = recoveryGroup(id);
    if (!_valid ||
        storageError != null ||
        group.isEmpty ||
        group.first.failure == null ||
        group.any(
          (o) =>
              o.uncertain ||
              o.request != null ||
              (o.sourceId != null &&
                  (o.importIds == null || o.failureCode == 'already_imported')),
        )) {
      return Future.value(false);
    }
    final combined = _compose(group.map((o) => o.delta).toList());
    final cloud = WorkspaceIntent.rows(_confirmed);
    final replacement = <WorkspaceDeltaItem>[];
    if (restoreMissing) {
      final written = combined.items.map((i) => i.key).toSet();
      final context = {
        for (final op in group)
          for (final row in op.context) row.key: row,
      };
      for (final row in context.values) {
        if (!cloud.containsKey(row.key) && !written.contains(row.key)) {
          replacement.add(row);
        }
      }
    }
    for (final item in combined.items) {
      final current = cloud[item.key];
      if (item.after == null) {
        if (current != null) {
          replacement.add(
            WorkspaceDeltaItem(item.kind, item.id, current, null),
          );
        }
        continue;
      }
      // An unrelated object with a colliding creation ID is never overwritten.
      if (item.before == null &&
          current != null &&
          !WorkspaceDelta.equal(current, item.after)) {
        return Future.value(false);
      }
      if (current == null && item.before != null && !restoreMissing) {
        return Future.value(false);
      }
      final after =
          current == null || item.before == null || item.fields.contains('*')
          ? Map<String, dynamic>.of(item.after!)
          : Map<String, dynamic>.of(current);
      if (current != null &&
          item.before != null &&
          !item.fields.contains('*')) {
        for (final field in item.fields) {
          if (item.after!.containsKey(field)) {
            after[field] = item.after![field];
          } else {
            after.remove(field);
          }
        }
      }
      final edited = edits[item.key];
      if (edited != null) {
        for (final field in [
          'name',
          'description',
          'priorityIndex',
          'isCompleted',
          'color',
          'deadline',
          'typeIndex',
          'typeId',
          'subjectId',
          'reminderMinutes',
        ]) {
          if (edited.containsKey(field) && after.containsKey(field)) {
            after[field] = edited[field];
          }
        }
      }
      replacement.add(WorkspaceDeltaItem(item.kind, item.id, current, after));
    }
    final delta = WorkspaceDelta(replacement);
    final remaining = {...cloud.keys};
    for (final item in delta.items) {
      if (item.after == null) {
        remaining.remove(item.key);
      } else {
        remaining.add(item.key);
      }
    }
    final order = [
      for (final operation in group)
        for (final saved in operation.ordering)
          if (remaining.contains('${saved.kind}:${saved.id}') &&
              (!operation.settled || _activeSettledOrder(saved)))
            WorkspaceOrder(saved.kind, saved.id, saved.date, saved.successors),
    ];
    final importing = group.where((o) => o.sourceId != null).firstOrNull;
    final next = WorkspaceIntent.compile(
      _confirmed,
      delta,
      order,
      completeCreatedTasks: importing == null,
      importedBoardIds: importing == null
          ? const {}
          : _importedBoards(importing),
    );
    if (next == null) return Future.value(false);
    final ids = group.map((o) => o.id).toSet();
    final operation = WorkspaceOperation(
      id: const Uuid().v4(),
      delta: delta,
      createdAt: DateTime.now(),
      ordering: order,
      sourceId: importing?.sourceId,
      importData: importing?.importData,
      importIds: importing?.importIds,
      context: WorkspaceIntent.context(_confirmed, delta),
      dependencies: {for (final op in group) ...op.dependencies}
        ..removeAll(ids),
    );
    if (!_fits(operation, excluding: group)) return Future.value(false);
    for (final old in group) {
      _operations.remove(old);
      _finish(old, false);
    }
    return _accept(operation);
  }

  Future<void> discardFailure(String id) async {
    final operation = _operations.where((item) => item.id == id).firstOrNull;
    if (!_valid || operation?.failure == null || operation!.uncertain) return;
    final index = _operations.indexOf(operation);
    final fences = [
      for (final op in _operations)
        if (op.settled) WorkspaceOperation.fromJson(op.toJson()),
    ];
    final previous = {
      for (final op in _operations)
        op.id: (
          failure: op.failure,
          code: op.failureCode,
          blockedBy: op.blockedBy,
          dependencies: Set<String>.of(op.dependencies),
        ),
    };
    final discarded = <WorkspaceOperation>[];
    _operations.removeAt(index);
    for (final dependent in _operations) {
      if (dependent.dependencies.remove(id)) {
        if (dependent.settled) continue;
        dependent.blockedBy = 'discarded:$id';
        dependent.failureCode = 'dependency_discarded';
        dependent.failure =
            'A required action was discarded. Edit this saved draft to choose an available destination.';
        discarded.add(dependent);
      }
    }
    _pruneSettled();
    try {
      await _persist();
    } catch (_) {
      _insertBySequence(operation);
      for (final fence in fences) {
        final existing = _operations.where((o) => o.id == fence.id).firstOrNull;
        if (existing == null) {
          _insertBySequence(fence);
        } else {
          existing.dependencies.addAll(
            fence.dependencies.where(
              (id) => _operations.any((o) => o.id == id),
            ),
          );
        }
      }
      for (final dependent in discarded) {
        if (!_operations.contains(dependent) ||
            dependent.blockedBy != 'discarded:$id') {
          continue;
        }
        final saved = previous[dependent.id]!;
        dependent.failure = saved.failure;
        dependent.failureCode = saved.code;
        dependent.blockedBy = saved.blockedBy;
        dependent.dependencies = saved.dependencies;
      }
      _storageFailed();
      return;
    }
    for (final dependent in discarded) {
      _finish(dependent, false);
    }
    if (_valid) notifyListeners();
  }

  void _insertBySequence(WorkspaceOperation operation) {
    if (_operations.any((o) => o.id == operation.id)) return;
    final before = _operations.indexWhere(
      (o) => o.sequence > operation.sequence,
    );
    _operations.insert(before < 0 ? _operations.length : before, operation);
  }

  Future<void> _persist() {
    final sequence = ++_localSequence;
    final encoded = jsonEncode({
      'version': 2,
      'owner': owner,
      'checkpoint': _confirmed.toJson(),
      'sequence': sequence,
      'commandSequence': _commandSequence,
      'operations': _operations.map((operation) => operation.toJson()).toList(),
    });
    if (utf8.encode(encoded).length > maxJournalBytes) {
      return Future.error(StateError('The durable journal is full'));
    }
    final write = _journalTail
        .catchError((Object _) {})
        .then((_) => journal.writeJournal(owner, encoded));
    _journalTail = write;
    final Future<void> observed = write.then<void>((_) {
      if (sequence > _lastDurableSequence) _lastDurableSequence = sequence;
    });
    _latestWrite = observed;
    return () async {
      try {
        await observed;
      } catch (error, stack) {
        var attempted = observed;
        // A later complete envelope includes the earlier accepted state (or
        // its explicit successor). Its successful flush is a valid receipt too.
        while (_lastDurableSequence < sequence) {
          final latest = _latestWrite;
          if (identical(attempted, latest)) {
            Error.throwWithStackTrace(error, stack);
          }
          attempted = latest;
          try {
            await latest;
          } catch (_) {
            /* Check for a newer covering write. */
          }
        }
      }
    }();
  }

  void _finish(WorkspaceOperation operation, bool value) {
    final result = _results.remove(operation.id);
    _durability.remove(operation.id);
    if (result != null && !result.isCompleted) result.complete(value);
  }

  Future<void> _pump() async {
    if (!_valid || !_online || _working || storageError != null) return;
    _working = true;
    final idle = _idle = Completer<void>();
    try {
      // Make accepted work durable even when the server is temporarily offline.
      await _persist();
      while (_valid &&
          _online &&
          storageError == null &&
          (canSend?.call() ?? true)) {
        _updateBlocked();
        final uncertain = _operations
            .where((item) => item.uncertain)
            .firstOrNull;
        final eligible = uncertain == null ? _operations : [uncertain];
        final operation = eligible
            .where(
              (item) =>
                  !item.settled &&
                  item.failure == null &&
                  item.blockedBy == null &&
                  (item.retryAt == null ||
                      !item.retryAt!.isAfter(DateTime.now())),
            )
            .firstOrNull;
        if (operation == null) break;
        if (operation.request == null) {
          final next = operation.sourceId == null || operation.importIds != null
              ? _compile(operation)
              : _confirmed;
          if (next == null) {
            _markCompileFailure(operation);
            await _persist();
            if (_valid) notifyListeners();
            continue;
          }
          operation.request = {
            'revision': _confirmed.revision,
            'operationId': operation.id,
            'data': operation.sourceId != null && operation.importIds == null
                ? operation.importData
                : next.data,
            if (operation.sourceId != null) 'sourceId': operation.sourceId,
            if (operation.importIds != null) 'preparedImport': true,
          };
          await _persist(); // Record the exact payload before it can reach the server.
        }
        if (!_valid || storageError != null) break;
        try {
          final result = await send(operation.request!, operation.sourceId);
          if (!_valid) break;
          if (result.revision >= _confirmed.revision) _confirmed = result;
          _invalidate();
          final index = _operations.indexOf(operation);
          final predecessors = _operations
              .take(index)
              .where(
                (op) => !op.settled && _affectsOrdering(op, operation.ordering),
              )
              .map((op) => op.id)
              .toSet();
          _operations.removeAt(index);
          for (final dependent in _operations) {
            dependent.dependencies.remove(operation.id);
          }
          if (predecessors.isNotEmpty && operation.ordering.isNotEmpty) {
            _operations.insert(index, _settledFence(operation, predecessors));
          }
          _pruneSettled();
          try {
            await _persist();
          } catch (_) {
            // The server committed, but the old on-disk receipt is still the
            // only durable record. Keep it in memory for safe reconciliation.
            // Preserve commands accepted while the acknowledgement was being
            // flushed. Only its receipt needs reconciliation, in original order.
            _operations.removeWhere((o) => o.id == operation.id);
            _insertBySequence(operation);
            operation.uncertain = true;
            _finish(operation, true);
            _storageFailed();
            break;
          }
          _finish(operation, true);
          // A cache or reminder side effect cannot turn a committed receipt
          // into a failed cloud operation or resend an already applied intent.
          try {
            await onConfirmed(_confirmed, operation);
          } catch (_) {
            if (_valid) {
              onOffline(
                'Saved in the cloud. The local copy needs to be refreshed.',
              );
            }
          }
          if (_valid) notifyListeners();
        } on ApiException catch (error) {
          if (!_valid) break;
          if (error.code == 'revision_conflict') {
            // The server checks its durable receipt before this response. A
            // definitive 409 proves that this exact request never committed.
            operation.uncertain = false;
            operation.request = null;
            try {
              final received = await readCloud();
              if (received.revision >= _confirmed.revision) {
                _confirmed = received.schemaVersion < 2
                    ? received.upgraded()
                    : received;
              }
              _invalidate();
              if (!_valid) break;
              await onConfirmed(_confirmed, null);
              if (!_valid) break;
              operation.conflicts++;
              if ((operation.sourceId == null || operation.importIds != null) &&
                  _compile(operation) == null) {
                _markCompileFailure(operation);
              } else if (operation.conflicts >= 3) {
                operation.failure =
                    'The workspace kept changing. Review the saved draft.';
                operation.failureCode = 'revision_conflict';
                _finish(operation, false);
              } else {
                // A definitive 409 means this request did not commit.
                operation.request = null;
              }
              await _persist();
              if (_valid) notifyListeners();
              continue;
            } catch (_) {
              if (!_valid) break;
              _online = false;
              onOffline(
                'Could not refresh pending changes. Reconnect to continue.',
              );
            }
          } else if (error.status == 429) {
            operation.retryAt = DateTime.now().add(
              error.retryAfter ?? const Duration(seconds: 30),
            );
            _retryTimer?.cancel();
            _retryTimer = Timer(
              operation.retryAt!.difference(DateTime.now()),
              () {
                if (_valid) unawaited(_pump());
              },
            );
          } else if (error.isOffline || error.code == 'revision_conflict') {
            operation.uncertain = true;
            _online = false;
            onOffline(error.message);
          } else {
            operation.failure = error.message;
            operation.failureCode = error.code;
            operation.request = null;
            _finish(operation, false);
          }
          await _persist();
          if (_valid) notifyListeners();
        } catch (_) {
          if (!_valid) break;
          operation.uncertain = true;
          _online = false;
          onOffline('The save could not be confirmed. Reconnect to continue.');
          await _persist();
          if (_valid) notifyListeners();
        }
      }
    } catch (_) {
      _storageFailed();
    } finally {
      _working = false;
      if (!idle.isCompleted) idle.complete();
      if (identical(_idle, idle)) _idle = null;
      _scheduleRetry();
      if (_valid) notifyListeners();
    }
  }

  WorkspaceSnapshot? _compile(
    WorkspaceOperation operation, {
    bool validate = true,
  }) => operation.semanticOrdering
      ? WorkspaceIntent.compile(
          _confirmed,
          operation.delta,
          [
            ...operation.ordering,
            ..._operations
                .skipWhile((o) => o.id != operation.id)
                .skip(1)
                .where((o) => o.settled)
                .expand((o) => o.ordering)
                .where(_activeSettledOrder),
          ],
          validate: validate,
          completeCreatedTasks: operation.sourceId == null,
          importedBoardIds: _importedBoards(operation),
        )
      : operation.delta.apply(_confirmed, validate: validate);

  void _markCompileFailure(WorkspaceOperation operation) {
    final candidate = _compile(operation, validate: false);
    if (candidate == null) {
      operation.failure =
          'This item changed elsewhere. Review the saved draft.';
      operation.failureCode = 'revision_conflict';
    } else {
      final reason = WorkspaceLimits.validate(
        candidate,
        previous: _confirmed,
        importedBoardIds: _importedBoards(operation),
      );
      final affected = operation.delta.items.map((i) => i.kind).toSet();
      final blocker = _operations
          .takeWhile((o) => o.id != operation.id)
          .where((o) => o.failure != null || o.blockedBy != null)
          .where((o) => o.delta.items.any((i) => affected.contains(i.kind)))
          .firstOrNull;
      if (blocker != null) {
        // A failed producer can release capacity/name constraints. This is
        // conditional: every later confirmed change rechecks the full compiler.
        operation.constraintBlockedBy = blocker.id;
        operation.blockedBy = blocker.id;
        return;
      }
      final deletingBoard = operation.delta.items.any(
        (i) => i.kind == 'boards' && i.after == null,
      );
      operation.failure = deletingBoard
          ? '${reason ?? 'The board changed.'} Discard this saved deletion, review the current board and confirm its deletion again.'
          : '${reason ?? 'This change is no longer valid.'} Review the saved draft.';
      operation.failureCode = 'validation';
    }
    _finish(operation, false);
  }

  bool _activeSettledOrder(WorkspaceOrder order) => order.kind == 'boards'
      ? _confirmed.boards.any((b) => b.id == order.id)
      : _confirmed.weeklyPlacements.any(
          (p) => p.id == order.id && p.date == order.date,
        );

  Set<String> _importedBoards(WorkspaceOperation operation) => {
    for (final entry
        in operation.importIds?.entries ?? <MapEntry<String, String>>[])
      if (entry.key.startsWith('boards:') &&
          !_confirmed.boards.any((b) => b.id == entry.value))
        entry.value,
  };

  bool _affectsOrdering(WorkspaceOperation op, List<WorkspaceOrder> orders) =>
      op.delta.items.any(
        (item) => orders.any(
          (order) =>
              order.kind == item.kind &&
              (item.before == null ||
                  item.after == null ||
                  item.fields.contains('sortOrder') ||
                  item.fields.contains('position') ||
                  item.fields.contains('date')) &&
              (item.kind == 'boards' ||
                  item.before?['date'] == order.date ||
                  item.after?['date'] == order.date),
        ),
      );

  WorkspaceOperation _settledFence(
    WorkspaceOperation original,
    Set<String> predecessors,
  ) {
    final all = WorkspaceIntent.rows(_confirmed);
    final orders = <WorkspaceOrder>[];
    final seen = <String>{};
    for (final order in original.ordering.reversed) {
      if (!seen.add('${order.kind}:${order.id}')) continue;
      final row = all['${order.kind}:${order.id}'];
      if (row == null ||
          order.kind == 'weeklyPlacements' && row['date'] != order.date) {
        continue;
      }
      final field = order.kind == 'boards' ? 'sortOrder' : 'position';
      final siblings =
          all.entries
              .where(
                (e) =>
                    e.key.startsWith('${order.kind}:') &&
                    (order.kind == 'boards' || e.value['date'] == order.date),
              )
              .map((e) => e.value)
              .toList()
            ..sort((a, b) => (a[field] as int).compareTo(b[field] as int));
      final index = siblings.indexWhere((r) => r['id'] == order.id);
      orders.add(
        WorkspaceOrder(
          order.kind,
          order.id,
          order.date,
          order.successors,
          checkPosition: true,
          originDate: order.date,
          previousId: index > 0 ? siblings[index - 1]['id'] as String : null,
          followingId: index + 1 < siblings.length
              ? siblings[index + 1]['id'] as String
              : null,
        ),
      );
    }
    return WorkspaceOperation(
      id: original.id,
      delta: const WorkspaceDelta([]),
      createdAt: original.createdAt,
      settled: true,
      sequence: original.sequence,
      dependencies: predecessors,
      ordering: orders.reversed.toList(),
    );
  }

  void _pruneSettled() {
    final pruned = _operations
        .where((o) => o.settled && o.dependencies.isEmpty)
        .map((o) => o.id)
        .toSet();
    _operations.removeWhere((o) => pruned.contains(o.id));
    for (final op in _operations) {
      op.dependencies.removeAll(pruned);
    }
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    if (!_valid || !_online || !(canSend?.call() ?? true)) return;
    final dates =
        _operations
            .where(
              (o) =>
                  o.failure == null &&
                  o.retryAt != null &&
                  o.retryAt!.isAfter(DateTime.now()),
            )
            .map((o) => o.retryAt!)
            .toList()
          ..sort();
    if (dates.isEmpty) return;
    _retryTimer = Timer(dates.first.difference(DateTime.now()), () {
      if (_valid) unawaited(_pump());
    });
  }

  void _updateBlocked() {
    final outstanding = {
      for (final operation in _operations) operation.id: operation,
    };
    for (final operation in _operations) {
      if (operation.blockedBy?.startsWith('discarded:') ?? false) continue;
      final constraint = operation.constraintBlockedBy;
      if (constraint != null) {
        if (!outstanding.containsKey(constraint) ||
            _compile(operation) != null) {
          operation.constraintBlockedBy = null;
        } else {
          operation.blockedBy = constraint;
          continue;
        }
      }
      operation.blockedBy = operation.dependencies.where((id) {
        final prior = outstanding[id];
        return prior != null;
      }).firstOrNull;
    }
  }

  @override
  void dispose() {
    _alive = false;
    _retryTimer?.cancel();
    for (final result in _results.values) {
      if (!result.isCompleted) result.complete(false);
    }
    _results.clear();
    _durability.clear();
    super.dispose();
  }
}
