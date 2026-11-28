import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/core/check_lease.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_instagram/governor/governor.dart';

final DateTime _t0 = DateTime.utc(2026, 11, 28, 9);

Future<bool> _other(FakeGovernorLeaseRepo r, String holder) async =>
    await r.acquire(
      accountId: CheckLease.key,
      holder: holder,
      ttl: CheckLease.ttl,
      initialBucket: GovernorBucket(tokens: 0, lastRefillAt: _t0),
    ) !=
    null;

void main() {
  test('QA: a lease left by a killed process expires after the ttl', () async {
    final clock = FakeClock(_t0);
    final repo = FakeGovernorLeaseRepo(clock);
    expect(await _other(repo, 'ui-check'), isTrue); // never released
    final bg = CheckLease(leases: repo, clock: clock, holder: 'bg-check');
    expect(await bg.acquire(), isFalse);
    clock.advance(CheckLease.ttl + const Duration(seconds: 1));
    expect(await bg.acquire(), isTrue);
    await bg.release();
  });

  test('QA: renewal keeps a long run alive past the ttl', () {
    fakeAsync((async) {
      final clock = FakeClock(_t0);
      final repo = FakeGovernorLeaseRepo(clock);
      final fg = CheckLease(leases: repo, clock: clock, holder: 'ui-check');
      var got = false;
      unawaited(fg.acquire().then((v) => got = v));
      async.flushMicrotasks();
      expect(got, isTrue);
      // 6 minutes of work: the clock moves, the renew timer fires.
      for (var i = 0; i < 12; i++) {
        clock.advance(const Duration(seconds: 30));
        async.elapse(const Duration(seconds: 30));
      }
      var other = true;
      unawaited(_other(repo, 'bg-check').then((v) => other = v));
      async.flushMicrotasks();
      expect(other, isFalse);
      unawaited(fg.release());
      async.flushMicrotasks();
    });
  });

  test(
    'QA: nested acquire in one isolate: first release keeps it held',
    () async {
      final clock = FakeClock(_t0);
      final repo = FakeGovernorLeaseRepo(clock);
      final a = CheckLease(leases: repo, clock: clock, holder: 'bg-check');
      expect(await a.acquire(), isTrue);
      expect(await a.acquire(), isTrue);
      await a.release();
      expect(await _other(repo, 'ui-check'), isFalse);
      await a.release();
      expect(await _other(repo, 'ui-check'), isTrue);
    },
  );

  test(
    'QA: interactive priority stays inside the run, background after',
    () async {
      await RequestGovernor.withPriority(RequestPriority.background, () async {
        await RequestGovernor.withPriority(
          RequestPriority.interactive,
          () async {
            expect(
              RequestGovernor.currentPriority,
              RequestPriority.interactive,
            );
          },
        );
        expect(RequestGovernor.currentPriority, RequestPriority.background);
      });
    },
  );
}
