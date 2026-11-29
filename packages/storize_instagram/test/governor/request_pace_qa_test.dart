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

void main() {
  RequestGovernor build(
    FakeTime t,
    FakeGovernorLeaseRepo r,
    RequestPace p, {
    bool unmetered = false,
  }) => RequestGovernor(
    leases: r,
    clock: t.clock,
    holder: 'qa',
    config: GovernorConfig.forPace(p, base: _base),
    delay: t.delay,
    random: _Mid(),
    allowUnmetered: unmetered,
  );

  for (final p in RequestPace.values) {
    test(
      'QA ${p.name}: rate limit pauses; interactive uses the reserve',
      () async {
        final t = FakeTime();
        final r = FakeGovernorLeaseRepo(t.clock);
        final g = build(t, r, p);
        // Drain down to the reserve with interactive-free background calls.
        final reserve = GovernorConfig.reserveFor(p.burst);
        for (var i = 0; i < p.burst - reserve; i++) {
          await t.drive(
            g.run(accountId: 1, cost: RequestCost.api, call: () async => 0),
          );
        }
        final before = await g.remainingTokens(1);
        expect(before, closeTo(reserve, 0.01));
        final start = t.clock.now();
        await t.drive(
          g.run(
            accountId: 1,
            cost: RequestCost.api,
            priority: RequestPriority.interactive,
            call: () async => 0,
          ),
        );
        expect(t.clock.now(), start); // no wait
        await t.drive(
          g.run(
            accountId: 1,
            cost: RequestCost.api,
            call: () async => const RateLimited(Duration(minutes: 20)),
          ),
        );
        expect(await g.isPaused(1), isTrue);
      },
    );
  }

  test(
    'QA: shrinking mid-call never makes tokens negative or above cap',
    () async {
      final t = FakeTime();
      final r = FakeGovernorLeaseRepo(t.clock);
      final g = build(t, r, RequestPace.fast);
      await t.drive(
        g.run(
          accountId: 1,
          cost: RequestCost.api,
          call: () async {
            g.updateConfig(
              GovernorConfig.forPace(RequestPace.gentle, base: _base),
            );
            return 0;
          },
        ),
      );
      final tokens = await g.remainingTokens(1);
      expect(tokens, inInclusiveRange(0, 6));
      for (var i = 0; i < 20; i++) {
        await t.drive(
          g.run(accountId: 1, cost: RequestCost.api, call: () async => 0),
        );
        expect((await r.read(1))!.bucket.tokens, greaterThanOrEqualTo(-0.001));
      }
    },
  );

  test('QA: unmetered mode does not wait at any pace', () async {
    final t = FakeTime();
    final r = FakeGovernorLeaseRepo(t.clock);
    final g = build(t, r, RequestPace.gentle, unmetered: true);
    final start = t.clock.now();
    await t.drive(
      RequestGovernor.runUnmetered(() async {
        for (var i = 0; i < 30; i++) {
          await g.run(accountId: 1, cost: RequestCost.api, call: () async => 0);
        }
      }),
    );
    expect(
      t.clock.now().difference(start),
      lessThan(const Duration(minutes: 2)),
    );
  });

  test('QA: timeUntilAffordable with an empty bucket is positive', () async {
    final t = FakeTime();
    final r = FakeGovernorLeaseRepo(t.clock);
    final g = build(t, r, RequestPace.normal);
    for (var i = 0; i < 10; i++) {
      await t.drive(
        g.run(accountId: 1, cost: RequestCost.api, call: () async => 0),
      );
    }
    final d = await g.timeUntilAffordable(1);
    expect(d, greaterThan(Duration.zero));
    expect(d, lessThan(const Duration(hours: 1)));
  });
}
