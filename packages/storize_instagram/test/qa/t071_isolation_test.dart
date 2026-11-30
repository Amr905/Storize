// QA T-071 (FR-88): two logins on one WebView lease, one driver, one governor.
// The real wipe (cookies, storage, cache) lives in `webview.dart`, which tests
// cannot load; these tests check what the platform layer owes it: A's session
// is closed before B opens, B opens with B's cookies only, and nothing learned
// under A is read for B.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_instagram/governor/governor.dart';
import 'package:storize_instagram/instagram_platform.dart';
import 'package:storize_instagram/media/media.dart';
import 'package:storize_instagram/page/page.dart';
import 'package:storize_instagram/platform/platform.dart';
import 'package:storize_model/storize_model.dart';

import '../direct/support.dart' as d;
import '../governor/fake_time.dart';
import '../inpage/rig.dart';
import '../page/support.dart' as p;
import '../platform/support.dart';

final class _Session implements PageSession, InPageScriptRunner {
  _Session(this.inner, this.log, this.tag);
  final RunnerSession inner;
  final List<String> log;
  final String tag;
  @override
  Stream<PageEvent> get events => inner.events;
  @override
  Future<void> load(Uri url) => inner.load(url);
  @override
  Future<Object?> callAsync(String b, Map<String, Object?> a) =>
      inner.callAsync(b, a);
  @override
  Future<Object?> collectDomMedia() => inner.collectDomMedia();
  @override
  Future<void> scrollDown() => inner.scrollDown();
  @override
  Future<void> clearData() {
    log.add('clear:$tag');
    return inner.clearData();
  }

  @override
  Future<void> dispose() {
    log.add('dispose:$tag');
    return inner.dispose();
  }
}

/// Records every open (with the cookies it got) and every dispose, in order.
final class _Driver implements PageDriver {
  _Driver(ScriptHandler h) : inner = RunnerDriver(script: h);
  final RunnerDriver inner;
  final List<String> log = [];
  final List<Map<String, String>> openedWith = [];

  @override
  Future<PageSession> open(PageSessionConfig config) async {
    final tag = config.cookies['sessionid']!;
    openedWith.add(Map.of(config.cookies));
    log.add('open:$tag');
    final s = await inner.open(config);
    return _Session(s as RunnerSession, log, tag);
  }
}

Object? _answer(String name, Map<String, Object?> vars) => switch (name) {
  'PolarisStoriesV3ReelPageStandaloneQuery' => script(emptyStories()),
  'PolarisProfilePostsQuery' => script(emptyPosts()),
  _ => {'error': 'unavailable:operation_module'},
};

SessionBlob _blob(String tag, String uid) => SessionBlob(
  cookies: {
    'sessionid': 'SID-$tag',
    'ds_user_id': uid,
    'csrftoken': 'csrf-$tag',
  },
  userAgent: 'ua',
  capturedAt: DateTime.utc(2026),
);

final class _Rig {
  _Rig() : time = FakeTime() {
    leases = FakeGovernorLeaseRepo(time.clock);
    governor = RequestGovernor(
      leases: leases,
      clock: time.clock,
      holder: 't',
      config: inPageNoJitter,
      delay: time.delay,
      log: logs.add,
    );
    lease = GovernorWebViewLease(
      repo: leases,
      clock: time.clock,
      instanceId: 'ui',
    );
    driver = _Driver(_answer);
    unawaited(sessions.save(1, _blob('A', 'ua')));
    unawaited(sessions.save(2, _blob('B', 'ub')));
    a = _platform(1);
    b = _platform(2);
  }

  InstagramPlatform _platform(int id) => InstagramPlatform.assemble(
    accountId: id,
    governor: governor,
    sessions: sessions,
    http: d.FakeIgHttp((_) => d.jsonReply({'status': 'ok'})),
    cdnHttp: FakeCdnHttp(
      (uri, headers) => CdnResponse(
        status: 200,
        body: bodyOf([
          [1],
        ]),
      ),
    ),
    pageDriver: driver,
    hookSource: '/* hook */',
    targets: targets,
    appId: d.fakeAppId,
    clock: time.clock,
    discoveryStore: store,
    seenGuard: SeenGuard(),
    webViewLease: lease,
    inPageScript: 'SCRIPT',
    pageTimer: timer,
  );

  final FakeTime time;
  late final FakeGovernorLeaseRepo leases;
  late final RequestGovernor governor;
  late final GovernorWebViewLease lease;
  late final _Driver driver;
  final FakeSessionStore sessions = FakeSessionStore();
  final FakeTargetRepo targets = FakeTargetRepo();
  final InMemoryDiscoveryStore store = InMemoryDiscoveryStore();
  final List<String> logs = [];
  final List<p.ManualTimer> manual = [];
  late final InstagramPlatform a;
  late final InstagramPlatform b;

  Timer timer(Duration duration, void Function() fire) {
    final t = p.ManualTimer(duration, fire);
    if (duration == const Duration(milliseconds: 500)) {
      time.clock.set(time.clock.now().add(duration));
      scheduleMicrotask(t.fire);
    } else {
      manual.add(t);
    }
    return t;
  }

  Future<Result<Object?>> stories(InstagramPlatform pl) => time.drive(
    RequestGovernor.withPriority(
      RequestPriority.interactive,
      () =>
          pl.fetchStories(['user_1'], policy: ExtractionPolicy.directThenPage),
    ),
  );
}

void main() {
  test('A closes before B opens; B opens with B cookies only', () async {
    final rig = _Rig();
    expect((await rig.stories(rig.a)).failureOrNull, isNull);
    // A's in-page session is still open and holds the one WebView lease.
    expect(rig.driver.log, ['open:SID-A']);
    await rig.a.closeInPage();
    expect((await rig.stories(rig.b)).failureOrNull, isNull);
    expect(rig.driver.log, [
      'open:SID-A',
      'clear:SID-A',
      'dispose:SID-A',
      'open:SID-B',
    ]);
    expect(rig.driver.openedWith[1].values.join(), isNot(contains('-A')));
    expect(rig.driver.openedWith[0].values.join(), isNot(contains('-B')));
    await rig.b.closeInPage();
  });

  test('never two WebViews: B cannot open while A holds the lease, and '
      'alternating A/B/A/B does not deadlock', () async {
    final rig = _Rig();
    await rig.stories(rig.a);
    // B without closing A: the lease is taken, so B must not open a view.
    final r = await rig.stories(rig.b);
    expect(rig.driver.log.where((e) => e.startsWith('open')).length, 1);
    expect(r, isNotNull); // B fell back (direct/unavailable), no 2nd view
    await rig.a.closeInPage();
    for (var i = 0; i < 3; i++) {
      for (final pl in [rig.b, rig.a]) {
        rig.time.clock.set(
          rig.time.clock.now().add(const Duration(minutes: 2)),
        );
        await rig.stories(pl);
        await pl.closeInPage();
      }
    }
    var open = 0;
    var maxOpen = 0;
    for (final e in rig.driver.log) {
      if (e.startsWith('open')) open++;
      if (e.startsWith('dispose')) open--;
      if (open > maxOpen) maxOpen = open;
    }
    expect(maxOpen, 1);
    expect(open, 0);
  });

  test(
    'discovery learned under A is not read for B, and clear(A) leaves B',
    () async {
      final rig = _Rig();
      const snap = DiscoverySnapshot();
      await rig.store.save(1, snap);
      expect(await rig.store.load(2), isNull);
      await rig.store.save(2, snap);
      await rig.store.clear(1);
      expect(await rig.store.load(1), isNull);
      expect(await rig.store.load(2), isNotNull);
    },
  );

  test('budgets: A drained does not delay B; calls are charged to their '
      'own login key', () async {
    final rig = _Rig();
    final burst = rig.governor.config.burst;
    for (var i = 0; i < burst; i++) {
      await rig.time.drive(
        rig.governor.run(
          accountId: 1,
          cost: RequestCost.api,
          call: () async {},
        ),
      );
    }
    final t0 = rig.time.clock.now();
    await rig.stories(rig.b);
    expect(rig.time.clock.now().difference(t0), Duration.zero);
    expect(await rig.governor.remainingTokens(1), lessThan(1));
    expect(await rig.governor.remainingTokens(2), lessThan(burst.toDouble()));
    await rig.b.closeInPage();
  });
}
