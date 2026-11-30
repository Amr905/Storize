import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';
import 'package:test/test.dart';

import '../support.dart' as s;
import '../usecases/run_check_cadence_test.dart' as base;

final DateTime now = base.now;

Target tgt({DateTime? last, TargetStatus? status}) => s
    .target(lastStoriesCheckAt: last)
    .copyWith(addedAt: now.subtract(const Duration(days: 90)));

void main() {
  const normal = Duration(minutes: 30);

  group('T-066 QA starvation', () {
    test('lastStoriesCheckAt in the future (clock skew) is still due', () {
      final t = tgt(last: now.add(const Duration(days: 2)));
      expect(StoryCadence.isDue(t, now, StoryCadence.idle), isTrue);
    });
    test('null last check is due', () {
      expect(StoryCadence.isDue(tgt(), now, StoryCadence.idle), isTrue);
    });
    test('exactly interval - slack is due; 1 s before is not', () {
      const iv = StoryCadence.quiet;
      expect(
        StoryCadence.isDue(
          tgt(last: now.subtract(iv - StoryCadence.slack)),
          now,
          iv,
        ),
        isTrue,
      );
      expect(
        StoryCadence.isDue(
          tgt(
            last: now.subtract(
              iv - StoryCadence.slack - const Duration(seconds: 1),
            ),
          ),
          now,
          iv,
        ),
        isFalse,
      );
    });
    test('boundaries 20/21 stories and 3 days', () {
      Duration f(int n, int d) => StoryCadence.intervalFor(
        tgt(),
        now,
        normal: normal,
        activity: StoryActivity(stories7d: n, days7d: d, stories30d: n),
      );
      expect(f(21, 3), StoryCadence.busy);
      expect(f(20, 3), StoryCadence.daily);
      expect(f(7, 3), StoryCadence.daily);
      expect(f(6, 3), StoryCadence.occasional);
      expect(f(30, 2), StoryCadence.occasional);
    });
    test('offset-aware times give same result (UTC compare)', () {
      final local = now.subtract(const Duration(hours: 7)).toLocal();
      expect(
        StoryCadence.isDue(tgt(last: local), now, const Duration(hours: 6)),
        isTrue,
      );
    });
  });

  group('T-066 QA run', () {
    late base.Rig r;
    setUp(() async {
      r = base.Rig();
      await r.login();
      r.platform.fetchStoriesResults.fallback = const Ok({});
      r.platform.refreshUserResults.fallback = const Ok(
        RemoteUser(
          remoteUserId: '1',
          username: 'u1',
          followedByViewer: true,
          blockedByViewer: false,
        ),
      );
    });

    test('future last-check target is checked in a periodic run', () async {
      await r.add('1');
      final t = await r.targets.insert(
        s
            .target(
              remoteUserId: '9',
              username: 'u9',
              lastStoriesCheckAt: now.add(const Duration(days: 1)),
            )
            .copyWith(addedAt: now.subtract(const Duration(days: 90))),
      );
      await r.go();
      expect(r.asked, contains('9'));
      expect(t.id, isNonZero);
    });

    test('paused targets are not checked even if never checked', () async {
      final p = await r.add('1');
      await r.targets.update(p.copyWith(status: TargetStatus.paused));
      await r.go();
      expect(r.asked, isEmpty);
    });

    test('nothing due makes no governor-visible call at all', () async {
      await r.add('1', ago: const Duration(minutes: 3));
      await r.add(
        '2',
        ago: const Duration(minutes: 40),
        cadence: CheckCadence.rarely,
      );
      await r.go();
      expect(r.platform.calls, isEmpty);
    });

    test('failed check does not stamp; target stays due', () async {
      final a = await r.add('1', ago: const Duration(hours: 8));
      r.platform.fetchStoriesResults.fallback = const Err(NetworkFailure());
      await r.go();
      expect(
        (await r.targets.getById(a.id))!.lastStoriesCheckAt,
        a.lastStoriesCheckAt,
      );
      expect(await r.run.dueStoryCount(), 1);
    });

    test(
      'expired-session account still records a run (no silent idle)',
      () async {
        await r.add('1');
        final acc = (await r.accounts.getPrimary())!;
        await r.accounts.upsert(
          acc.copyWith(status: AccountStatus.needsRelogin),
        );
        await r.go();
        expect(r.platform.calls, isEmpty);
        expect(await r.checkRuns.lastFinished(CheckScope.stories), isNotNull);
      },
    );
  });
}
