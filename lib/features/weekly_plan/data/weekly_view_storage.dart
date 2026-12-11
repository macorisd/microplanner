import 'dart:convert';
import '../../../core/data/private_storage.dart';

/// Device-local view state stays separate from synchronized planner preferences.
class WeeklyViewStorage {
  WeeklyViewStorage(this.storage);
  final PrivateStorage storage;
  final Map<String, Future<void>> _writes = {};
  final Set<String> _erased = {};
  String _key(String owner) => 'weekly-view:$owner';

  Future<Map<String, dynamic>?> read(String owner) async {
    final value = await storage.read(_key(owner));
    if (value == null || _erased.contains(owner)) return null;
    try {
      return Map<String, dynamic>.from(jsonDecode(value) as Map);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String owner, Map<String, dynamic> value) {
    if (_erased.contains(owner)) return Future.value();
    final encoded = jsonEncode(value);
    final next = (_writes[owner] ?? Future<void>.value())
        .catchError((Object _) {})
        .then((_) async {
          if (!_erased.contains(owner)) {
            await storage.write(_key(owner), encoded);
          }
        });
    return _writes[owner] = next;
  }

  Future<void> erase(String owner) async {
    _erased.add(owner);
    await _writes.remove(owner)?.catchError((Object _) {});
    await storage.delete(_key(owner));
  }
}
