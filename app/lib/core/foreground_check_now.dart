import 'dart:async';

import 'package:storize_app/background/task_router.dart';
import 'package:storize_app/core/check_lease.dart';
import 'package:storize_app/features/library/library_services.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_instagram/governor/governor.dart';
import 'package:storize_instagram/page/user_initiated.dart';
import 'package:storize_model/storize_model.dart';

/// Downloads only the files of [onlyContentIds] ([DownloadPending.run]).
typedef ScopedDownloadRunner = Future<DownloadPendingResult> Function({
  required ExtractionPolicy policy,
  required Set<int> onlyContentIds,
});

/// "Check now" that really checks, in the foreground, while the app is open
/// (T-061, FR-21).
///
/// It runs [RunCheck] for stories and then posts (all active targets, or one),
/// as a user-initiated run at interactive priority, with one in-page session
/// for the whole run (closed at the end). The new items of each scope are
/// downloaded at once, limited to their content ids. The result carries the
/// real count of saved items.
///
/// Only one run at a time holds the [CheckLease]; a background check of the
/// same scope that holds it is waited for up to [busyWait], then the result is
/// [CheckNowIssue.busy]. A transient failure (offline, an error) queues the
/// background check, so nothing is lost.
final class ForegroundCheckNowAction implements CheckNowAction {
  /// Creates the action.
  ForegroundCheckNowAction({
    required this._runCheck,
    required this._download,
    required this._lease,
    required this._scheduler,
    required this._closeInPage,
    this._log,
    this._unmetered = false,
    this.busyWait = const Duration(seconds: 20),
  });

  final CheckRunner _runCheck;
  final ScopedDownloadRunner _download;
  final CheckLease _lease;
  final Scheduler _scheduler;
  final Future<void> Function() _closeInPage;
  final DiagnosticLog? _log;
  final bool _unmetered;

  /// How long a held lease is waited for.
  final Duration busyWait;

  bool _running = false;

  @override
  Future<CheckNowResult> call({int? targetId}) async {
    if (_running) return const CheckNowResult(issue: CheckNowIssue.busy);
    _running = true;
    try {
      if (!await _lease.acquire(wait: busyWait)) {
        return const CheckNowResult(issue: CheckNowIssue.busy);
      }
      try {
        return await _guarded(targetId);
      } finally {
        await _lease.release();
      }
    } on Object {
      return const CheckNowResult(failed: true);
    } finally {
      _running = false;
    }
  }

  Future<CheckNowResult> _guarded(int? targetId) {
    Future<CheckNowResult> body() => RequestGovernor.withPriority(
      RequestPriority.interactive,
      () => runUserInitiated(() => _run(targetId)),
    );
    return _unmetered ? RequestGovernor.runUnmetered(body) : body();
  }

  Future<CheckNowResult> _run(int? targetId) async {
    final trigger = targetId == null
        ? CheckTrigger.manualAll
        : CheckTrigger.manualOne;
    var saved = 0;
    var failedAccounts = 0;
    var transient = false;
    CheckNowIssue? issue;
    int? retryMinutes;
    var anyChecked = false;
    try {
      for (final scope in const [CheckScope.stories, CheckScope.posts]) {
        final r = await _runCheck(
          scope: scope,
          trigger: trigger,
          targetId: targetId,
        );
        failedAccounts += r.failedTargets;
        anyChecked = anyChecked || r.run.targetsChecked > 0;
        if (r.run.errorCode == 'network') transient = true;
        saved += await _saveNew(r.newContentIds);
        final stop = _stopIssue(r);
        if (stop != null) {
          issue = stop;
          if (stop == CheckNowIssue.rateLimited) {
            final secs = r.retryAfter?.inSeconds ?? 60;
            retryMinutes = (secs / 60).ceil().clamp(1, 24 * 60);
          }
          break;
        }
      }
    } on Object catch (error) {
      // The type only: the message may carry URLs.
      _log?.log(
        LogLevel.warn,
        'check_now',
        'foreground_failed type=${error.runtimeType}',
      );
      transient = true;
      issue = null;
      failedAccounts = 0;
      anyChecked = saved > 0;
    } finally {
      try {
        await _closeInPage();
      } on Object {
        // A page that cannot be closed is dropped with the process.
      }
    }

    var queued = false;
    if (transient && issue == null) queued = await _queueBackground(targetId);
    if (issue != null) {
      return CheckNowResult(
        newItems: saved,
        failed: true,
        issue: issue,
        retryMinutes: retryMinutes,
      );
    }
    if (transient && !anyChecked) {
      return CheckNowResult(
        newItems: saved,
        failed: true,
        issue: queued ? CheckNowIssue.offline : null,
        queuedInBackground: queued,
      );
    }
    return CheckNowResult(
      newItems: saved,
      failedAccounts: failedAccounts,
      queuedInBackground: queued,
    );
  }

  /// The reason that ended [r] early, or null.
  CheckNowIssue? _stopIssue(CheckRunResult r) {
    if (r.result == CheckResult.rateLimited) return CheckNowIssue.rateLimited;
    if (r.result == CheckResult.skippedSession) {
      return CheckNowIssue.sessionInvalid;
    }
    if (r.result == CheckResult.failed &&
        (r.run.errorCode?.startsWith('session_') ?? false)) {
      return CheckNowIssue.sessionInvalid;
    }
    return null;
  }

  /// Downloads the files of [ids] now; returns how many items got files.
  /// A failing download leaves the rows pending, so the background download
  /// takes them and the background check is queued.
  Future<int> _saveNew(List<int> ids) async {
    if (ids.isEmpty) return 0;
    final res = await _download(
      policy: ExtractionPolicy.directThenPage,
      onlyContentIds: ids.toSet(),
    );
    return res.counts.fold<int>(0, (a, c) => a + c.contents);
  }

  Future<bool> _queueBackground(int? targetId) async {
    try {
      await _scheduler.checkNow(targetId: targetId, unmetered: _unmetered);
      return true;
    } on Object {
      return false;
    }
  }
}
