import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_instagram/governor/governor.dart';
import 'package:storize_model/storize_model.dart';

import 'fake_time.dart';

final class _Mid implements Random {
  @override
  double nextDouble() => 0.5;
  @override
  int nextInt(int max) => 0;
  @override
  bool nextBool() => false;
}

const _base = GovernorConfig(
  jitterMin: Duration.zero,
  jitterMax: Duration.zero,
);

final class _Rig {
  _Rig(RequestPace pace) {
    repo = FakeGovernorLeaseRepo(time.clock);
    governor = RequestGovernor(
      leases: repo,
      clock: time.clock,
      holder: 'ui',
      config: GovernorConfig.forPace(pace, base: _base),
      delay: time.delay,
      random: _Mid(),
    );
  }

  final FakeTime time = FakeTime();
  late final FakeGovernorLeaseRepo repo;
  late final RequestGovernor governor;

  void pace(RequestPace pace) =>
      governor.updateConfig(GovernorConfig.forPace(pace, base: _base));

  /// One call; returns how long it waited on the fake clock.
  Future<Duration> call({RequestPriority? priority}) async {
    final start = time.clock.now();
    await time.drive(
      governor.run(
        accountId: 1,
        cost: RequestCost.api,
        priority: priority,
        call: () async => 0,
      ),
    );
    return time.clock.now().difference(start);
  }

  Future<void> calls(int n) async {
    for (var i = 0; i < n; i++) {
      await call();
    }
  }
}

void main() {
  group('config per pace', () {
    test('Gentle, Normal and Fast set the rate and the burst', () {
      final numbers = {
        for (final p in RequestPace.values)
          p: (
            GovernorConfig.forPace(p).callsPerHour,
            GovernorConfig.forPace(p).burst,
          ),
      };
      expect(numbers, {
        RequestPace.gentle: (60, 6),
        RequestPace.normal: (150, 10),
        RequestPace.fast: (300, 15),
      });
    });

    test('everything else comes from the base config', () {
      const base = GovernorConfig(
        jitterMin: Duration(seconds: 7),
        pageLoadCost: 4,
        maxPause: Duration(hours: 5),
      );
      final c = GovernorConfig.forPace(RequestPace.fast, base: base);
      expect(c.jitterMin, const Duration(seconds: 7));
      expect(c.pageLoadCost, 4);
      expect(c.maxPause, const Duration(hours: 5));
      expect(c.defaultRetryAfter, base.defaultRetryAfter);
    });
  });

  group('the interactive reserve scales with the burst', () {
    test('3, or 20 percent of the burst when that is more', () {
      expect(GovernorConfig.reserveFor(6), 3);
      expect(GovernorConfig.reserveFor(10), 3);
      expect(GovernorConfig.reserveFor(15), 3);
      expect(GovernorConfig.reserveFor(20), 4);
      expect(GovernorConfig.reserveFor(50), 10);
      for (final p in RequestPace.values) {
        expect(GovernorConfig.forPace(p).interactiveReserve, 3);
      }
    });

    test('a background call leaves the reserve (Fast: waits for 4)', () async {
      final rig = _Rig(RequestPace.fast);
      await rig.calls(12); // 3 tokens left
      // Interactive may use them at once.
      expect(
        await rig.call(priority: RequestPriority.interactive),
        Duration.zero,
      );
      // 2 left: a background call needs 1 + 3 = 4, so 2 more tokens at 12 s.
      expect(
        await rig.call(priority: RequestPriority.background),
        const Duration(seconds: 24),
      );
    });

    test('the same background wait is longer at Gentle', () async {
      final rig = _Rig(RequestPace.gentle);
      await rig.calls(3); // 3 tokens left, a background call needs 4
      expect(
        await rig.call(priority: RequestPriority.background),
        const Duration(minutes: 1),
      );
    });
  });

  group('a pace change', () {
    test('a smaller burst clamps the stored bucket', () async {
      final rig = _Rig(RequestPace.fast);
      await rig.call(); // 14 of 15 stored
      expect((await rig.repo.read(1))!.bucket.tokens, closeTo(14, 0.01));
      rig.pace(RequestPace.gentle);
      expect(await rig.governor.remainingTokens(1), lessThanOrEqualTo(6));
      await rig.call();
      // The next write stores the clamped value minus the call.
      expect((await rig.repo.read(1))!.bucket.tokens, closeTo(5, 0.01));
    });

    test('the foreground governor refills at the new rate at once', () async {
      final rig = _Rig(RequestPace.gentle);
      await rig.calls(6);
      rig.pace(RequestPace.fast);
      // Empty bucket: one token at 300 an hour is 12 s (Gentle: 60 s).
      expect(await rig.call(), const Duration(seconds: 12));
    });

    test('a larger burst lets the bucket fill further', () async {
      final rig = _Rig(RequestPace.gentle)..pace(RequestPace.fast);
      await rig.time.elapse(const Duration(hours: 1));
      expect(await rig.governor.remainingTokens(1), 15);
    });

    test('a new governor reads the config it is built with (task start)', () {
      final rig = _Rig(RequestPace.normal);
      expect(rig.governor.config.callsPerHour, 150);
      expect(rig.governor.config.burst, 10);
    });
  });

  group('Instagram back-off and the carry-over timing', () {
    test('a rate limit still pauses the account at Fast', () async {
      final rig = _Rig(RequestPace.fast);
      await rig.time.drive(
        rig.governor.run(
          accountId: 1,
          cost: RequestCost.api,
          call: () async => const RateLimited(Duration(minutes: 30)),
        ),
      );
      expect(await rig.governor.isPaused(1), isTrue);
      await expectLater(
        rig.time.drive(
          rig.governor.run(
            accountId: 1,
            cost: RequestCost.api,
            call: () async => 0,
          ),
        ),
        throwsA(isA<GovernorPaused>()),
      );
    });

    test('affordable now with a full bucket', () async {
      final rig = _Rig(RequestPace.fast);
      expect(await rig.governor.timeUntilAffordable(1), Duration.zero);
    });

    test('an empty bucket needs five calls plus the reserve', () async {
      final rig = _Rig(RequestPace.fast);
      await rig.calls(15);
      // 5 + 3 = 8 tokens at 12 s each.
      expect(
        await rig.governor.timeUntilAffordable(1),
        const Duration(seconds: 96),
      );
    });

    test('the need is cut to the burst at Gentle', () async {
      final rig = _Rig(RequestPace.gentle);
      await rig.calls(6);
      // 5 + 3 = 8 is more than 6: wait for a full bucket, 6 tokens at 60 s.
      expect(
        await rig.governor.timeUntilAffordable(1),
        const Duration(minutes: 6),
      );
    });

    test('an active pause is waited out', () async {
      final rig = _Rig(RequestPace.fast);
      await rig.time.drive(
        rig.governor.run(
          accountId: 1,
          cost: RequestCost.api,
          call: () async => const RateLimited(Duration(hours: 2)),
        ),
      );
      expect(
        await rig.governor.timeUntilAffordable(1),
        greaterThanOrEqualTo(
          const Duration(hours: 2) - const Duration(seconds: 1),
        ),
      );
    });
  });
}
