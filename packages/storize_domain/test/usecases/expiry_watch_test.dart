import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';
import 'package:test/test.dart';

final DateTime _now = DateTime.utc(2026, 11, 30, 12);

void main() {
  late FakeTargetRepo targets;
  late FakeContentRepo content;
  late FakeSettingsRepo settings;
  late FakeExpiryAlertStore store;
  late FakeDiagnosticLog log;
  late FakeClock clock;
  late ExpiryWatch watch;
  var seq = 0;

  setUp(() {
    targets = FakeTargetRepo();
    content = FakeContentRepo(targets: targets);
    settings = FakeSettingsRepo();
    store = FakeExpiryAlertStore();
    log = FakeDiagnosticLog();
    clock = FakeClock(_now);
    watch = ExpiryWatch(
      content: content,
      targets: targets,
      settings: settings,
      store: store,
      clock: clock,
      log: log,
    );
  });

  Future<int> addTarget({
    TargetStatus status = TargetStatus.active,
    String name = 'user',
  }) async => (await targets.insert(
    Target(
      id: 0,
      platform: PlatformId.instagram,
      remoteUserId: 'r${seq++}',
      username: name,
      category: TargetCategory.public,
      postsWatermarkAt: _now,
      addedAt: _now,
      status: status,
    ),
  )).id;

  /// A story that expires [left] from [_now] (posted 24 h before expiry).
  Future<int> addStory(
    int targetId,
    Duration left, {
    MediaFileStatus media = MediaFileStatus.pending,
    ContentStatus status = ContentStatus.pending,
    DateTime? expiresAt,
  }) async {
    final r = await content.insertIfNew(
      Content(
        id: 0,
        targetId: targetId,
        kind: ContentKind.story,
        remoteId: 's${seq++}',
        postedAt: _now.add(left).subtract(const Duration(hours: 24)),
        expiresAt: expiresAt,
        slideCount: 1,
        detectedAt: _now,
        status: status,
      ),
      [
        MediaFile(
          id: 0,
          contentId: 0,
          slideIndex: 0,
          mediaType: MediaType.photo,
          sourceUrl: 'https://example.invalid/x',
          status: media,
        ),
      ],
    );
    return r.contentId;
  }

  group('window', () {
    test('expiring at exactly 2 h counts; one second later does not', () async {
      final t = await addTarget();
      final inside = await addStory(t, const Duration(hours: 2));
      await addStory(t, const Duration(hours: 2, seconds: 1));
      final r = await watch.run();
      expect(r.alerts.single.contentIds, {inside});
      expect(r.expiringByTarget, {t: 1});
    });

    test('already expired stories are ignored', () async {
      final t = await addTarget();
      await addStory(t, Duration.zero);
      await addStory(t, const Duration(minutes: -5));
      final r = await watch.run();
      expect(r.alerts, isEmpty);
      expect(r.expiringByTarget, isEmpty);
    });

    test('a stored expiresAt wins over posted time plus 24 h', () async {
      final t = await addTarget();
      // postedAt says 10 h left, expiresAt says 1 h left.
      final id = await addStory(
        t,
        const Duration(hours: 10),
        expiresAt: _now.add(const Duration(hours: 1)),
      );
      expect((await watch.run()).alerts.single.contentIds, {id});
    });

    test('a custom window is used', () async {
      final t = await addTarget();
      await addStory(t, const Duration(hours: 3));
      final wide = ExpiryWatch(
        content: content,
        targets: targets,
        settings: settings,
        store: store,
        clock: clock,
        window: const Duration(hours: 4),
      );
      expect((await wide.run()).alerts, hasLength(1));
    });
  });

  group('saved state', () {
    test(
      'pending, downloading and failed media alert; done does not',
      () async {
        final t = await addTarget();
        final a = await addStory(t, const Duration(hours: 1));
        final b = await addStory(
          t,
          const Duration(hours: 1),
          media: MediaFileStatus.downloading,
        );
        final c = await addStory(
          t,
          const Duration(hours: 1),
          media: MediaFileStatus.failed,
        );
        await addStory(
          t,
          const Duration(hours: 1),
          media: MediaFileStatus.done,
          status: ContentStatus.done,
        );
        final r = await watch.run();
        expect(r.alerts.single.contentIds, {a, b, c});
        expect(r.alerts.single.count, 3);
      },
    );

    test('a story removed before download is not counted', () async {
      final t = await addTarget();
      await addStory(
        t,
        const Duration(hours: 1),
        status: ContentStatus.removedBeforeDownload,
      );
      expect((await watch.run()).alerts, isEmpty);
    });

    test('posts are never counted', () async {
      final t = await addTarget();
      await content.insertIfNew(
        Content(
          id: 0,
          targetId: t,
          kind: ContentKind.post,
          remoteId: 'p',
          postedAt: _now.subtract(const Duration(hours: 23)),
          slideCount: 1,
          detectedAt: _now,
        ),
        [
          const MediaFile(
            id: 0,
            contentId: 0,
            slideIndex: 0,
            mediaType: MediaType.photo,
            sourceUrl: 'https://example.invalid/x',
          ),
        ],
      );
      expect((await watch.run()).alerts, isEmpty);
    });
  });

  group('targets', () {
    test('paused and inactive targets are skipped', () async {
      final active = await addTarget();
      final paused = await addTarget(status: TargetStatus.paused);
      final gone = await addTarget(status: TargetStatus.unavailable);
      final pendingLookup = await addTarget(status: TargetStatus.pendingLookup);
      for (final t in [active, paused, gone, pendingLookup]) {
        await addStory(t, const Duration(hours: 1));
      }
      final r = await watch.run();
      expect(r.alerts.map((a) => a.targetId), [active]);
      expect(r.expiringByTarget.keys, [active]);
    });

    test('groups by target and gives the soonest expiry', () async {
      final a = await addTarget();
      final b = await addTarget();
      await addStory(a, const Duration(minutes: 90));
      await addStory(a, const Duration(minutes: 30));
      await addStory(b, const Duration(minutes: 45));
      final r = await watch.run();
      expect(r.alerts, hasLength(2));
      final first = r.alerts.firstWhere((x) => x.targetId == a);
      expect(first.count, 2);
      expect(first.soonest, _now.add(const Duration(minutes: 30)));
      expect(r.expiringByTarget, {a: 2, b: 1});
    });
  });

  group('dedupe', () {
    test('the same set does not alert again', () async {
      final t = await addTarget();
      await addStory(t, const Duration(hours: 1));
      expect((await watch.run()).alerts, hasLength(1));
      clock.advance(const Duration(minutes: 10));
      final again = await watch.run();
      expect(again.alerts, isEmpty);
      // The badge still counts it.
      expect(again.expiringByTarget, {t: 1});
    });

    test('a smaller set (one story saved) does not alert again', () async {
      final t = await addTarget();
      final a = await addStory(t, const Duration(hours: 1));
      await addStory(t, const Duration(hours: 1));
      await watch.run();
      final row = (await content.getById(a))!;
      await content.updateMediaFile(
        row.media.single.copyWith(status: MediaFileStatus.done),
      );
      final r = await watch.run();
      expect(r.alerts, isEmpty);
      expect(r.expiringByTarget, {t: 1});
    });

    test('a new story in the set alerts again with the whole set', () async {
      final t = await addTarget();
      final a = await addStory(t, const Duration(hours: 1));
      await watch.run();
      final b = await addStory(t, const Duration(minutes: 50));
      final r = await watch.run();
      expect(r.alerts.single.contentIds, {a, b});
      expect((await watch.run()).alerts, isEmpty);
    });

    test('another target is alerted independently', () async {
      final a = await addTarget();
      final b = await addTarget();
      await addStory(a, const Duration(hours: 1));
      await watch.run();
      await addStory(b, const Duration(hours: 1));
      expect((await watch.run()).alerts.single.targetId, b);
    });

    test('records older than 24 h are cleaned up', () async {
      final t = await addTarget();
      await addStory(t, const Duration(hours: 1));
      await watch.run();
      expect(store.records, hasLength(1));
      clock.advance(const Duration(hours: 24));
      await watch.run();
      expect(store.records, isEmpty);
    });

    test('a record just under the TTL is kept', () async {
      final t = await addTarget();
      await addStory(t, const Duration(hours: 30));
      store.records[t] = ExpiryAlertRecord(
        contentIds: const {1},
        alertedAt: _now.subtract(const Duration(hours: 23, minutes: 59)),
      );
      await watch.run();
      expect(store.records, hasLength(1));
    });
  });

  group('toggle', () {
    test('off: no alert and nothing recorded, badge still counts', () async {
      await settings.update((s) => s.copyWith(notifyExpiring: false));
      final t = await addTarget();
      await addStory(t, const Duration(hours: 1));
      final r = await watch.run();
      expect(r.alerts, isEmpty);
      expect(r.expiringByTarget, {t: 1});
      expect(store.records, isEmpty);
      // Turned back on: the waiting story alerts.
      await settings.update((s) => s.copyWith(notifyExpiring: true));
      expect((await watch.run()).alerts, hasLength(1));
    });

    test('notification mode off does not suppress the watch', () async {
      await settings.update(
        (s) => s.copyWith(notificationMode: NotificationMode.off),
      );
      final t = await addTarget();
      await addStory(t, const Duration(hours: 1));
      expect((await watch.run()).alerts, hasLength(1));
    });
  });

  group('failure and logs', () {
    test(
      'a failing repo gives an empty result and logs the type only',
      () async {
        final broken = ExpiryWatch(
          content: _BrokenContent(),
          targets: targets,
          settings: settings,
          store: store,
          clock: clock,
          log: log,
        );
        final r = await broken.run();
        expect(r.alerts, isEmpty);
        expect(log.entries.single.message, 'watch_failed type=StateError');
      },
    );

    test('logs counts only', () async {
      final t = await addTarget(name: 'secretname');
      await addStory(t, const Duration(hours: 1));
      await watch.run();
      final line = log.entries.single.message;
      expect(line, 'watch accounts=1 alerts=1');
      expect(line, isNot(contains('secretname')));
    });

    test('a quiet run logs nothing', () async {
      await watch.run();
      expect(log.entries, isEmpty);
    });
  });

  group('UnsavedStory', () {
    test('expiry is posted plus 24 h without a stored time', () {
      final s = UnsavedStory(
        contentId: 1,
        targetId: 1,
        postedAt: _now,
      );
      expect(s.expiry, _now.add(const Duration(hours: 24)));
    });
  });
}

final class _BrokenContent implements ContentRepo {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #unsavedStories) throw StateError('db down');
    return super.noSuchMethod(invocation);
  }
}
