import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../../core/data/workspace_controller.dart';
import 'weekly_drag.dart';
import 'weekly_plan.dart';
import 'weekly_view_storage.dart';

enum WeeklyDisplay {
  plan('Plan View'),
  both('Plan and Deadline View'),
  deadlines('Deadline View');

  const WeeklyDisplay(this.label);
  final String label;
}

/// One owner for toolbar, date exceptions and transient drag presentation.
class WeeklyDisplayController extends ChangeNotifier {
  WeeklyDisplayController(this.workspace, {this.storage}) {
    workspace.addListener(_changed);
    _changed();
  }
  final WorkspaceController workspace;
  WeeklyViewStorage? storage;
  String? _owner;
  bool _android = true;
  bool _entered = false;
  bool _restored = false;
  bool _disposed = false;
  bool animateChanges = false;
  Map<String, dynamic>? _preloaded;
  int _revision = 0;
  WeeklyPreferences _preferences = const WeeklyPreferences();
  WeeklyDisplay _display = WeeklyDisplay.plan;
  final Map<String, WeeklyDisplay> _exceptions = {};
  WeeklyDrag? _drag;
  String? focused;
  String? persistenceError;

  WeeklyDisplay get display => _display;
  WeeklyDrag? get drag => _drag;
  bool get android => _android;
  Map<String, WeeklyDisplay> get exceptions => Map.unmodifiable(_exceptions);
  WeeklyDisplay face(String date, {bool temporary = true}) =>
      _android && temporary && focused == null && _drag is PlannedDrag
      ? WeeklyDisplay.plan
      : (_android ? _exceptions[date] : null) ??
            (_display == WeeklyDisplay.both ? WeeklyDisplay.plan : _display);

  void _changed() {
    final owner = workspace.ownerId;
    final next = workspace.snapshot.weeklyPreferences;
    final changedOwner = owner != _owner;
    if (changedOwner) {
      _owner = owner;
      _revision++;
      _restored = false;
      _preloaded = null;
      animateChanges = false;
      _entered = false;
      _display = _android ? WeeklyDisplay.plan : WeeklyDisplay.both;
      _exceptions.clear();
      _drag = null;
      focused = null;
      persistenceError = null;
    }
    final cleared =
        !changedOwner &&
        !_preferences.rememberLastView &&
        next.rememberLastView;
    final lostPersistence =
        !changedOwner &&
        ((_preferences.rememberFlippedDays && !next.rememberFlippedDays) ||
            (_preferences.rememberLastView && !next.rememberLastView));
    final held = _drag;
    final data = workspace.snapshot;
    final missingSource =
        held is PlannedDrag &&
            !data.weeklyPlacements.any((p) => p.id == held.placementId) ||
        held is DeadlineDrag && !data.tasks.any((t) => t.id == held.taskId);
    if (missingSource) _drag = null;
    _preferences = next;
    if (lostPersistence) {
      _exceptions.clear();
      _revision++;
      _persist();
    }
    if (!_disposed &&
        (changedOwner || lostPersistence || cleared || missingSource)) {
      notifyListeners();
    }
  }

  /// Startup navigation already reads this record. Reuse it to avoid painting
  /// a default face and replaying a flip before the remembered view arrives.
  void prepare(String owner, Map<String, dynamic>? record) {
    if (owner == _owner && !_entered) _preloaded = record ?? {};
  }

  void enter({required bool android, WeeklyViewStorage? viewStorage}) {
    storage ??= viewStorage;
    _android = android;
    if (_entered) return;
    _entered = true;
    focused = null;
    _drag = null;
    if (!_preferences.rememberLastView) {
      _display = WeeklyDisplay.plan;
      _exceptions.clear();
    } else if (!_restored) {
      _display = android ? WeeklyDisplay.plan : WeeklyDisplay.both;
    }
    if (!android || !_preferences.rememberFlippedDays) _exceptions.clear();
    if (_restored) return;
    _restored = true;
    if (_preloaded != null) {
      _applySaved(_preloaded, android);
      _preloaded = null;
      return;
    }
    final owner = _owner;
    final revision = _revision;
    if (owner == null || storage == null) return;
    unawaited(() async {
      try {
        final value = await storage!.read(owner);
        if (_disposed ||
            owner != _owner ||
            revision != _revision ||
            !_entered) {
          return;
        }
        _applySaved(value, android);
        notifyListeners();
      } catch (_) {
        if (!_disposed && owner == _owner) {
          persistenceError = 'Could not restore your view on this device.';
          notifyListeners();
        }
      }
    }());
  }

  void _applySaved(Map<String, dynamic>? value, bool android) {
    if (_preferences.rememberLastView) {
      final mode = value?['display'];
      if (mode is String) {
        final saved = WeeklyDisplay.values
            .where((v) => v.name == mode)
            .firstOrNull;
        if (saved != null && (!android || saved != WeeklyDisplay.both)) {
          _display = saved;
        }
      }
      final dates = value?['flippedDates'];
      if (android && _preferences.rememberFlippedDays && dates is Map) {
        for (final entry in dates.entries) {
          try {
            final date = entry.key as String;
            PlanDate.parse(date);
            final face = WeeklyDisplay.values
                .where((v) => v.name == entry.value)
                .firstOrNull;
            if (face != null &&
                face != WeeklyDisplay.both &&
                face != _display) {
              _exceptions[date] = face;
            }
          } catch (_) {
            /* Ignore only the damaged preference entry. */
          }
        }
      }
    }
  }

  void leave() {
    _revision++;
    _entered = false;
    _drag = null;
    focused = null;
    if (!_preferences.rememberFlippedDays) _exceptions.clear();
    _persist();
  }

  void select(WeeklyDisplay value) {
    if (_drag != null || (_android && value == WeeklyDisplay.both)) return;
    _revision++;
    animateChanges = true;
    _display = value;
    _exceptions.clear();
    _persist();
    notifyListeners();
  }

  void showDate(String date, WeeklyDisplay value) {
    if (!_android || value == WeeklyDisplay.both) return;
    PlanDate.parse(date);
    animateChanges = true;
    _revision++;
    if (value == _display) {
      _exceptions.remove(date);
    } else {
      _exceptions[date] = value;
    }
    _persist();
    notifyListeners();
  }

  void focus(String? date) {
    if (focused == date) return;
    _revision++;
    focused = date;
    notifyListeners();
  }

  void beginDrag(WeeklyDrag value) {
    _revision++;
    animateChanges = true;
    _drag = value;
    notifyListeners();
  }

  void endDrag() {
    if (_drag == null) return;
    _drag = null;
    notifyListeners();
  }

  void _persist() {
    final owner = _owner;
    if (owner == null || storage == null) return;
    unawaited(
      storage!
          .write(owner, {
            'display': _preferences.rememberLastView ? _display.name : null,
            if (_android)
              'flippedDates': {
                if (_preferences.rememberLastView &&
                    _preferences.rememberFlippedDays)
                  for (final entry in _exceptions.entries)
                    entry.key: entry.value.name,
              },
          })
          .catchError((Object _) {
            if (!_disposed && owner == _owner) {
              persistenceError = 'Could not remember your view on this device.';
              notifyListeners();
            }
          }),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    workspace.removeListener(_changed);
    super.dispose();
  }
}
