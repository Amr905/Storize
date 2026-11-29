import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/background/task_router.dart';
import 'package:storize_data/scheduler/scheduler.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';

final DateTime _t0 = DateTime.utc(2026, 11, 29, 8);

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

final class _Rig {
  _Rig({
    this.result = CheckResult.ok,
    this.errorCode,
    this.retryAfter,
    this.budgetDelay = const Duration(minutes: 20),
    bool withScheduler = true,
    this.budgetThrows = false,
  }) : scheduler = withScheduler ? FakeScheduler() : null;

  final CheckResult result;
  final String? errorCode;
  final Duration? retryAfter;
  final Duration budgetDelay;
  final bool budgetThrows;
  final FakeScheduler? scheduler;
  int budgetReads = 0;

  late final TaskRouter router = TaskRouter(
    runCheck: ({required scope, required trigger, targetId, deadline}) async =>
        CheckRunResult(
          run: CheckRun(
            id: 1,
            scope: scope,
            trigger: trigger,
            startedAt: _t0,
            result: result,
            errorCode: errorCode,
          ),
          newContentIds: const [],
          retryAfter: retryAfter,
        ),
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
    clock: FakeClock(_t0),
    enqueuer: _Enqueuer(),
    historyProbe: ({staleFor}) async => true,
    carryOver: scheduler,
    carryOverBudgetDelay: () async {
      budgetReads++;
      if (budgetThrows) throw StateError('boom');
      return budgetDelay;
    },
  );

  List<({CheckScope scope, Duration delay, int slot})> get calls =>
      scheduler!.carryOverCalls;
}

void main() {
  group('T-063 carry-over after a budget stop', () {
    test(
      'schedules the rest when the bucket has tokens for 5 targets',
      () async {
        final r = _Rig(result: CheckResult.partial, errorCode: 'deadline');
        await r.router.route(TaskNames.checkPosts);
        expect(r.calls, [
          (
            scope: CheckScope.posts,
            delay: const Duration(minutes: 20),
            slot: 1,
          ),
        ]);
      },
    );

    test('a short wait is raised to the floor (no tight loop)', () async {
      final r = _Rig(
        result: CheckResult.partial,
        errorCode: 'deadline',
        budgetDelay: Duration.zero,
      );
      await r.router.route(TaskNames.checkStories);
      expect(r.calls.single.delay, TaskRouter.carryOverFloor);
      expect(r.calls.single.scope, CheckScope.stories);
    });

    test('a very long wait is capped at a day', () async {
      final r = _Rig(
        result: CheckResult.partial,
        errorCode: 'deadline',
        budgetDelay: const Duration(days: 9),
      );
      await r.router.route(TaskNames.checkPosts);
      expect(r.calls.single.delay, TaskRouter.carryOverCeiling);
    });

    test('a carry-over run asks for the other slot (keep policy)', () async {
      final r = _Rig(result: CheckResult.partial, errorCode: 'deadline');
      await r.router.route(TaskNames.checkPosts, {TaskNames.inputCarryOver: 1});
      expect(r.calls.single.slot, 2);
      final r2 = _Rig(result: CheckResult.partial, errorCode: 'deadline');
      await r2.router.route(TaskNames.checkPosts, {
        TaskNames.inputCarryOver: 2,
      });
      expect(r2.calls.single.slot, 1);
    });
  });

  group('T-063 carry-over after an Instagram pause', () {
    test('starts when the pause ends, plus a minute of slack', () async {
      final r = _Rig(
        result: CheckResult.rateLimited,
        errorCode: 'rate_limited',
        retryAfter: const Duration(minutes: 45),
      );
      await r.router.route(TaskNames.checkStories);
      expect(r.calls.single.delay, const Duration(minutes: 46));
      expect(r.budgetReads, 0, reason: 'a pause is not a budget stop');
    });

    test('a pause without a hint uses the default 15 minutes', () async {
      final r = _Rig(
        result: CheckResult.rateLimited,
        errorCode: 'rate_limited',
      );
      await r.router.route(TaskNames.checkStories);
      expect(r.calls.single.delay, const Duration(minutes: 16));
    });

    test('a short pause is raised to the floor', () async {
      final r = _Rig(
        result: CheckResult.rateLimited,
        errorCode: 'rate_limited',
        retryAfter: const Duration(seconds: 10),
      );
      await r.router.route(TaskNames.checkStories);
      expect(r.calls.single.delay, TaskRouter.carryOverFloor);
    });
  });

  group('T-063 no carry-over', () {
    test('a finished run schedules nothing', () async {
      final r = _Rig();
      await r.router.route(TaskNames.checkPosts);
      expect(r.calls, isEmpty);
    });

    test('a session problem or other failure schedules nothing', () async {
      for (final (result, code) in [
        (CheckResult.failed, 'session_needs_relogin'),
        (CheckResult.failed, 'network'),
        (CheckResult.skippedSession, 'session_not_active'),
        (CheckResult.partial, 'target_error'),
      ]) {
        final r = _Rig(result: result, errorCode: code);
        await r.router.route(TaskNames.checkPosts);
        expect(r.calls, isEmpty, reason: '$result $code');
      }
    });

    test('a check of one account schedules nothing', () async {
      final r = _Rig(result: CheckResult.partial, errorCode: 'deadline');
      await r.router.route(TaskNames.checkPosts, {
        TaskNames.inputManual: true,
        TaskNames.inputTargetId: 3,
      });
      expect(r.calls, isEmpty);
    });

    test('the debug unmetered check schedules nothing', () async {
      final r = _Rig(result: CheckResult.partial, errorCode: 'deadline');
      await r.router.route(TaskNames.checkPosts, {
        TaskNames.inputManual: true,
        TaskNames.inputManualUnmetered: true,
      });
      expect(r.calls, isEmpty);
    });

    test('a scheduler that cannot carry over is skipped quietly', () async {
      final r = _Rig(
        result: CheckResult.partial,
        errorCode: 'deadline',
        withScheduler: false,
      );
      expect(await r.router.route(TaskNames.checkPosts), isTrue);
    });

    test('a failing budget read never fails the task', () async {
      final r = _Rig(
        result: CheckResult.partial,
        errorCode: 'deadline',
        budgetThrows: true,
      );
      expect(await r.router.route(TaskNames.checkPosts), isTrue);
      expect(r.calls, isEmpty);
    });
  });
}
