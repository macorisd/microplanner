import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:uuid/uuid.dart';
import '../../features/auth/data/auth_service.dart';
import 'api_client.dart';
import 'workspace_snapshot.dart';
import 'workspace_limits.dart';
import 'workspace_storage.dart';
import 'workspace_delta.dart';
import 'workspace_outbox.dart';
import 'workspace_submission.dart';

class WorkspaceController extends ChangeNotifier with WidgetsBindingObserver {
  final AuthService auth;
  final ApiClient api;
  final WorkspaceCache cache;
  final LegacyWorkspace legacy;
  WorkspaceSnapshot _snapshot = const WorkspaceSnapshot();
  WorkspaceSnapshot get confirmedSnapshot => _snapshot;
  String? _ownerId;
  int _generation = 0;
  int _refreshVersion = 0;
  bool _loading = false;
  bool _saving = false;
  Set<String> _savingBoardIds = const {};
  bool _savingBoardOrder = false;
  bool _online = false;
  bool _hasCache = false;
  bool _canImport = false;
  bool _dismissingImport = false;
  String? _error;
  Completer<void>? _refreshBarrier;
  Future<void> _mutationTail = Future<void>.value();
  WorkspaceOutbox? _outbox;
  Timer? _reconnect;
  bool _foreground = true;
  int _reconnectAttempt = 0;
  WidgetsBinding? _binding;
  DateTime? _cachedSeenAt;
  WorkspaceSnapshot? _legacyDraft;
  String? _legacySource;
  DateTime? get cachedSeenAt => _cachedSeenAt;
  WorkspaceOutbox? get outbox => _outbox;
  Set<String> get pendingBoardIds =>
      _outbox?.pendingBoardIds ?? _savingBoardIds;
  bool get hasPendingBoardReorder =>
      _outbox?.hasPendingBoardReorder ?? _savingBoardOrder;
  WorkspaceController({
    required this.auth,
    required this.api,
    required this.cache,
    required this.legacy,
  }) {
    // Domain tests can construct the controller without a UI binding. The
    // production application installs it before building the provider tree.
    try {
      _binding = WidgetsBinding.instance;
    } catch (_) {
      // No lifecycle observer is needed in a headless domain test.
    }
    _binding?.addObserver(this);
    auth.addListener(_authChanged);
    _authChanged();
  }
  WorkspaceSnapshot get snapshot {
    return _outbox?.projected ?? _snapshot;
  }

  bool get isLoading => _loading;
  bool get isSaving => _saving || (_online && (_outbox?.hasPending ?? false));
  bool get isOnline => _online;
  bool get hasData => _hasCache;
  bool get canImport =>
      _canImport &&
      canWrite &&
      !_dismissingImport &&
      !(_outbox?.operations.any((o) => o.sourceId != null) ?? false);
  bool get isDismissingImport => _dismissingImport;
  bool get hasLegacyData => _canImport;
  // Offline edits require an available owner-scoped durable working copy.
  bool get canWrite =>
      (_online || (_hasCache && (_outbox?.ready ?? false))) &&
      auth.sessionValid &&
      !auth.submittingDeletion &&
      !auth.recoveringDeletion &&
      _outbox?.storageError == null;
  String? get error => _error;
  String? get ownerId => _ownerId;
  Future<void> repairStorage() async {
    final queue = _outbox;
    if (queue == null) return;
    if (await queue.repairStorage() && identical(queue, _outbox)) {
      _error = null;
      notifyListeners();
    }
  }

  bool _current(int generation, String ownerId) =>
      generation == _generation && ownerId == _ownerId;

  void _authChanged() {
    final owner = auth.currentUser?.id;
    if (owner == _ownerId) return;
    ++_generation;
    _reconnect?.cancel();
    _outbox?.removeListener(_outboxChanged);
    _outbox?.dispose();
    _outbox = null;
    _cachedSeenAt = null;
    _legacyDraft = null;
    _legacySource = null;
    _refreshBarrier?.complete();
    _refreshBarrier = null;
    _mutationTail = Future<void>.value();
    _ownerId = owner;
    _snapshot = const WorkspaceSnapshot();
    _online = false;
    _hasCache = false;
    _canImport = false;
    _dismissingImport = false;
    _saving = false;
    _savingBoardIds = const {};
    _savingBoardOrder = false;
    _loading = owner != null;
    _error = null;
    notifyListeners();
    if (owner != null) unawaited(_loadAccount(owner, _generation));
  }

  Future<void> _loadAccount(String owner, int generation) async {
    try {
      final saved = await cache.read(owner);
      if (!_current(generation, owner)) return;
      if (saved != null) {
        if (cache is WorkspaceHistory) {
          try {
            _cachedSeenAt = await (cache as WorkspaceHistory).readSeenAt(owner);
          } catch (_) {
            _cachedSeenAt = null;
          }
          if (!_current(generation, owner)) return;
        }
        _snapshot = saved;
        _hasCache = true;
      }
      final available = await legacy.available(owner);
      if (!_current(generation, owner)) return;
      _canImport = available;
      if (available) {
        try {
          final source = await legacy.sourceId;
          final data = await legacy.read();
          if (!_current(generation, owner)) return;
          _legacySource = source;
          _legacyDraft = data;
        } catch (_) {
          // The import prompt can retry reading the original data on demand.
        }
      }
    } catch (_) {
      if (_current(generation, owner)) {
        _error =
            'The local copy could not be read. Reconnect to load your cloud data.';
      }
    }
    if (!_current(generation, owner)) return;
    final journal = cache;
    if (journal is WorkspaceJournal) {
      final queue = WorkspaceOutbox(
        owner: owner,
        journal: journal as WorkspaceJournal,
        initial: _snapshot,
        active: () => _current(generation, owner),
        canSend: () =>
            _foreground &&
            auth.sessionValid &&
            !auth.submittingDeletion &&
            !auth.recoveringDeletion,
        readCloud: () async {
          final token = auth.token;
          if (!_current(generation, owner) || token == null) {
            throw const ApiException(
              401,
              'unauthorized',
              'Please sign in again.',
            );
          }
          return WorkspaceSnapshot.fromJson(
            await api.request('GET', '/workspace', token: token),
          );
        },
        send: (body, sourceId) async {
          final token = auth.token;
          if (!_current(generation, owner) ||
              token == null ||
              !auth.sessionValid ||
              auth.submittingDeletion ||
              auth.recoveringDeletion) {
            throw const ApiException(
              401,
              'unauthorized',
              'Please sign in again.',
            );
          }
          return WorkspaceSnapshot.fromJson(
            await api.request(
              sourceId == null ? 'PUT' : 'POST',
              sourceId == null ? '/workspace' : '/workspace/import',
              token: token,
              body: body,
            ),
          );
        },
        onOffline: (message) {
          if (_current(generation, owner)) {
            _online = false;
            _error = message;
            notifyListeners();
            _scheduleReconnect();
          }
        },
        onConfirmed: (data, operation) async {
          if (!_current(generation, owner)) return;
          if (data.revision < _snapshot.revision) return;
          _snapshot = data;
          _online = true;
          _hasCache = true;
          _error = null;
          if (operation?.sourceId != null) {
            _canImport = false;
            try {
              await legacy.imported(owner);
            } catch (_) {
              /* The server receipt prevents duplicate import. */
            }
          }
          await _cache(owner, data, generation);
          if (_current(generation, owner)) notifyListeners();
        },
      );
      _outbox = queue;
      queue.addListener(_outboxChanged);
      await queue.restore();
      if (_current(generation, owner) && queue.ready) {
        _snapshot = queue.confirmed;
        _hasCache = _hasCache || queue.hasCheckpoint;
      }
    }
    if (!_current(generation, owner)) return;
    await refresh();
  }

  void markSeen() {
    final owner = _ownerId;
    final history = cache;
    if (owner == null ||
        !_hasCache ||
        _loading ||
        history is! WorkspaceHistory) {
      return;
    }
    unawaited(
      (history as WorkspaceHistory)
          .markSeenAt(owner, DateTime.now())
          .catchError((Object _) {}),
    );
  }

  void _outboxChanged() {
    final queue = _outbox;
    if (queue == null) return;
    if (queue.storageError != null) _error = queue.storageError;
    if (queue.rejection != null) _error = queue.rejection;
    notifyListeners();
  }

  Future<void> refresh({bool silent = false}) async {
    final owner = _ownerId;
    if (owner == null || auth.token == null || _saving) return;
    final generation = _generation;
    if (!_current(generation, owner)) return;
    final token = auth.token;
    if (token == null) return;
    final refreshVersion = ++_refreshVersion;
    _refreshBarrier ??= Completer<void>();
    _loading = !silent;
    notifyListeners();
    try {
      final response = await api.request('GET', '/workspace', token: token);
      if (!_current(generation, owner) || refreshVersion != _refreshVersion) {
        return;
      }
      final received = WorkspaceSnapshot.fromJson(response);
      if (received.revision >= _snapshot.revision) _snapshot = received;
      _online = true;
      _hasCache = true;
      _error = null;
      await _cache(owner, _snapshot, generation);
    } on ApiException catch (e) {
      if (!_current(generation, owner) || refreshVersion != _refreshVersion) {
        return;
      }
      _online = false;
      _error = e.message;
    } catch (_) {
      if (!_current(generation, owner) || refreshVersion != _refreshVersion) {
        return;
      }
      _online = false;
      _error = 'Could not load your data. Please retry.';
    } finally {
      if (_current(generation, owner) && refreshVersion == _refreshVersion) {
        _loading = false;
        _outbox?.updateConfirmed(_snapshot, online: _online);
        if (_online) {
          _reconnectAttempt = 0;
          _reconnect?.cancel();
        } else {
          _scheduleReconnect();
        }
        _refreshBarrier?.complete();
        _refreshBarrier = null;
        notifyListeners();
      }
    }
    if (refreshVersion == _refreshVersion && !silent) {
      await _replaceRetiredColors(generation, owner);
    }
  }

  Future<void> _replaceRetiredColors(int generation, String owner) async {
    if (!_current(generation, owner) || !_online || !canWrite) return;
    final current = _outbox?.projected ?? _snapshot;
    if (!current.hasRetiredCategoryColors) return;
    // Serialize with user edits using revision checks and the encrypted journal.
    // Never rewrite a parsed base snapshot: delta preconditions need raw values.
    await WorkspaceSubmission.capture(
      () => mutate((data) => data.withCurrentCategoryColors()),
    ).accepted;
  }

  Future<void> _cache(
    String owner,
    WorkspaceSnapshot data,
    int generation,
  ) async {
    if (!_current(generation, owner)) return;
    try {
      await cache.write(owner, data);
    } catch (_) {
      if (_current(generation, owner)) {
        _error = 'Saved in the cloud. The offline copy could not be updated.';
      }
    }
  }

  Future<bool> mutate(WorkspaceSnapshot? Function(WorkspaceSnapshot) change) {
    final queue = _outbox;
    if (queue != null) {
      if (!canWrite) return Future.value(_rejectWrite());
      final before = queue.projected;
      final next = change(before.clone());
      if (next == null) {
        _error =
            'This item changed while syncing. Your latest data have been kept.';
        notifyListeners();
        return Future.value(false);
      }
      return queue.enqueue(WorkspaceDelta.between(before, next));
    }
    return _enqueue(() async {
      final next = change(_snapshot.clone());
      if (next == null) {
        _error =
            'This item changed while syncing. Your latest data have been kept.';
        notifyListeners();
        return false;
      }
      return _save(next);
    });
  }

  Future<bool> applyDelta(WorkspaceDelta delta) {
    final queue = _outbox;
    if (queue != null) {
      if (!canWrite) return Future.value(_rejectWrite());
      return queue.enqueue(delta);
    }
    return mutate((snapshot) => delta.apply(snapshot));
  }

  bool _rejectWrite() {
    _error ??= 'Load this account on this device before editing offline.';
    notifyListeners();
    return false;
  }

  Future<bool> _enqueue(Future<bool> Function() write) {
    final owner = _ownerId;
    final generation = _generation;
    if (owner == null || !canWrite) return Future.value(_rejectWrite());
    final result = _mutationTail.then((_) async {
      // A later refresh can supersede the one that was active at click time.
      while (_current(generation, owner) && _loading) {
        final barrier = _refreshBarrier;
        if (barrier == null) return false;
        await barrier.future;
      }
      if (!_current(generation, owner)) return false;
      if (!canWrite) return _rejectWrite();
      return write();
    });
    // Keep subsequent actions usable even if a caller's transformation throws.
    _mutationTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<bool> _save(WorkspaceSnapshot data, {String? sourceId}) async {
    final validationError = WorkspaceLimits.validate(
      data,
      previous: sourceId == null ? _snapshot : null,
    );
    if (validationError != null) {
      _error = validationError;
      notifyListeners();
      return false;
    }
    final owner = _ownerId!;
    final token = auth.token!;
    final generation = _generation;
    _saving = true;
    final delta = WorkspaceDelta.between(_snapshot, data);
    _savingBoardIds = delta.savingBoardIds;
    _savingBoardOrder = delta.reordersBoards;
    _error = null;
    notifyListeners();
    try {
      final response = await api.request(
        sourceId == null ? 'PUT' : 'POST',
        sourceId == null ? '/workspace' : '/workspace/import',
        token: token,
        body: {
          'revision': _snapshot.revision,
          'operationId': const Uuid().v4(),
          'data': data.data,
          'sourceId': ?sourceId,
        },
      );
      if (!_current(generation, owner)) return false;
      _snapshot = WorkspaceSnapshot.fromJson(response);
      _online = true;
      _hasCache = true;
      if (sourceId != null) {
        _canImport = false;
        try {
          await legacy.imported(owner);
        } catch (_) {
          /* Server receipt prevents duplicate imports. */
        }
      }
      await _cache(owner, _snapshot, generation);
      return _current(generation, owner);
    } on ApiException catch (e) {
      if (!_current(generation, owner)) return false;
      _error = e.message;
      if (e.isOffline) _online = false;
      if (e.code == 'already_imported') _canImport = false;
      if (e.code == 'revision_conflict') {
        _saving = false;
        _savingBoardIds = const {};
        _savingBoardOrder = false;
        await refresh();
        if (_current(generation, owner)) _error = e.message;
      }
      return false;
    } catch (_) {
      if (_current(generation, owner)) {
        _online = false;
        _error =
            'The save could not be confirmed. Refresh before trying again.';
      }
      return false;
    } finally {
      if (_current(generation, owner)) {
        _saving = false;
        _savingBoardIds = const {};
        _savingBoardOrder = false;
        notifyListeners();
      }
    }
  }

  Future<bool> importLegacy() async {
    if (!canImport) return false;
    final generation = _generation;
    final owner = _ownerId!;
    try {
      final source = _legacySource ?? await legacy.sourceId;
      final data = _legacyDraft ?? await legacy.read();
      if (!_current(generation, owner)) return false;
      final queue = _outbox;
      if (queue != null) return queue.enqueueImport(source, data);
      return _enqueue(() async {
        if (!canImport) return false;
        return _save(data, sourceId: source);
      });
    } catch (_) {
      if (_current(generation, owner)) {
        _error =
            'Could not read the old local data. The originals have been kept.';
        notifyListeners();
      }
      return false;
    }
  }

  Future<void> dismissImport() async {
    final owner = _ownerId;
    final generation = _generation;
    if (owner == null || _dismissingImport) return;
    _dismissingImport = true;
    notifyListeners();
    try {
      await legacy.dismiss(owner);
      if (_current(generation, owner)) _canImport = false;
    } catch (_) {
      if (_current(generation, owner)) {
        _error = 'Could not dismiss the import offer. Please try again.';
      }
    } finally {
      if (_current(generation, owner)) {
        _dismissingImport = false;
        notifyListeners();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _foreground = false;
      _reconnect?.cancel();
    } else if (state == AppLifecycleState.resumed) {
      final returning = !_foreground;
      _foreground = true;
      if (returning && auth.sessionValid) {
        unawaited(refresh());
      } else if (!_online) {
        _scheduleReconnect();
      }
    }
  }

  void _scheduleReconnect() {
    if (!_foreground ||
        _ownerId == null ||
        !auth.sessionValid ||
        (_reconnect?.isActive ?? false)) {
      return;
    }
    final seconds = [5, 10, 20, 40, 60][_reconnectAttempt.clamp(0, 4)];
    _reconnectAttempt++;
    _reconnect = Timer(Duration(seconds: seconds), () {
      if (_foreground) unawaited(refresh(silent: true));
    });
  }

  @override
  void dispose() {
    _reconnect?.cancel();
    _binding?.removeObserver(this);
    ++_generation;
    _refreshBarrier?.complete();
    _refreshBarrier = null;
    _outbox?.removeListener(_outboxChanged);
    _outbox?.dispose();
    auth.removeListener(_authChanged);
    super.dispose();
  }
}
