import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/notifications/notification_port.dart';
import 'package:storize_app/notifications/notification_service.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';

import 'fake_notifications.dart';

final DateTime _t0 = DateTime.utc(2026, 11, 30, 12);

ExpiryAlert _alert(int targetId, Set<int> ids) => ExpiryAlert(
  targetId: targetId,
  contentIds: ids,
  soonest: _t0.add(const Duration(hours: 1)),
);

final class _Rig {
  _Rig({AppSettings settings = const AppSettings()})
    : settings = FakeSettingsRepo(settings);

  final FakeSettingsRepo settings;
  final port = FakeNotificationPort();
  final lookups = FakeNotificationLookups()..usernames.addAll({3: 'nour_k'});
  final log = FakeDiagnosticLog();

  late final service = NotificationService(
    port: port,
    settings: settings,
    lookups: lookups,
    log: log,
  );
}

void main() {
  group('FR-82 expiring stories notification', () {
    test('text, channel, id range, payload and Check now action', () async {
      final r = _Rig();
      await r.service.expiringStories([
        _alert(3, {1, 2, 3}),
      ]);
      final n = r.port.shown.single;
      expect(
        n.title,
        "3 stories from @nour_k expire soon and aren't saved yet",
      );
      expect(n.channelId, 'expiring_stories');
      expect(n.id, NotificationIds.expiringForTarget(3));
      expect(n.id, greaterThanOrEqualTo(NotificationIds.expiringBase));
      expect(n.id, lessThanOrEqualTo(0x7fffffff));
      expect(n.silent, isFalse);
      expect(n.payload, 'storize://target/3');
      expect(n.actions.single.label, 'Check now');
      expect(n.actions.single.payload, 'storize://target/3?checkNow=1');
    });

    test('one story uses the singular text', () async {
      final r = _Rig();
      await r.service.expiringStories([
        _alert(3, {9}),
      ]);
      expect(
        r.port.shown.single.title,
        "1 story from @nour_k expires soon and isn't saved yet",
      );
    });

    test('one notification and one id per account', () async {
      final r = _Rig();
      r.lookups.usernames[4] = 'brandx';
      await r.service.expiringStories([
        _alert(3, {1}),
        _alert(4, {2}),
      ]);
      expect(r.port.shown.map((n) => n.id).toSet(), hasLength(2));
      expect(
        NotificationIds.expiringForTarget(3),
        isNot(NotificationIds.forTarget(3, ContentKind.story)),
      );
    });

    test('the channel is created: default importance, own name', () async {
      final r = _Rig();
      await r.service.initialize();
      final c = r.port.channels.singleWhere((c) => c.id == 'expiring_stories');
      expect(c.name, 'Stories about to expire');
      expect(c.importance, NotificationImportance.normal);
    });

    test('payloads open the account and run Check now', () {
      expect(locationForPayload('storize://target/3'), '/targets/3');
      expect(
        locationForPayload('storize://target/3?checkNow=1'),
        '/targets/3?checkNow=1',
      );
      expect(
        locationForPayload(
          NotificationService.expiringPayload(7, checkNow: true),
        ),
        '/targets/7?checkNow=1',
      );
    });
  });

  group('gating', () {
    test('every notification mode still shows it', () async {
      for (final mode in NotificationMode.values) {
        final r = _Rig(settings: AppSettings(notificationMode: mode));
        await r.service.expiringStories([
          _alert(3, {1}),
        ]);
        expect(r.port.shown, hasLength(1), reason: mode.name);
      }
    });

    test('turned off by its own toggle: nothing shows', () async {
      final r = _Rig(settings: const AppSettings(notifyExpiring: false));
      await r.service.expiringStories([
        _alert(3, {1}),
      ]);
      expect(r.port.shown, isEmpty);
    });

    test('the other toggles do not affect it', () async {
      final r = _Rig(
        settings: const AppSettings(
          notifyStories: false,
          notifyPosts: false,
          notifyLogin: false,
        ),
      );
      await r.service.expiringStories([
        _alert(3, {1}),
      ]);
      expect(r.port.shown, hasLength(1));
    });

    test('system notifications off: nothing shows', () async {
      final r = _Rig();
      r.port.enabled = false;
      await r.service.expiringStories([
        _alert(3, {1}),
      ]);
      expect(r.port.shown, isEmpty);
    });

    test('an empty list and a removed account show nothing', () async {
      final r = _Rig();
      await r.service.expiringStories(const []);
      await r.service.expiringStories([
        _alert(99, {1}),
      ]);
      expect(r.port.shown, isEmpty);
    });

    test('a failing plugin never throws; the log has the type only', () async {
      final r = _Rig();
      r.port.failShow = true;
      await r.service.expiringStories([
        _alert(3, {1}),
      ]);
      final line = r.log.entries.single.message;
      expect(line, 'notify_failed step=expiring type=StateError');
      expect(line, isNot(contains('nour_k')));
    });
  });
}
