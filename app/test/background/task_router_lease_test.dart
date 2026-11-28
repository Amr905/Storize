import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/background/task_router.dart';
import 'package:storize_app/core/check_lease.dart';
import 'package:storize_data/scheduler/scheduler.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';

final DateTime _t0 = DateTime.utc(2026, 11, 28, 9);

final class _Enqueuer implements DownloadEnqueuer {
  @override
  Future<void> enqueueDownload({required bool wifiOnly}) async {}

  @override
  Future<void> enqueueHistory({
    required bool wifiOnly,
    required Duration delay,
    bool fromHistoryTask = false,
  }) async {}
}

void main() {
  late FakeClock clock;
  late FakeGovernorLeaseRepo leases;
  late int checks;
  late TaskRouter router;

  setUp(() {
    clock = FakeClock(_t0);
    leases = FakeGovernorLeaseRepo(clock);
    checks = 0;
    router = TaskRouter(
      runCheck: ({required scope, required trigger, targetId, deadline}) async {
        checks++;
        return CheckRunResult(
          run: CheckRun(
            id: 1,
            scope: scope,
            trigger: trigger,
            startedAt: _t0,
            result: CheckResult.ok,
          ),
          newContentIds: const [],
        );
      },
      download: ({deadline, policy = ExtractionPolicy.directOnly}) async =>
          DownloadPendingResult(
            stopReason: DownloadStopReason.completed,
            remaining: 0,
            counts: const [],
            failures: const [],
          ),
      retention: () async => null,
      updateCheck: () async => null,
      settings: FakeSettingsRepo(),
      clock: clock,
      enqueuer: _Enqueuer(),
      checkLease: CheckLease(leases: leases, clock: clock, holder: 'bg-check'),
    );
  });

  test('a check task does not run while the foreground holds the lease and '
      'asks for a retry', () async {
    await leases.acquire(
      accountId: CheckLease.key,
      holder: 'ui-check',
      ttl: CheckLease.ttl,
      initialBucket: GovernorBucket(tokens: 0, lastRefillAt: _t0),
    );
    expect(await router.route(TaskNames.checkStories), isFalse);
    expect(checks, 0);
  });

  test('a check task runs and frees the lease when nobody holds it', () async {
    expect(await router.route(TaskNames.checkPosts), isTrue);
    expect(checks, 1);
    final other = await leases.acquire(
      accountId: CheckLease.key,
      holder: 'ui-check',
      ttl: CheckLease.ttl,
      initialBucket: GovernorBucket(tokens: 0, lastRefillAt: _t0),
    );
    expect(other, isNotNull);
  });
}
