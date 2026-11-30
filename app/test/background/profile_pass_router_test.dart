import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/background/task_router.dart';
import 'package:storize_data/scheduler/scheduler.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';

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
  final List<String> order = [];
  final FakeDiagnosticLog log = FakeDiagnosticLog();
  Exception? passError;
  CheckResult result = CheckResult.ok;
  int? passTarget;
  DateTime? passDeadline;

  TaskRouter get router {
    final t0 = DateTime.utc(2026, 11, 30, 8);
    return TaskRouter(
      runCheck: ({required scope, required trigger, targetId, deadline}) async {
        order.add('check-${scope.name}');
        return CheckRunResult(
          run: CheckRun(
            id: 1,
            scope: scope,
            trigger: trigger,
            startedAt: t0,
            result: result,
          ),
          newContentIds: const [],
        );
      },
      download: ({deadline, policy = ExtractionPolicy.directOnly}) async {
        order.add('download');
        return DownloadPendingResult(
          stopReason: DownloadStopReason.completed,
          remaining: 0,
          counts: const [],
          failures: const [],
        );
      },
      retention: () async => null,
      updateCheck: () async => null,
      settings: FakeSettingsRepo(),
      clock: FakeClock(t0),
      enqueuer: _Enqueuer(),
      log: log,
      profilePass: ({deadline, targetId}) async {
        order.add('profile');
        passTarget = targetId;
        passDeadline = deadline;
        if (passError != null) throw passError!;
        return const ProfileHistoryPassResult(looked: 2, saved: 1);
      },
    );
  }
}

void main() {
  test('a scheduled posts check ends with the profile pass', () async {
    final r = _Rig();
    expect(await r.router.route(TaskNames.checkPosts), isTrue);
    expect(r.order, containsAllInOrder(['check-posts', 'profile', 'download']));
    expect(r.passDeadline, isNotNull);
    expect(
      r.log.entries.map((e) => e.message),
      contains(startsWith('profile_pass looked=2')),
    );
  });

  test('a story check does not run the profile pass', () async {
    final r = _Rig();
    await r.router.route(TaskNames.checkStories);
    expect(r.order, isNot(contains('profile')));
  });

  test('a manual (Check now) posts task does not run the pass', () async {
    final r = _Rig();
    await r.router.route(TaskNames.checkPosts, {TaskNames.inputManual: true});
    expect(r.order, isNot(contains('profile')));
  });

  test('a lost session skips the pass', () async {
    final r = _Rig()..result = CheckResult.skippedSession;
    await r.router.route(TaskNames.checkPosts);
    expect(r.order, isNot(contains('profile')));
  });

  test('a failing pass never fails the check', () async {
    final r = _Rig()
      ..passError = const FormatException('secret-bio https://x.invalid');
    expect(await r.router.route(TaskNames.checkPosts), isTrue);
    expect(r.order, containsAllInOrder(['profile', 'download']));
    final text = r.log.entries.map((e) => e.message).join('\n');
    expect(text, contains('profile_pass_failed type=FormatException'));
    expect(text, isNot(contains('secret-bio')));
  });
}
