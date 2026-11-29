import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:storize_domain/storize_domain.dart';

/// [ExpiryAlertStore] in shared preferences (FR-82): one JSON string,
/// `{"<targetId>": {"ids": [..], "at": <epoch ms>}}`. Uses
/// `SharedPreferencesAsync`, so the background tasks and the app see the same
/// records. Only numeric ids and times are stored. A missing or damaged value
/// reads as "nothing alerted".
final class SharedPrefsExpiryAlertStore implements ExpiryAlertStore {
  /// Creates the store. [prefs] is injectable for tests.
  SharedPrefsExpiryAlertStore({SharedPreferencesAsync? prefs})
    : _prefs = prefs ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _prefs;

  /// The preference key.
  static const String key = 'storize.expiryAlerts';

  @override
  Future<Map<int, ExpiryAlertRecord>> load() async {
    try {
      final raw = await _prefs.getString(key);
      if (raw == null) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return {};
      final out = <int, ExpiryAlertRecord>{};
      for (final e in decoded.entries) {
        final id = int.tryParse(e.key);
        final v = e.value;
        if (id == null || v is! Map<String, dynamic>) continue;
        final ids = v['ids'];
        final at = v['at'];
        if (ids is! List || at is! int) continue;
        out[id] = ExpiryAlertRecord(
          contentIds: {...ids.whereType<int>()},
          alertedAt: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
        );
      }
      return out;
    } on Object {
      return {};
    }
  }

  @override
  Future<void> save(Map<int, ExpiryAlertRecord> records) async {
    final json = {
      for (final e in records.entries)
        '${e.key}': {
          'ids': e.value.contentIds.toList()..sort(),
          'at': e.value.alertedAt.millisecondsSinceEpoch,
        },
    };
    if (json.isEmpty) {
      await _prefs.remove(key);
    } else {
      await _prefs.setString(key, jsonEncode(json));
    }
  }
}
