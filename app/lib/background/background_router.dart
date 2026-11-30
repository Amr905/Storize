import 'package:storize_app/background/task_router.dart';
import 'package:storize_app/core/check_lease.dart';
import 'package:storize_app/core/composition.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

/// Builds the [TaskRouter] of [c]: each task name goes to its use case.
///
/// `check-*` tasks use [RunCheck] then [DownloadPending] (the posts check also
/// runs [SyncHighlights] and starts the `history` chain); `history` uses
/// [BackfillHistory] then [DownloadPending]; `download` uses
/// [DownloadPending]; `retention` uses [ApplyRetention]; `update-check` uses
/// the update checker and records the check time.
TaskRouter routerFor(AppComposition c) => TaskRouter(
  runCheck: c.runCheck.call,
  download: c.downloadPending.run,
  retention: c.applyRetention.call,
  updateCheck: () => runUpdateCheck(c),
  settings: c.settings,
  clock: c.clock,
  enqueuer: c.parts.enqueuer,
  history: c.backfillHistory.runDue,
  historyProbe: c.backfillHistory.hasRunning,
  highlights: c.syncHighlights.runDue,
  resolvePending: c.resolvePendingTargets.run,
  dailySummary: _dailySummaryFor(c),
  expiry: c.expiryWatch?.run,
  profilePass: c.profileHistoryPass.run,
  move: c.moveLibrary?.run,
  moveNotifier: c.parts.moveNotifier,
  moveScheduler: c.parts.moveScheduler,
  checkLease: checkLeaseFor(c),
  carryOver: switch (c.parts.enqueuer) {
    final CarryOverScheduler scheduler => scheduler,
    _ => null,
  },
  carryOverBudgetDelay: () async {
    final account = await c.accounts.getActive();
    if (account == null) return TaskRouter.carryOverFloor;
    return c.governor.timeUntilAffordable(account.id);
  },
  dueStories: c.runCheck.dueStoryCount,
  log: c.log,
  notifier: c.parts.notifications,
  activeTargets: (scope, targetId) async {
    final stories = scope == CheckScope.stories;
    final all = await c.targets.listActive(scope);
    return all
        .where(
          (t) =>
              t.status == TargetStatus.active &&
              t.platform == c.platform.id &&
              (targetId == null || t.id == targetId) &&
              (stories ? t.trackStories : (t.trackPosts || t.trackReels)),
        )
        .length;
  },
);

/// The FR-78 daily summary task of [c], or null when the scheduler cannot
/// register the daily run (only the WorkManager scheduler can).
DailySummaryTask? _dailySummaryFor(AppComposition c) {
  final enqueuer = c.parts.enqueuer;
  return switch (enqueuer) {
    final DailySummaryScheduler scheduler => DailySummaryTask(
      settings: c.settings,
      content: c.content,
      clock: c.clock,
      scheduler: scheduler,
    ),
    _ => null,
  };
}

/// Runs the GitHub release check and stores the time (`lastUpdateCheckAt`).
///
/// The checker never throws and returns `UpdateNone` on any failure. Showing
/// the result is T-023; here only the time is kept, so the UI can show "last
/// checked" and a failed check is not repeated before the next period.
Future<void> runUpdateCheck(AppComposition c) async {
  final state = await c.parts.updateChecker.checkForUpdate(
    currentVersion: c.parts.currentVersion,
  );
  final now = c.clock.now();
  await c.settings.update((s) => s.copyWith(lastUpdateCheckAt: now));
  c.log.log(
    LogLevel.info,
    'background',
    'update_check state=${state.runtimeType}',
  );
}

/// The check lease of [c]'s isolate (T-061). Foreground "Check now" and the
/// background check tasks take it, so they never check at the same time.
CheckLease checkLeaseFor(AppComposition c) => CheckLease(
  leases: c.leases,
  clock: c.clock,
  holder: c.background ? 'bg-check' : 'ui-check',
);
