// T-071 (FR-88): one WebView at a time across logins, and a login's request
// budget is its own.
import 'package:flutter_test/flutter_test.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_instagram/governor/governor.dart';
import 'package:storize_instagram/platform/platform.dart';
import 'package:storize_model/storize_model.dart';

import '../governor/fake_time.dart';

void main() {
  test(
    'the WebView lease is global: login B waits until login A let go',
    () async {
      final time = FakeTime();
      final lease = GovernorWebViewLease(
        repo: FakeGovernorLeaseRepo(time.clock),
        clock: time.clock,
        instanceId: 'ui',
      );
      expect(await lease.tryAcquire('inpage:1'), isTrue);
      expect(await lease.tryAcquire('inpage:2'), isFalse);
      await lease.release('inpage:1');
      expect(await lease.tryAcquire('inpage:2'), isTrue);
      await lease.release('inpage:2');
    },
  );

  test('budgets and pauses are per login', () async {
    final time = FakeTime();
    final governor = RequestGovernor(
      leases: FakeGovernorLeaseRepo(time.clock),
      clock: time.clock,
      holder: 'h',
      config: const GovernorConfig(
        jitterMin: Duration.zero,
        jitterMax: Duration.zero,
      ),
      delay: time.delay,
    );
    final burst = governor.config.burst;
    for (var i = 0; i < burst; i++) {
      await time.drive(
        governor.run(accountId: 1, cost: RequestCost.api, call: () async {}),
      );
    }
    expect(await governor.remainingTokens(1), lessThan(1));
    expect(await governor.remainingTokens(2), burst.toDouble());
    // B still runs at once.
    await time.drive(
      governor.run(accountId: 2, cost: RequestCost.api, call: () async {}),
    );
    // A rate limit on A pauses A only.
    await time.drive(
      governor.reportRateLimited(1, const RateLimited(Duration(minutes: 10))),
    );
    expect(await governor.isPaused(1), isTrue);
    expect(await governor.isPaused(2), isFalse);
    // The sum of the budgets is what the app can spend.
    final total =
        await governor.remainingTokens(1) + await governor.remainingTokens(2);
    expect(total, closeTo(burst - 1, 1));
  });
}
