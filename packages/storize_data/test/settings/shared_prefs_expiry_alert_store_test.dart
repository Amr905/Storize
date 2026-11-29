import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:storize_data/settings/settings.dart';
import 'package:storize_domain/storize_domain.dart';

void main() {
  late SharedPreferencesAsync prefs;
  late SharedPrefsExpiryAlertStore store;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    prefs = SharedPreferencesAsync();
    store = SharedPrefsExpiryAlertStore(prefs: prefs);
  });

  test('empty by default', () async {
    expect(await store.load(), isEmpty);
  });

  test('round trips ids and time, and a second store sees them', () async {
    final at = DateTime.utc(2026, 11, 30, 12);
    await store.save({
      3: ExpiryAlertRecord(contentIds: const {5, 7}, alertedAt: at),
    });
    final other = SharedPrefsExpiryAlertStore(prefs: SharedPreferencesAsync());
    final read = await other.load();
    expect(read[3]!.contentIds, {5, 7});
    expect(read[3]!.alertedAt, at);
  });

  test('saving an empty map clears the key', () async {
    await store.save({
      1: ExpiryAlertRecord(
        contentIds: const {1},
        alertedAt: DateTime.utc(2026),
      ),
    });
    await store.save({});
    expect(await prefs.getString(SharedPrefsExpiryAlertStore.key), isNull);
  });

  test('a damaged value reads as nothing alerted', () async {
    for (final bad in ['not json', '[1,2]', '{"x":{"ids":[1],"at":1}}']) {
      await prefs.setString(SharedPrefsExpiryAlertStore.key, bad);
      expect(await store.load(), isEmpty, reason: bad);
    }
    await prefs.setString(
      SharedPrefsExpiryAlertStore.key,
      '{"1":{"ids":"x","at":1},"2":{"ids":[4,"y"],"at":10}}',
    );
    final read = await store.load();
    expect(read.keys, [2]);
    expect(read[2]!.contentIds, {4});
  });

  test('the stored text holds only numbers', () async {
    await store.save({
      9: ExpiryAlertRecord(
        contentIds: const {2},
        alertedAt: DateTime.utc(2026),
      ),
    });
    final raw = (await prefs.getString(SharedPrefsExpiryAlertStore.key))!;
    expect(raw, '{"9":{"ids":[2],"at":1767225600000}}');
  });
}
