import 'dart:async';

import 'package:storize_app/background/move_notifier.dart';
import 'package:storize_app/core/check_lease.dart';
import 'package:storize_data/scheduler/scheduler.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_instagram/governor/governor.dart';
import 'package:storize_instagram/page/user_initiated.dart';
import 'package:storize_model/storize_model.dart';

/// An optional capability of a [TaskNotifier]: the login alert names the
/// login that needs attention (FR-88). The username is the user's own
/// account and goes to the notification only, never to a log.
abstract interface class LoginAlertNotifier implements TaskNotifier {
  /// Login [accountId] ([username]) changed to [status].
  Future<void> loginLost({
    required int accountId,
    required String username,
    required AccountStatus status,
  });
}

/// Shows the notifications of a finished task (T-022). Implemented by
/// `NotificationService`; tests use a recording fake. Never throws.
abstract interface class TaskNotifier {
  /// The items a run saved, per target and kind (EC-8). [check] is the check
  /// whose stored items the downloads came from, when there was one.
  Future<void> newItemsSaved(
    DownloadPendingResult downloads, {
    CheckRunResult? check,
  });

  /// The session of the active account changed to [status].
  Future<void> sessionChanged(AccountStatus status);

  /// Shows the FR-78 daily summary of [counts] (never called with zero).
  Future<void> dailySummary(SavedCounts counts);

  /// Stories of these accounts expire soon and are not saved yet (FR-82).
  /// Each alert is new: the dedupe is done before.
  Future<void> expiringStories(List<ExpiryAlert> alerts);

  /// The downloads stopped for lack of space.
  Future<void> storageFull();

  /// A check of [accounts] accounts started (silent progress notice).
  Future<void> checkingStarted(int accounts);

  /// The check ended, however it ended: removes the progress notice.
  Future<void> checkingDone();
}

/// How many story targets a periodic check would visit now (FR-83: only the
/// due ones), or null when the cadence is off. Reads local state only.
typedef DueStoryCounter = Future<int?> Function();

/// How many active targets a check of [scope] (and [targetId]) would visit.
typedef ActiveTargetCounter = Future<int> Function(
  CheckScope scope,
  int? targetId,
);

/// How long until the request budget could check at least five more targets
/// (T-063), read from the governor when a run stops on its time budget.
typedef CarryOverBudgetDelay = Future<Duration> Function();

/// Runs [RunCheck] (the use case, or a fake in tests).
typedef CheckRunner = Future<CheckRunResult> Function({
  required CheckScope scope,
  required CheckTrigger trigger,
  int? targetId,
  DateTime? deadline,
});

/// Runs [DownloadPending.run].
typedef DownloadRunner = Future<DownloadPendingResult> Function({
  DateTime? deadline,
  ExtractionPolicy policy,
});

/// Runs [BackfillHistory.runDue]: one page for each running backfill.
typedef HistoryRunner = Future<BackfillPassResult> Function({
  ExtractionPolicy? policy,
  DateTime? deadline,
});

/// Whether a backfill is running ([BackfillHistory.hasRunning]).
typedef HistoryProbe = Future<bool> Function({Duration? staleFor});

/// Runs [SyncHighlights.runDue].
typedef HighlightsRunner = Future<HighlightsResult> Function({
  int? targetId,
  ExtractionPolicy? policy,
  DateTime? deadline,
});

/// Runs [ResolvePendingTargets.run] (FR-73).
typedef PendingResolver = Future<ResolvePendingResult> Function({
  DateTime? deadline,
});

/// The daily profile look of the posts check (FR-84). Gets the task deadline
/// and the target of a single-target run.
typedef ProfilePassRunner = Future<ProfileHistoryPassResult> Function({
  DateTime? deadline,
  int? targetId,
});

/// Runs [ExpiryWatch.run] (FR-82).
typedef ExpiryRunner = Future<ExpiryWatchResult> Function();

/// Runs [MoveLibrary.run] (FR-79).
typedef MoveRunner = Future<MoveLibraryResult> Function(
  StorageTarget target, {
  DateTime? deadline,
  void Function(MoveProgress progress)? onProgress,
});

/// Routes a background task name to its use case (TECH_SPEC section 2,
/// `callbackDispatcher`).
///
/// It returns what the WorkManager worker should report: `true` for done
/// (also for "nothing to do" and for expected failures such as a rate limit
/// or a lost session, which change state and retry on the next period) and
/// `false` only for "retry with back-off" (a network failure, TECH_SPEC
/// section 7, or an unexpected error).
///
/// **The 10-minute rule.** Every task works until `now + budget - startMargin`
/// (9 min minus 30 s).
/// A check task runs [RunCheck] and then the downloads in the same task; when
/// the deadline stops the downloads with files left, a one-off `download` task
/// takes over (never a foreground service).
final class TaskRouter {
  /// Creates the router.
  TaskRouter({
    required this._runCheck,
    required this._download,
    required this._retention,
    required this._updateCheck,
    required this._settings,
    required this._clock,
    required this._enqueuer,
    this._log,
    this._notifier,
    this._activeTargets,
    this._history,
    this._historyProbe,
    this._highlights,
    this._resolvePending,
    this._dailySummary,
    this._expiry,
    this._profilePass,
    this._move,
    this._moveNotifier,
    this._moveScheduler,
    this._checkLease,
    this._carryOver,
    this._carryOverBudgetDelay,
    this._dueStories,
    this.budget = const Duration(minutes: 9),
    this.startMargin = const Duration(seconds: 30),
  });

  /// The time one task may use (about 9 of the 10 minutes WorkManager gives;
  /// in-page runs share one session and need the time, T-050).
  final Duration budget;

  /// No new target is started in the last [startMargin] of the [budget].
  final Duration startMargin;

  /// The input-data key of the debug "Check now, no limit" (dev builds):
  /// `true` runs the check under `RequestGovernor.runUnmetered`.
  static const String inputManualUnmetered = TaskNames.inputManualUnmetered;

  DateTime _deadline() => _clock.now().add(budget - startMargin);

  final CheckRunner _runCheck;
  final DownloadRunner _download;
  final Future<Object?> Function() _retention;
  final Future<Object?> Function() _updateCheck;
  final SettingsRepo _settings;
  final Clock _clock;
  final DownloadEnqueuer _enqueuer;
  final DiagnosticLog? _log;
  final TaskNotifier? _notifier;
  final ActiveTargetCounter? _activeTargets;
  final DueStoryCounter? _dueStories;
  final HistoryRunner? _history;
  final HistoryProbe? _historyProbe;
  final HighlightsRunner? _highlights;
  final PendingResolver? _resolvePending;
  final DailySummaryTask? _dailySummary;
  final ExpiryRunner? _expiry;
  final ProfilePassRunner? _profilePass;
  final MoveRunner? _move;
  final MoveNotifier? _moveNotifier;
  final MoveScheduler? _moveScheduler;
  final CheckLease? _checkLease;
  final CarryOverScheduler? _carryOver;
  final CarryOverBudgetDelay? _carryOverBudgetDelay;

  /// The shortest wait before a carry-over run (T-063). It stops a run that
  /// stops again at once from queueing the next one in a tight loop.
  static const Duration carryOverFloor = Duration(minutes: 5);

  /// Added to the end of an Instagram pause so the run does not start in the
  /// last second of it.
  static const Duration carryOverPauseSlack = Duration(minutes: 1);

  /// The longest wait before a carry-over run.
  static const Duration carryOverCeiling = Duration(hours: 24);

  /// The wait before the next `history` task while backfills run.
  static const Duration historyDelay = Duration(minutes: 1);

  /// The wait after a rate limit.
  static const Duration historyRateLimitDelay = Duration(minutes: 15);

  /// The wait after a pass in which a backfill was deferred (no `doc_id`,
  /// no page tokens, or page mode off). Fixed, so it is also the cap.
  static const Duration historyDeferredDelay = Duration(minutes: 30);

  /// A running backfill whose progress is older than this has no live
  /// `history` chain, so a check starts one.
  static const Duration historyStale = Duration(minutes: 10);

  /// Runs the task [name] with [input] (the WorkManager input data).
  ///
  /// Never throws. An unknown name is logged and reported as done, so it is
  /// not retried forever (a task left over from an older version).
  Future<bool> route(String name, [Map<String, dynamic>? input]) async {
    try {
      switch (name) {
        case TaskNames.checkStories:
          return await _check(CheckScope.stories, input);
        case TaskNames.checkPosts:
          return await _check(CheckScope.posts, input);
        case TaskNames.download:
          return await _downloadTask();
        case TaskNames.history:
          return await _historyTask();
        case TaskNames.retention:
          await _retention();
          return true;
        case TaskNames.updateCheck:
          await _updateCheck();
          return true;
        case TaskNames.dailySummary:
          return await _dailySummaryTask();
        case TaskNames.moveLibrary:
          return await _moveTask(input);
        default:
          _log?.log(LogLevel.warn, 'background', 'unknown_task');
          return true;
      }
    } on Object catch (error) {
      // Only the type: the message can carry paths or URLs.
      _log?.log(
        LogLevel.error,
        'background',
        'task_failed task=$name type=${error.runtimeType}',
      );
      return false;
    }
  }

  /// A manual "Check now" runs as a user-initiated run (T-048): page mode may
  /// load pages in this background isolate, which a scheduled check may not.
  Future<bool> _check(CheckScope scope, Map<String, dynamic>? input) async {
    // A foreground "Check now" holds the check lease while it runs (T-061):
    // a retry with back-off beats a second run over the same accounts.
    final lease = _checkLease;
    if (lease == null) return _checkUnleased(scope, input);
    if (!await lease.acquire()) {
      _log?.log(LogLevel.info, 'background', 'check_skipped reason=lease_held');
      return false;
    }
    try {
      return await _checkUnleased(scope, input);
    } finally {
      await lease.release();
    }
  }

  Future<bool> _checkUnleased(CheckScope scope, Map<String, dynamic>? input) {
    if (input?[TaskNames.inputManual] == true) {
      if (input?[inputManualUnmetered] == true) {
        // Dev builds only: the governor ignores the flag in production.
        return RequestGovernor.runUnmetered(
          () => runUserInitiated(() => _checkRun(scope, input)),
        );
      }
      return runUserInitiated(() => _checkRun(scope, input));
    }
    return _checkRun(scope, input);
  }

  Future<bool> _checkRun(CheckScope scope, Map<String, dynamic>? input) async {
    final manual = input?[TaskNames.inputManual] == true;
    final rawTarget = input?[TaskNames.inputTargetId];
    final targetId = rawTarget is int ? rawTarget : null;
    final trigger = !manual
        ? CheckTrigger.periodic
        : (targetId == null ? CheckTrigger.manualAll : CheckTrigger.manualOne);
    final deadline = _deadline();

    // FR-73: targets added while Instagram was limited are looked up first,
    // so the check below already sees them as active.
    await _resolvePendingTargets(deadline);
    final checked = await _checkWithNotice(scope, trigger, targetId, deadline);
    final isPosts = scope == CheckScope.posts;
    if (isPosts && checked.result != CheckResult.skippedSession) {
      await _highlightsPass(deadline, manual: manual);
    }
    if (isPosts && !manual && checked.result != CheckResult.skippedSession) {
      await _profilePassRun(deadline, targetId);
    }
    await _downloads(deadline, manual: manual, check: checked);
    await _notifySession(checked);
    // A check that had failures made no progress worth a history kick: the
    // history chain fails the same way and keeps its own (30 min) delay. Kicks
    // after quick failures were one source of the check storm (T-048).
    if (isPosts && checked.run.errorCode == null) await _kickHistory();

    final retry =
        checked.result == CheckResult.failed &&
        checked.run.errorCode == 'network';
    await _scheduleCarryOver(scope, checked, input, targetId: targetId);
    return !retry;
  }

  /// FR-84: the daily profile look, after the posts check of a scheduled
  /// (never manual) run. One governed query per due target, skipped when the
  /// budget is low. Never throws: the check result does not depend on it.
  Future<void> _profilePassRun(DateTime deadline, int? targetId) async {
    final run = _profilePass;
    if (run == null) return;
    try {
      final r = await run(deadline: deadline, targetId: targetId);
      _log?.log(
        LogLevel.info,
        'background',
        'profile_pass looked=${r.looked} saved=${r.saved} failed=${r.failed}'
            '${r.skippedBudget ? ' budget=low' : ''}',
      );
    } on Object catch (error) {
      _log?.log(
        LogLevel.warn,
        'background',
        'profile_pass_failed type=${error.runtimeType}',
      );
    }
  }

  /// "Continue from the latest unchecked" (T-063): when a check ended with
  /// targets left, queue one follow-up check for the rest. `RunCheck` stamps
  /// only finished targets, so the follow-up starts with the unchecked ones.
  ///
  /// - The time budget ended the run (`deadline`): the follow-up starts when
  ///   the bucket holds enough for at least five more targets.
  /// - Instagram paused the run (`rate_limited`): it starts when the pause
  ///   ends.
  ///
  /// Always at least [carryOverFloor] away. The registration keeps a queued
  /// one, and a follow-up from inside a carry-over run uses the other slot.
  /// Never throws.
  Future<void> _scheduleCarryOver(
    CheckScope scope,
    CheckRunResult checked,
    Map<String, dynamic>? input, {
    required int? targetId,
  }) async {
    final scheduler = _carryOver;
    if (scheduler == null || targetId != null) return;
    if (input?[inputManualUnmetered] == true) return;
    final Duration wanted;
    try {
      if (checked.result == CheckResult.rateLimited) {
        wanted =
            (checked.retryAfter ?? const GovernorConfig().defaultRetryAfter) +
            carryOverPauseSlack;
      } else if (checked.result == CheckResult.partial &&
          checked.run.errorCode == 'deadline') {
        wanted =
            await (_carryOverBudgetDelay?.call() ??
                Future.value(carryOverFloor));
      } else {
        return;
      }
      final delay = wanted < carryOverFloor
          ? carryOverFloor
          : (wanted > carryOverCeiling ? carryOverCeiling : wanted);
      final own = input?[TaskNames.inputCarryOver];
      final slot = own == 1 ? 2 : 1;
      await scheduler.scheduleCarryOver(scope: scope, delay: delay, slot: slot);
      final reason = checked.result == CheckResult.rateLimited
          ? 'pause'
          : 'budget';
      _log?.log(
        LogLevel.info,
        'background',
        'carry_over scope=${scope.name} in_min=${delay.inMinutes} '
            'reason=$reason',
      );
    } on Object catch (error) {
      _log?.log(
        LogLevel.warn,
        'background',
        'carry_over_failed type=${error.runtimeType}',
      );
    }
  }

  /// Looks up the pending targets. Never throws: a failure here must not
  /// stop the check.
  Future<void> _resolvePendingTargets(DateTime deadline) async {
    final run = _resolvePending;
    if (run == null) return;
    try {
      await run(deadline: deadline);
    } on Object catch (error) {
      _log?.log(
        LogLevel.warn,
        'background',
        'resolve_pending_failed type=${error.runtimeType}',
      );
    }
  }

  /// Runs the check with the silent "Checking N accounts" notice, shown only
  /// when the scope has active targets and always removed afterwards (also
  /// when the check throws or the deadline stops it).
  Future<CheckRunResult> _checkWithNotice(
    CheckScope scope,
    CheckTrigger trigger,
    int? targetId,
    DateTime deadline,
  ) async {
    final shown = await _showChecking(scope, targetId, trigger);
    try {
      return await _runCheck(
        scope: scope,
        trigger: trigger,
        targetId: targetId,
        deadline: deadline,
      );
    } finally {
      if (shown) await _hideChecking();
    }
  }

  Future<bool> _showChecking(
    CheckScope scope,
    int? targetId,
    CheckTrigger trigger,
  ) async {
    final notifier = _notifier;
    final count = _activeTargets;
    if (notifier == null || count == null) return false;
    try {
      final due =
          scope == CheckScope.stories && trigger == CheckTrigger.periodic
          ? await _dueStories?.call()
          : null;
      final n = due ?? await count(scope, targetId);
      if (n < 1) return false;
      await notifier.checkingStarted(n);
      return true;
    } on Object catch (error) {
      _logNotifyFailure(error);
      // The start may have partly worked: clean up to be safe.
      return true;
    }
  }

  Future<void> _hideChecking() async {
    try {
      await _notifier?.checkingDone();
    } on Object catch (error) {
      _logNotifyFailure(error);
    }
  }

  /// Saves the highlights of the targets that have them on (FR-71). It runs
  /// with the post check, so the downloads that follow pick the items up.
  /// Never throws: a failure here must not lose the check's downloads.
  Future<void> _highlightsPass(
    DateTime deadline, {
    required bool manual,
  }) async {
    final run = _highlights;
    if (run == null) return;
    try {
      final settings = await _settings.get();
      final policy = (manual || settings.pageModeInBackground)
          ? ExtractionPolicy.directThenPage
          : ExtractionPolicy.directOnly;
      final r = await run(policy: policy, deadline: deadline);
      await _notifyStatus(r.sessionStatus);
    } on Object catch (error) {
      _log?.log(
        LogLevel.warn,
        'background',
        'highlights_failed type=${error.runtimeType}',
      );
    }
  }

  /// Starts a chain of `history` tasks when a backfill is running and no
  /// chain keeps its progress fresh. Never throws.
  Future<void> _kickHistory() async {
    final probe = _historyProbe;
    if (probe == null) return;
    try {
      if (!await probe(staleFor: historyStale)) return;
      final settings = await _settings.get();
      await _enqueuer.enqueueHistory(
        wifiOnly: settings.wifiOnly,
        delay: historyDelay,
      );
    } on Object catch (error) {
      _log?.log(
        LogLevel.warn,
        'background',
        'history_kick_failed type=${error.runtimeType}',
      );
    }
  }

  /// The `history` task: one page per running backfill, then the downloads.
  /// While a backfill is still running it queues itself again (short delay,
  /// longer after a rate limit). A lost session ends the chain: the next
  /// check starts it again once the user has logged in.
  Future<bool> _historyTask() async {
    final run = _history;
    if (run == null) return true;
    final deadline = _deadline();
    final settings = await _settings.get();
    final policy = settings.pageModeInBackground
        ? ExtractionPolicy.directThenPage
        : ExtractionPolicy.directOnly;
    final r = await run(policy: policy, deadline: deadline);
    await _downloads(deadline, manual: false);
    await _notifyStatus(r.sessionStatus);
    if (r.network) return false; // WorkManager back-off retries this task.
    final blocked = r.sessionStatus != null || r.sessionInactive;
    if (r.running > 0 && !blocked) {
      await _enqueuer.enqueueHistory(
        wifiOnly: settings.wifiOnly,
        delay: r.rateLimited
            ? historyRateLimitDelay
            : (r.deferred ? historyDeferredDelay : historyDelay),
        fromHistoryTask: true,
      );
    }
    return true;
  }

  Future<void> _notifyStatus(AccountStatus? status) async {
    final notifier = _notifier;
    if (notifier == null || status == null) return;
    try {
      await notifier.sessionChanged(status);
    } on Object catch (error) {
      _logNotifyFailure(error);
    }
  }

  /// The `daily-summary` task (FR-78): shows today's summary, then schedules
  /// the next run. The re-schedule comes last, because it replaces this
  /// run's registration under the same name. A failed count is not retried
  /// here: the error reaches [route], which logs it and asks for a retry, and
  /// the next run is already scheduled by then.
  Future<bool> _dailySummaryTask() async {
    final task = _dailySummary;
    if (task == null) return true;
    try {
      final counts = await task.countToday();
      if (counts != null) await _notifySummary(counts);
    } finally {
      await task.reschedule();
    }
    return true;
  }

  /// The `move-library` task (FR-79): moves the saved files to the target in
  /// the input data. Resumable. When the time budget runs out with files left,
  /// it queues itself again; a full device or a cancel ends it cleanly. Only
  /// counts and codes reach the log.
  Future<bool> _moveTask(Map<String, dynamic>? input) async {
    final run = _move;
    if (run == null) return true;
    final raw = input?[TaskNames.inputMoveTarget];
    final target = StorageTarget.values.where((t) => t.name == raw).firstOrNull;
    if (target == null) {
      _log?.log(LogLevel.warn, 'background', 'move_without_target');
      return true;
    }
    final notifier = _moveNotifier;
    final result = await run(
      target,
      deadline: _deadline(),
      onProgress: notifier == null
          ? null
          : (p) => unawaited(notifier.progress(p)),
    );
    if (result.end == MoveEnd.deadline) {
      await _moveScheduler?.enqueueMove(target, rollover: true);
    }
    await notifier?.finished(result);
    return true;
  }

  Future<void> _notifySummary(SavedCounts counts) async {
    final notifier = _notifier;
    if (notifier == null) return;
    try {
      await notifier.dailySummary(counts);
    } on Object catch (error) {
      _logNotifyFailure(error);
    }
  }

  Future<bool> _downloadTask() async {
    await _downloads(_deadline(), manual: false);
    return true;
  }

  /// Downloads until [deadline]; hands the rest to a new `download` task when
  /// the deadline stopped the run with files left.
  Future<DownloadPendingResult> _downloads(
    DateTime deadline, {
    required bool manual,
    CheckRunResult? check,
  }) async {
    final settings = await _settings.get();
    final policy = (manual || settings.pageModeInBackground)
        ? ExtractionPolicy.directThenPage
        : ExtractionPolicy.directOnly;
    final result = await _download(deadline: deadline, policy: policy);
    await _notifyDownloads(result, check);
    await _expiryPass();
    if (result.stopReason == DownloadStopReason.deadline &&
        result.remaining > 0) {
      await _enqueuer.enqueueDownload(wifiOnly: settings.wifiOnly);
      _log?.log(
        LogLevel.info,
        'background',
        'download_rollover remaining=${result.remaining}',
      );
    }
    return result;
  }

  /// The FR-82 safety net: alerts about stories that expire soon and are not
  /// saved. Runs at the end of every check, download and history task. It
  /// reads the database only (no Instagram traffic). Never throws.
  Future<void> _expiryPass() async {
    final run = _expiry;
    if (run == null) return;
    try {
      final result = await run();
      if (result.alerts.isNotEmpty) {
        await _notifier?.expiringStories(result.alerts);
      }
    } on Object catch (error) {
      _log?.log(
        LogLevel.warn,
        'background',
        'expiry_failed type=${error.runtimeType}',
      );
    }
  }

  /// Sends the item and storage alerts of a download run. Never throws.
  Future<void> _notifyDownloads(
    DownloadPendingResult result,
    CheckRunResult? check,
  ) async {
    final notifier = _notifier;
    if (notifier == null) return;
    try {
      await notifier.newItemsSaved(result, check: check);
      if (result.stopReason == DownloadStopReason.storagePaused ||
          result.stopReason == DownloadStopReason.galleryStorageFull) {
        await notifier.storageFull();
      }
    } on Object catch (error) {
      _logNotifyFailure(error);
    }
  }

  /// Sends the login alert when this check ended the session (a status
  /// change only: a later run finds the account inactive and says nothing).
  Future<void> _notifySession(CheckRunResult check) async {
    final notifier = _notifier;
    if (notifier == null) return;
    if (check.lostLogins.isNotEmpty && notifier is LoginAlertNotifier) {
      // One alert per login, naming it (FR-88).
      for (final lost in check.lostLogins) {
        try {
          await notifier.loginLost(
            accountId: lost.accountId,
            username: lost.username,
            status: lost.status,
          );
        } on Object catch (error) {
          _logNotifyFailure(error);
        }
      }
      return;
    }
    final status = switch (check.run.errorCode) {
      'session_needs_relogin' => AccountStatus.needsRelogin,
      'session_restricted' => AccountStatus.restricted,
      _ => null,
    };
    if (status == null) return;
    try {
      await notifier.sessionChanged(status);
    } on Object catch (error) {
      _logNotifyFailure(error);
    }
  }

  void _logNotifyFailure(Object error) {
    // The type only.
    _log?.log(
      LogLevel.warn,
      'background',
      'notify_failed type=${error.runtimeType}',
    );
  }
}
