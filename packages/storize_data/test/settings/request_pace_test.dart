import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:storize_data/settings/settings.dart';
import 'package:storize_domain/storize_domain.dart';

void main() {
  late SharedPreferencesAsync prefs;
  late SharedPrefsSettingsRepo repo;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    prefs = SharedPreferencesAsync();
    repo = SharedPrefsSettingsRepo(prefs: prefs);
  });

  group('T-063 request pace', () {
    test('the numbers per pace', () {
      expect(
        (RequestPace.gentle.callsPerHour, RequestPace.gentle.burst),
        (
          60,
          6,
        ),
      );
      expect(
        (RequestPace.normal.callsPerHour, RequestPace.normal.burst),
        (
          150,
          10,
        ),
      );
      expect(
        (RequestPace.fast.callsPerHour, RequestPace.fast.burst),
        (
          300,
          15,
        ),
      );
    });

    test('the default is fast, also without a stored key', () async {
      expect(const AppSettings().requestPace, RequestPace.fast);
      expect(await prefs.getString('storize.requestPace'), isNull);
      expect((await repo.get()).requestPace, RequestPace.fast);
    });

    test('persists under storize.requestPace and reads back', () async {
      for (final pace in RequestPace.values) {
        await repo.update((s) => s.copyWith(requestPace: pace));
        expect(await prefs.getString('storize.requestPace'), pace.name);
        expect((await repo.get()).requestPace, pace);
      }
    });

    test('an unknown or mistyped stored value falls back to fast', () async {
      await prefs.setString('storize.requestPace', 'turbo');
      expect((await repo.get()).requestPace, RequestPace.fast);
      await prefs.remove('storize.requestPace');
      await prefs.setInt('storize.requestPace', 3);
      expect((await repo.get()).requestPace, RequestPace.fast);
    });

    test('watch delivers a pace change', () async {
      final seen = <RequestPace>[];
      final sub = repo.watch().map((s) => s.requestPace).listen(seen.add);
      await repo.update((s) => s.copyWith(requestPace: RequestPace.gentle));
      for (var i = 0; i < 100 && seen.length < 2; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      await sub.cancel();
      expect(seen, [RequestPace.fast, RequestPace.gentle]);
    });
  });
}
