// ignore_for_file: cascade_invocations, test setup reads better as statements.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/core/check_lease.dart';
import 'package:storize_app/core/foreground_check_now.dart';
import 'package:storize_app/features/library/library_services.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_instagram/governor/governor.dart';
import 'package:storize_instagram/page/user_initiated.dart';
import 'package:storize_model/storize_model.dart';

final DateTime _t0 = DateTime.utc(2026, 11, 28, 9);

CheckRunResult _run(
  CheckScope scope, {
  List<int> ids = const [],
  CheckResult result = CheckResult.ok,
  String? errorCode,
  int failed = 0,
  int checked = 1,
  Duration? retryAfter,
}) => CheckRunResult(
  run: CheckRun(
    id: 1,
    scope: scope,
    trigger: CheckTrigger.manualAll,
    startedAt: _t0,
    result: result,
    errorCode: errorCode,
    targetsChecked: checked,
  ),
  newContentIds: ids,
  failedTargets: failed,
  retryAfter: retryAfter,
);

DownloadPendingResult _saved(int contents) => DownloadPendingResult(
  stopReason: DownloadStopReason.completed,
  remaining: 0,
  counts: [
    DownloadCounts(
      targetId: 1,
      kind: ContentKind.story,
      files: contents,
      contents: contents,
      failed: 0,
      removed: 0,
    ),
  ],
  failures: const [],
);

class _Rig {
  _Rig() {
    clock = FakeClock(_t0);
    leases = FakeGovernorLeaseRepo(clock);
    lease = CheckLease(
      leases: leases,
      clock: clock,
      holder: 'ui-check',
      delay: (d) async => clock.advance(d),
    );
    scheduler = FakeScheduler();
  }

  late final FakeClock clock;
  late final FakeGovernorLeaseRepo leases;
  late final CheckLease lease;
  late final FakeScheduler scheduler;

  final List<({CheckScope scope, CheckTrigger trigger, int? targetId})> checks =
      [];
  final List<Set<int>> downloads = [];
  final List<bool> userInitiated = [];
  final List<RequestPriority> priorities = [];
  int closed = 0;

  Map<CheckScope, CheckRunResult> results = {
    CheckScope.stories: _run(CheckScope.stories, ids: [1, 2]),
    CheckScope.posts: _run(CheckScope.posts, ids: [3]),
  };
  Exception? runError;
  Exception? downloadError;
  Completer<void>? gate;

  ForegroundCheckNowAction action({bool unmetered = false}) =>
      ForegroundCheckNowAction(
        runCheck:
            ({
              required scope,
              required trigger,
              targetId,
              deadline,
            }) async {
              checks.add((scope: scope, trigger: trigger, targetId: targetId));
              userInitiated.add(isUserInitiatedRun);
              priorities.add(RequestGovernor.currentPriority);
              final g = gate;
              if (g != null) await g.future;
              final e = runError;
              if (e != null) throw e;
              return results[scope]!;
            },
        download: ({required policy, required onlyContentIds}) async {
          downloads.add(onlyContentIds);
          final e = downloadError;
          if (e != null) throw e;
          return _saved(onlyContentIds.length);
        },
        lease: lease,
        scheduler: scheduler,
        closeInPage: () async => closed++,
        unmetered: unmetered,
      );
}

void main() {
  test('runs stories and posts once each, in one user-initiated run, '
      'and downloads the new ids', () async {
    final rig = _Rig();
    final result = await rig.action().call();

    expect(rig.checks.map((c) => c.scope), [
      CheckScope.stories,
      CheckScope.posts,
    ]);
    expect(
      rig.checks.every((c) => c.trigger == CheckTrigger.manualAll),
      isTrue,
    );
    expect(rig.userInitiated, [true, true]);
    expect(rig.priorities, everyElement(RequestPriority.interactive));
    expect(rig.downloads, [
      {1, 2},
      {3},
    ]);
    // One in-page session, closed once at the end.
    expect(rig.closed, 1);
    expect(result, const CheckNowResult(newItems: 3));
    expect(rig.scheduler.checkNowCalls, isEmpty);
  });

  test('one target: passes its id and the manual-one trigger', () async {
    final rig = _Rig();
    await rig.action().call(targetId: 7);
    expect(rig.checks.map((c) => c.targetId), [7, 7]);
    expect(
      rig.checks.every((c) => c.trigger == CheckTrigger.manualOne),
      isTrue,
    );
  });

  test('zero new items says nothing new only after the run', () async {
    final rig = _Rig();
    rig.results = {
      CheckScope.stories: _run(CheckScope.stories),
      CheckScope.posts: _run(CheckScope.posts),
    };
    final gate = rig.gate = Completer<void>();
    final future = rig.action().call();
    var done = false;
    unawaited(future.whenComplete(() => done = true));
    await Future<void>.delayed(Duration.zero);
    expect(done, isFalse);
    expect(rig.checks, isNotEmpty);

    gate.complete();
    final result = await future;
    expect(result, const CheckNowResult());
    expect(rig.downloads, isEmpty);
  });

  test('partial: counts the accounts that could not be checked', () async {
    final rig = _Rig();
    rig.results = {
      CheckScope.stories: _run(
        CheckScope.stories,
        ids: [1, 2, 3],
        result: CheckResult.partial,
        failed: 1,
      ),
      CheckScope.posts: _run(CheckScope.posts),
    };
    final result = await rig.action().call();
    expect(result.newItems, 3);
    expect(result.failedAccounts, 1);
    expect(result.failed, isFalse);
  });

  test('a lease held by a background check gives "already running" after '
      'the wait, and nothing runs', () async {
    final rig = _Rig();
    await rig.leases.acquire(
      accountId: CheckLease.key,
      holder: 'bg-check',
      ttl: CheckLease.ttl,
      initialBucket: GovernorBucket(tokens: 0, lastRefillAt: _t0),
    );
    final result = await rig.action().call();
    expect(result.issue, CheckNowIssue.busy);
    expect(rig.checks, isEmpty);
    expect(
      rig.clock.now().difference(_t0),
      greaterThanOrEqualTo(
        const Duration(seconds: 20),
      ),
    );
  });

  test('a lease freed during the wait lets the check run', () async {
    final rig = _Rig();
    await rig.leases.acquire(
      accountId: CheckLease.key,
      holder: 'bg-check',
      ttl: CheckLease.ttl,
      initialBucket: GovernorBucket(tokens: 0, lastRefillAt: _t0),
    );
    var polls = 0;
    final lease = CheckLease(
      leases: rig.leases,
      clock: rig.clock,
      holder: 'ui-check',
      delay: (d) async {
        rig.clock.advance(d);
        if (++polls == 3) {
          await rig.leases.release(
            accountId: CheckLease.key,
            holder: 'bg-check',
          );
        }
      },
    );
    expect(await lease.acquire(wait: const Duration(seconds: 20)), isTrue);
    await lease.release();
  });

  test('the lease is released after the run, also after a failure', () async {
    final rig = _Rig();
    rig.runError = Exception('boom');
    await rig.action().call();
    final held = await rig.leases.acquire(
      accountId: CheckLease.key,
      holder: 'bg-check',
      ttl: CheckLease.ttl,
      initialBucket: GovernorBucket(tokens: 0, lastRefillAt: _t0),
    );
    expect(held, isNotNull);
  });

  test(
    'no double run: a second call while one runs is "already running" '
    'and the background router skips while the foreground holds the lease',
    () async {
      final rig = _Rig();
      final gate = rig.gate = Completer<void>();
      final first = rig.action();
      final running = first.call();
      await Future<void>.delayed(Duration.zero);
      expect((await first.call()).issue, CheckNowIssue.busy);

      // A background isolate (other holder) cannot take the lease meanwhile.
      final bg = CheckLease(
        leases: rig.leases,
        clock: rig.clock,
        holder: 'bg-check',
      );
      expect(await bg.acquire(), isFalse);

      gate.complete();
      await running;
      expect(
        rig.checks.where((c) => c.scope == CheckScope.stories),
        hasLength(1),
      );
      expect(await bg.acquire(), isTrue);
      await bg.release();
    },
  );

  test('a transient failure queues the background check', () async {
    final rig = _Rig();
    rig.results = {
      CheckScope.stories: _run(
        CheckScope.stories,
        result: CheckResult.failed,
        errorCode: 'network',
        failed: 2,
        checked: 0,
      ),
      CheckScope.posts: _run(
        CheckScope.posts,
        result: CheckResult.failed,
        errorCode: 'network',
        failed: 2,
        checked: 0,
      ),
    };
    final result = await rig.action().call(targetId: 4);
    expect(result.failed, isTrue);
    expect(result.issue, CheckNowIssue.offline);
    expect(result.queuedInBackground, isTrue);
    expect(rig.scheduler.checkNowCalls, [
      (scope: CheckScope.all, targetId: 4),
    ]);
    expect(rig.closed, 1);
  });

  test(
    'an exception queues the background check and closes the page',
    () async {
      final rig = _Rig();
      rig.runError = Exception('boom');
      final result = await rig.action().call();
      expect(result.failed, isTrue);
      expect(rig.scheduler.checkNowCalls, hasLength(1));
      expect(rig.closed, 1);
    },
  );

  test('a failing download queues the background check', () async {
    final rig = _Rig();
    rig.downloadError = Exception('disk');
    final result = await rig.action().call();
    expect(result.failed, isTrue);
    expect(rig.scheduler.checkNowCalls, hasLength(1));
  });

  test('a rate limit stops the run and reports the minutes', () async {
    final rig = _Rig();
    rig.results = {
      CheckScope.stories: _run(
        CheckScope.stories,
        ids: [1],
        result: CheckResult.rateLimited,
        errorCode: 'rate_limited',
        retryAfter: const Duration(minutes: 7, seconds: 10),
      ),
      CheckScope.posts: _run(CheckScope.posts),
    };
    final result = await rig.action().call();
    expect(result.issue, CheckNowIssue.rateLimited);
    expect(result.retryMinutes, 8);
    expect(result.newItems, 1);
    expect(rig.checks.map((c) => c.scope), [CheckScope.stories]);
    expect(rig.scheduler.checkNowCalls, isEmpty);
  });

  test('a lost session stops the run with the session message', () async {
    final rig = _Rig();
    rig.results = {
      CheckScope.stories: _run(
        CheckScope.stories,
        result: CheckResult.failed,
        errorCode: 'session_needs_relogin',
        checked: 0,
      ),
      CheckScope.posts: _run(CheckScope.posts),
    };
    final result = await rig.action().call();
    expect(result.issue, CheckNowIssue.sessionInvalid);
    expect(rig.checks, hasLength(1));
  });

  test('the debug variant runs the same foreground run', () async {
    final rig = _Rig();
    final result = await rig.action(unmetered: true).call();
    expect(result.newItems, 3);
    expect(rig.checks, hasLength(2));
  });
}
