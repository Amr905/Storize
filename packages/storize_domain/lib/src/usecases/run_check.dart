import 'package:meta/meta.dart';
import 'package:storize_domain/src/entities/activity_event.dart';
import 'package:storize_domain/src/entities/check_run.dart';
import 'package:storize_domain/src/entities/content.dart';
import 'package:storize_domain/src/entities/login_account.dart';
import 'package:storize_domain/src/entities/media_file.dart';
import 'package:storize_domain/src/entities/target.dart';
import 'package:storize_domain/src/ports/clock.dart';
import 'package:storize_domain/src/ports/content_platform.dart';
import 'package:storize_domain/src/ports/content_signals.dart';
import 'package:storize_domain/src/ports/login_selector.dart';
import 'package:storize_domain/src/repos/account_repo.dart';
import 'package:storize_domain/src/repos/activity_repo.dart';
import 'package:storize_domain/src/repos/check_run_repo.dart';
import 'package:storize_domain/src/repos/content_repo.dart';
import 'package:storize_domain/src/repos/settings_repo.dart';
import 'package:storize_domain/src/repos/target_repo.dart';
import 'package:storize_domain/src/usecases/story_cadence.dart';
import 'package:storize_model/storize_model.dart';

/// A login that lost its session or was restricted during a check (FR-88).
///
/// The username is the user's own account: for the notification text only,
/// never for logs.
@immutable
final class LostLogin {
  /// Creates the record.
  const LostLogin({
    required this.accountId,
    required this.username,
    required this.status,
  });

  /// The login account ID.
  final int accountId;

  /// The login's username.
  final String username;

  /// The status it was set to (`needsRelogin` or `restricted`).
  final AccountStatus status;
}

/// The outcome of [RunCheck].
@immutable
final class CheckRunResult {
  /// Creates the result.
  const CheckRunResult({
    required this.run,
    required this.newContentIds,
    this.failedTargets = 0,
    this.retryAfter,
    this.lostLogins = const [],
  });

  /// The finished `check_run` row.
  final CheckRun run;

  /// IDs of the content rows this run stored, in storage order.
  final List<int> newContentIds;

  /// How many targets could not be checked (network, schema or unknown
  /// failures; the run went on with the others).
  final int failedTargets;

  /// Logins that lost their session in this run, in the order it happened.
  /// The run may have gone on with the others.
  final List<LostLogin> lostLogins;

  /// How long Instagram asked to wait, when the run ended rate limited and
  /// the governor knew.
  final Duration? retryAfter;

  /// The outcome of the run.
  CheckResult get result => run.result ?? CheckResult.failed;

  @override
  String toString() => 'CheckRunResult($run)';
}

/// Checks tracked accounts for new stories or posts (TECH_SPEC §6, §7).
///
/// One call runs one [CheckScope] (stories or posts). A combined run is two
/// calls. Targets are checked one after the other; a failure of one target
/// never stops the others. Only a session problem (BR-7) or a rate limit
/// (EC-15) ends the run early.
///
/// **Round-robin carry-over (ADR-9).** `TargetRepo.listActive` orders targets
/// by least recent check. This use case stamps the check time only on targets
/// it finished, so targets left over after a rate limit, or after the
/// `deadline`, come first in the next run.
///
/// **Smart checking (FR-83).** A story check that is not a manual one checks
/// only the targets that are due ([StoryCadence]): `now - lastStoriesCheckAt`
/// is at least the target's interval. Targets that are not due are skipped
/// and not stamped. A manual check and a check of one target ignore the
/// cadence. When nothing is due the run ends at once: no `check_run` row, no
/// Instagram call. Posts keep their own schedule.
///
/// **Several logins (FR-88).** Each batch of calls runs on the login the
/// [LoginSelector] picks (most tokens; soft affinity to the login that last
/// checked the target). When that login is rate limited, logged out or
/// restricted, the same batch is repeated on another login in the same run,
/// so no target is lost or checked twice. Only when no other login is left
/// does the run end as it always did.
final class RunCheck {
  /// Creates the use case.
  RunCheck({
    required this._platform,
    required this._signals,
    required this._targets,
    required this._content,
    required this._accounts,
    required this._checkRuns,
    required this._activity,
    required this._settings,
    required this._clock,
    this._storyActivity,
    this._logins,
  });

  final ContentPlatform _platform;
  final ContentSignals _signals;
  final TargetRepo _targets;
  final ContentRepo _content;
  final AccountRepo _accounts;
  final CheckRunRepo _checkRuns;
  final ActivityRepo _activity;
  final SettingsRepo _settings;
  final Clock _clock;
  final StoryActivityRepo? _storyActivity;

  /// Chooses the login of each batch (FR-88). Null: the first usable login
  /// does every call (one login, as before).
  final LoginSelector? _logins;

  /// The most users in one `fetchStories` call (IG-2).
  static const int storyBatchSize = 20;

  /// After this many schema failures in a row the run stops, to save budget.
  static const int _maxSchemaFailures = 3;

  /// Runs a check of [scope] (stories or posts; `all` is rejected).
  ///
  /// With [targetId] only that target is checked (manual check of one
  /// account). No new target is started after [deadline]; the rest carry over
  /// to the next run and the result is `PARTIAL`.
  Future<CheckRunResult> call({
    required CheckScope scope,
    required CheckTrigger trigger,
    int? targetId,
    DateTime? deadline,
  }) async {
    if (scope == CheckScope.all) {
      throw ArgumentError.value(scope, 'scope', 'use stories or posts');
    }
    List<Target>? dueStories;
    if (_cadenceApplies(scope, trigger, targetId)) {
      dueStories = await _dueStories();
      // Without a usable session the run goes on: it records SKIPPED_SESSION
      // (BR-7), which the app turns into the re-login notice.
      if (dueStories != null && dueStories.isEmpty && await _sessionActive()) {
        return _idle(scope, trigger);
      }
    }
    final started = await _checkRuns.start(
      scope: scope,
      trigger: trigger,
      startedAt: _clock.now(),
    );
    final run = _Run(
      scope: scope,
      trigger: trigger,
      runId: started.id,
      deadline: deadline,
    );
    try {
      await _execute(run, targetId, dueStories);
    } on Object catch (_) {
      run.end(CheckResult.failed, 'unexpected_error');
    }
    return _finish(run);
  }

  bool _cadenceApplies(CheckScope scope, CheckTrigger trigger, int? targetId) =>
      _storyActivity != null &&
      scope == CheckScope.stories &&
      targetId == null &&
      trigger == CheckTrigger.periodic;

  /// How many story targets a periodic check would check now, or null when
  /// the cadence is off or cannot be read (then all of them are checked).
  /// Reads local state only.
  Future<int?> dueStoryCount() async =>
      _storyActivity == null ? null : (await _dueStories())?.length;

  /// The active story targets that are due, least recently checked first, or
  /// null when the cadence cannot be read (then every target is checked).
  Future<List<Target>?> _dueStories() async {
    try {
      final now = _clock.now();
      final normal = Duration(
        minutes: (await _settings.get()).storyIntervalMin,
      );
      final all = await _targets.listActive(CheckScope.stories);
      final counts = await _storyActivity!.storyActivity(now);
      return [
        for (final t in all)
          if (t.status == TargetStatus.active &&
              t.platform == _platform.id &&
              t.trackStories &&
              StoryCadence.isDue(
                t,
                now,
                StoryCadence.intervalFor(
                  t,
                  now,
                  normal: normal,
                  activity: counts[t.id],
                ),
              ))
            t,
      ];
    } on Object catch (_) {
      return null;
    }
  }

  Future<bool> _sessionActive() async {
    return (await _accounts.listUsable()).isNotEmpty;
  }

  /// The result of a run in which nothing was due. It is not stored: a run
  /// every 15 minutes with nothing to do would fill the history.
  CheckRunResult _idle(CheckScope scope, CheckTrigger trigger) {
    final now = _clock.now();
    return CheckRunResult(
      run: CheckRun(
        id: CheckRun.unsavedId,
        scope: scope,
        trigger: trigger,
        startedAt: now,
        finishedAt: now,
        result: CheckResult.ok,
      ),
      newContentIds: const [],
    );
  }

  Future<CheckRunResult> _finish(_Run run) async {
    final result =
        run.result ??
        (run.failed == 0
            ? CheckResult.ok
            : (run.checked == 0 ? CheckResult.failed : CheckResult.partial));
    final mode = run.calls == 0
        ? null
        : (run.pageModeUses > 0 ? ExtractionMode.page : ExtractionMode.direct);
    final stored = await _checkRuns.finish(
      run.runId,
      finishedAt: _clock.now(),
      result: result,
      mode: mode,
      targetsChecked: run.checked,
      newItems: run.newIds.length,
      errorCode: run.errorCode,
    );
    if (run.pageModeUses > 0) {
      await _event(run, ActivityType.pageModeUsed, count: run.pageModeUses);
    }
    if (result == CheckResult.ok || result == CheckResult.partial) {
      await _event(
        run,
        ActivityType.checkDone,
        count: run.newIds.length,
        severity: result == CheckResult.ok ? Severity.info : Severity.warn,
        payload: {'targets': run.checked, 'failed': run.failed},
      );
    }
    return CheckRunResult(
      run: stored,
      newContentIds: run.newIds,
      failedTargets: run.failed,
      retryAfter: run.retryAfter,
      lostLogins: List.unmodifiable(run.lost),
    );
  }

  Future<void> _event(
    _Run run,
    ActivityType type, {
    Severity severity = Severity.info,
    int? targetId,
    int count = 1,
    Map<String, Object?> payload = const {},
  }) async {
    try {
      await _activity.add(
        ActivityEvent(
          id: ActivityEvent.unsavedId,
          at: _clock.now(),
          type: type,
          severity: severity,
          targetId: targetId,
          checkRunId: run.runId,
          count: count,
          payload: {'scope': run.scope.dbValue, ...payload},
        ),
      );
    } on Object catch (_) {
      // The activity log must never break a check.
    }
  }

  Future<void> _execute(
    _Run run,
    int? targetId,
    List<Target>? dueStories,
  ) async {
    // BR-7: no active session, no calls.
    final usable = await _accounts.listUsable();
    if (usable.isEmpty) {
      run.end(CheckResult.skippedSession, 'session_not_active');
      return;
    }
    run.account = usable.first;

    final settings = await _settings.get();
    run.policy =
        (run.trigger != CheckTrigger.periodic || settings.pageModeInBackground)
        ? ExtractionPolicy.directThenPage
        : ExtractionPolicy.directOnly;

    final stories = run.scope == CheckScope.stories;
    final all = dueStories ?? await _targets.listActive(run.scope);
    final due = [
      for (final t in all)
        if (t.status == TargetStatus.active &&
            t.platform == _platform.id &&
            (targetId == null || t.id == targetId) &&
            (stories ? t.trackStories : (t.trackPosts || t.trackReels)))
          t,
    ];
    if (stories) {
      await _checkStories(run, due);
    } else {
      await _checkPosts(run, due);
    }
    // Each login that answered in this run stamps its own success.
    for (final id in run.okLogins) {
      if (run.sessionLost.contains(id)) continue;
      try {
        await _accounts.setStatus(
          id,
          AccountStatus.active,
          lastSuccessAt: _clock.now(),
        );
      } on Object catch (_) {
        // The login was removed while the run was going.
      }
    }
  }

  bool _pastDeadline(_Run run) {
    final d = run.deadline;
    if (d == null || run.result != null) return run.result != null;
    if (_clock.now().isBefore(d)) return false;
    run.end(CheckResult.partial, 'deadline');
    return true;
  }

  // ---------------------------------------------------------------- stories

  Future<void> _checkStories(_Run run, List<Target> due) async {
    for (var i = 0; i < due.length; i += storyBatchSize) {
      if (_pastDeadline(run)) return;
      final chunk = due.sublist(
        i,
        i + storyBatchSize > due.length ? due.length : i + storyBatchSize,
      );
      await _storiesChunk(run, chunk);
      if (run.result != null) return;
    }
  }

  Future<void> _storiesChunk(_Run run, List<Target> chunk) async {
    final res = await _call(
      run,
      () => _platform.fetchStories([
        for (final t in chunk) t.remoteUserId,
      ], policy: run.policy),
      targets: chunk,
    );
    // The login that answered this batch (a later refresh may use another).
    final loginId = run.lastLogin;
    switch (res) {
      case Ok(:final value):
        for (final target in chunk) {
          await _guard(run, () async {
            final ids = await _storeStories(
              run,
              target,
              value[target.remoteUserId] ?? const [],
            );
            await _markStoriesChecked(target.id, ids.length, loginId);
            run.checked++;
            run.success = true;
            run.newIds.addAll(ids);
            await _maybeRefreshUser(run, target, target.lastStoriesCheckAt);
          });
        }
      case Err(:final failure):
        final targetLevel =
            failure is TargetNotVisible || failure is TargetNotFound;
        if (targetLevel && chunk.length > 1) {
          // A batch cannot say whose fault it is: ask one by one.
          for (final t in chunk) {
            if (run.result != null || _pastDeadline(run)) return;
            await _storiesChunk(run, [t]);
          }
          return;
        }
        await _onFailure(run, failure, targetLevel ? chunk.single : null);
        if (targetLevel) {
          await _recordFailure(chunk.single, failure);
        } else if (_isTargetFailure(failure)) {
          for (final t in chunk) {
            await _recordFailure(t, failure);
          }
        }
        if (failure is SchemaChanged && chunk.length == 1) {
          await _rotateToBack(chunk.single, CheckScope.stories);
        }
    }
  }

  Future<List<int>> _storeStories(
    _Run run,
    Target target,
    List<RemoteContent> items,
  ) async {
    final stories = [
      for (final c in items)
        if (c.kind == ContentKind.story) c,
    ];
    final existing = await _content.existingRemoteIds(
      target.id,
      ContentKind.story,
      [for (final c in stories) c.remoteId],
    );
    final ids = <int>[];
    for (final c in stories) {
      if (existing.contains(c.remoteId)) continue;
      final id = await _insert(target, c);
      if (id != null) ids.add(id);
    }
    return ids;
  }

  Future<void> _markStoriesChecked(
    int targetId,
    int newCount,
    int? loginId,
  ) async {
    final t = await _targets.getById(targetId);
    if (t == null) return;
    final now = _clock.now();
    await _targets.update(
      t.copyWith(
        lastStoriesCheckAt: now,
        lastNewStoryAt: newCount > 0 ? now : t.lastNewStoryAt,
        lastSuccessAt: now,
        lastCheckOutcome: _okOutcome(newCount),
        lastCheckCode: null,
        loginAccountId: loginId ?? t.loginAccountId,
      ),
    );
  }

  // ------------------------------------------------------------------ posts

  Future<void> _checkPosts(_Run run, List<Target> due) async {
    for (final target in due) {
      if (_pastDeadline(run)) return;
      final res = await _call(
        run,
        () => _platform.fetchNewPosts(
          target.remoteUserId,
          target.postsWatermarkAt,
          policy: run.policy,
        ),
        targets: [target],
        afterCall: (snapshot) {
          // EC-14: skipped timeline edges mean the response shape changed.
          if (snapshot.skippedMalformed > 0) {
            run.malformed += snapshot.skippedMalformed;
          }
        },
      );
      final loginId = run.lastLogin;
      if (run.malformed > 0) {
        final n = run.malformed;
        run.malformed = 0;
        await _event(
          run,
          ActivityType.platformChanged,
          severity: Severity.warn,
          targetId: target.id,
          count: n,
          payload: {'reason': 'skipped_malformed'},
        );
      }
      switch (res) {
        case Ok(:final value):
          await _guard(run, () async {
            final ids = await _storePosts(target, value, loginId);
            run.checked++;
            run.success = true;
            run.newIds.addAll(ids);
            await _maybeRefreshUser(run, target, target.lastPostsCheckAt);
          });
        case Err(:final failure):
          final targetLevel =
              failure is TargetNotVisible || failure is TargetNotFound;
          await _onFailure(run, failure, targetLevel ? target : null);
          if (_isTargetFailure(failure)) {
            await _recordFailure(target, failure);
          }
          if (failure is SchemaChanged) {
            await _rotateToBack(target, CheckScope.posts);
          }
      }
      if (run.result != null) return;
    }
  }

  /// Moves a target that hit `SchemaChanged` to the back of the round-robin.
  ///
  /// Only the check time is stamped, so `TargetRepo.listActive` puts the target
  /// last. The watermark is untouched, so nothing is skipped: the target is
  /// tried again once the others had their turn. Without this, targets whose
  /// responses keep changing shape sit at the front, use up the "3 schema
  /// failures in a row" budget every run and starve the healthy targets.
  Future<void> _rotateToBack(Target target, CheckScope scope) async {
    try {
      final t = await _targets.getById(target.id);
      if (t == null) return;
      final now = _clock.now();
      await _targets.update(
        scope == CheckScope.stories
            ? t.copyWith(lastStoriesCheckAt: now)
            : t.copyWith(lastPostsCheckAt: now),
      );
    } on Object catch (_) {
      // Rotation is best effort; it must never break a check.
    }
  }

  Future<List<int>> _storePosts(
    Target target,
    List<RemoteContent> all,
    int? loginId,
  ) async {
    final watermark = target.postsWatermarkAt;
    final fresh = [
      for (final c in all)
        if (c.kind == ContentKind.post && c.postedAt.isAfter(watermark)) c,
    ];
    final wanted = [
      for (final c in fresh)
        if (c.postType == PostType.reel ? target.trackReels : target.trackPosts)
          c,
    ];
    final ids = <int>[];
    for (final c in wanted) {
      // The UNIQUE key (target, kind, remote_id) makes a repeat harmless.
      final id = await _insert(target, c);
      if (id != null) ids.add(id);
    }
    // The watermark moves only now, after every insert succeeded, and it
    // follows all returned posts, including pinned and filtered ones.
    var newMark = watermark;
    for (final c in all) {
      if (c.postedAt.isAfter(newMark)) newMark = c.postedAt.toUtc();
    }
    final t = await _targets.getById(target.id);
    if (t != null) {
      final now = _clock.now();
      final mark = t.postsWatermarkAt.isAfter(newMark)
          ? t.postsWatermarkAt
          : newMark;
      await _targets.update(
        t.copyWith(
          postsWatermarkAt: mark,
          lastPostsCheckAt: now,
          lastNewPostAt: ids.isNotEmpty ? now : t.lastNewPostAt,
          lastSuccessAt: now,
          lastCheckOutcome: _okOutcome(ids.length),
          lastCheckCode: null,
          loginAccountId: loginId ?? t.loginAccountId,
        ),
      );
    }
    return ids;
  }

  // ----------------------------------------------------------------- shared

  /// The outcome of a check that worked: `ok` when items were saved.
  static TargetCheckOutcome _okOutcome(int newCount) =>
      newCount > 0 ? TargetCheckOutcome.ok : TargetCheckOutcome.nothingNew;

  /// Failures that belong to one target's check. Session and rate-limit
  /// problems stop the whole run, so they say nothing about one target.
  static bool _isTargetFailure(Failure failure) => switch (failure) {
    TargetNotVisible() ||
    TargetNotFound() ||
    NetworkFailure() ||
    SchemaChanged() ||
    UnknownFailure() => true,
    RateLimited() || SessionInvalid() || AccountRestricted() => false,
  };

  /// The short code shown on the Health screen (FR-75). Never a message from
  /// Instagram, an id or a URL.
  static String _failureCode(Failure failure) => switch (failure) {
    TargetNotVisible() => 'not_visible',
    TargetNotFound() => 'not_found',
    NetworkFailure() => 'network',
    SchemaChanged() => 'schema_changed',
    UnknownFailure() => 'unknown',
    RateLimited() => 'rate_limited',
    SessionInvalid() => 'session',
    AccountRestricted() => 'restricted',
  };

  /// Records a failed check of [target] (best effort; it never breaks a run).
  Future<void> _recordFailure(Target target, Failure failure) async {
    try {
      final t = await _targets.getById(target.id);
      if (t == null) return;
      await _targets.update(
        t.copyWith(
          lastCheckOutcome: TargetCheckOutcome.failed,
          lastCheckCode: _failureCode(failure),
        ),
      );
    } on Object catch (_) {
      // The Health screen shows the last stored outcome; a missed write is
      // fine.
    }
  }

  /// Stores [c] with PENDING media. Returns the new content ID, or null when
  /// it exists already or has nothing to download.
  Future<int?> _insert(Target target, RemoteContent c) async {
    if (c.slides.isEmpty) return null;
    final isStory = c.kind == ContentKind.story;
    final result = await _content.insertIfNew(
      Content(
        id: Content.unsavedId,
        targetId: target.id,
        kind: c.kind,
        remoteId: c.remoteId,
        shortcode: c.shortcode,
        postType: isStory ? null : c.postType,
        postedAt: c.postedAt.toUtc(),
        expiresAt: c.expiresAt?.toUtc(),
        caption: isStory ? null : c.caption,
        locationName: c.locationName,
        taggedUsernames: c.taggedUsernames,
        slideCount: c.slides.length,
        isCloseFriends: c.closeFriends,
        extras: c.extras,
        detectedAt: _clock.now(),
      ),
      [
        for (final s in c.slides)
          MediaFile(
            id: MediaFile.unsavedId,
            contentId: MediaFile.unsavedContentId,
            slideIndex: s.index,
            mediaType: s.type,
            sourceUrl: s.url,
            width: s.width,
            height: s.height,
            durationMs: s.duration?.inMilliseconds,
          ),
      ],
    );
    return result.isNew ? result.contentId : null;
  }

  /// Makes one platform call and reads the signals around it.
  ///
  /// The call runs on the login the selector picks for [targets]. A failure
  /// that belongs to the login (rate limit, session, restriction) moves the
  /// same call to another usable login; the failing one is left out for the
  /// rest of the run. With no other login the failure is returned as it is.
  Future<Result<T>> _call<T>(
    _Run run,
    Future<Result<T>> Function() call, {
    List<Target> targets = const [],
    void Function(ContentSignalsSnapshot snapshot)? afterCall,
  }) async {
    while (true) {
      final login = await _pickLogin(run, targets);
      if (login == null) {
        // Nothing usable is left for this run: say what ended it.
        return Err(
          run.lastLoginFailure ??
              const SessionInvalid(SessionReason.loginRequired),
        );
      }
      run
        ..account = login
        ..lastLogin = login.id;
      _signals.takeSignals(); // drop anything left from before this call
      run.calls++;
      final Result<T> res;
      try {
        res = await LoginScope.run(login.id, call);
      } on Object catch (_) {
        _signals.takeSignals();
        return const Err(UnknownFailure(null, 'platform_threw'));
      }
      final snap = _signals.takeSignals();
      run.pageModeUses += snap.pageModeUses;
      afterCall?.call(snap);
      _logins?.markUsed(login.id);
      final failure = res.failureOrNull;
      if (failure == null) {
        run.okLogins.add(login.id);
        return res;
      }
      if (!_isLoginFailure(failure)) return res;
      run.lastLoginFailure = failure;
      run.excluded.add(login.id);
      if (failure is! RateLimited) run.sessionLost.add(login.id);
      final next = await _pickLogin(run, targets);
      if (next == null) return res; // the caller ends the run, as before
      await _loginLost(run, login, failure);
    }
  }

  /// The login for the next call, or null.
  Future<LoginAccount?> _pickLogin(_Run run, List<Target> targets) async {
    final selector = _logins;
    if (selector != null) {
      return selector.pick(
        exclude: run.excluded,
        preferredId: _affinityOf(targets),
      );
    }
    for (final a in await _accounts.listUsable()) {
      if (!run.excluded.contains(a.id)) return a;
    }
    return null;
  }

  /// The login that last checked most of [targets], if any.
  static int? _affinityOf(List<Target> targets) {
    final counts = <int, int>{};
    for (final t in targets) {
      final id = t.loginAccountId;
      if (id != null) counts[id] = (counts[id] ?? 0) + 1;
    }
    int? best;
    for (final e in counts.entries) {
      if (best == null || e.value > counts[best]!) best = e.key;
    }
    return best;
  }

  static bool _isLoginFailure(Failure failure) =>
      failure is RateLimited ||
      failure is SessionInvalid ||
      failure is AccountRestricted;

  /// Records that [login] cannot go on while the run continues on another.
  Future<void> _loginLost(_Run run, LoginAccount login, Failure failure) async {
    switch (failure) {
      case RateLimited(:final retryAfter):
        await _event(
          run,
          ActivityType.rateLimited,
          severity: Severity.warn,
          payload: {'retryAfterSec': ?retryAfter?.inSeconds},
        );
      case SessionInvalid(:final reason):
        await _markSession(
          run,
          login,
          AccountStatus.needsRelogin,
          reason == SessionReason.challenge ? 'challenge' : 'login_required',
        );
      case AccountRestricted():
        await _markSession(run, login, AccountStatus.restricted, 'restricted');
      default:
        break;
    }
  }

  /// Runs one target's work; its failure is counted and never rethrown.
  Future<void> _guard(_Run run, Future<void> Function() body) async {
    try {
      await body();
    } on Object catch (_) {
      run.failed++;
      run.errorCode ??= 'target_error';
    }
  }

  /// Daily username and visibility refresh (EC-3, EC-4, EC-5, EC-6).
  ///
  /// It runs on the first check of a UTC day for the scope that owns the
  /// target's calls, so the cost is one call per target per day (IG-3).
  Future<void> _maybeRefreshUser(
    _Run run,
    Target target,
    DateTime? lastCheck,
  ) async {
    if (run.result != null) return;
    if (run.scope == CheckScope.stories &&
        (target.trackPosts || target.trackReels)) {
      return; // the posts scope does it
    }
    final now = _clock.now();
    if (lastCheck != null && _sameDay(lastCheck.toUtc(), now)) return;
    final res = await _call(
      run,
      () => _platform.refreshUser(target.remoteUserId, target.username),
      targets: [target],
    );
    switch (res) {
      case Ok(:final value):
        await _applyUser(run, target.id, value);
      case Err(:final failure):
        final targetLevel =
            failure is TargetNotVisible || failure is TargetNotFound;
        await _onFailure(run, failure, targetLevel ? target : null);
    }
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  Future<void> _applyUser(_Run run, int targetId, RemoteUser user) async {
    final t = await _targets.getById(targetId);
    if (t == null || user.remoteUserId != t.remoteUserId) return;
    var next = t.copyWith(
      username: user.username,
      displayName: user.displayName ?? t.displayName,
      isPrivate: user.isPrivate,
    );
    if (user.username != t.username) {
      await _event(
        run,
        ActivityType.targetStatus,
        targetId: t.id,
        payload: {'change': 'renamed'},
      );
    }
    if (user.blockedByViewer || (user.isPrivate && !user.followedByViewer)) {
      next = next.copyWith(
        status: TargetStatus.notVisible,
        statusReason: user.blockedByViewer ? 'blocked' : 'private',
      );
      await _event(
        run,
        ActivityType.targetStatus,
        severity: Severity.warn,
        targetId: t.id,
        payload: {'status': TargetStatus.notVisible.dbValue},
      );
    }
    await _targets.update(next);
  }

  Future<void> _setTargetStatus(
    _Run run,
    Target target,
    TargetStatus status,
    String reason,
  ) async {
    final t = await _targets.getById(target.id);
    if (t == null) return;
    await _targets.update(t.copyWith(status: status, statusReason: reason));
    await _event(
      run,
      ActivityType.targetStatus,
      severity: Severity.warn,
      targetId: t.id,
      payload: {'status': status.dbValue},
    );
  }

  /// Maps a failure to state changes. [target] is set when the failure is
  /// about one target.
  Future<void> _onFailure(_Run run, Failure failure, Target? target) async {
    switch (failure) {
      case TargetNotVisible():
        if (target != null) {
          await _setTargetStatus(
            run,
            target,
            TargetStatus.notVisible,
            'not_visible',
          ); // EC-3, EC-4
        }
        run.checked++;
        run.success = true;
      case TargetNotFound():
        if (target != null) {
          await _setTargetStatus(
            run,
            target,
            TargetStatus.unavailable,
            'not_found',
          ); // EC-6
        }
        run.checked++;
        run.success = true;
      case NetworkFailure():
        // Includes governor_busy and webview_busy: retry next period.
        run.failed++;
        run.errorCode ??= 'network';
      case RateLimited(:final retryAfter):
        run
          ..retryAfter = retryAfter
          ..end(CheckResult.rateLimited, 'rate_limited');
        await _event(
          run,
          ActivityType.rateLimited,
          severity: Severity.warn,
          payload: {'retryAfterSec': ?retryAfter?.inSeconds},
        );
      case SessionInvalid(:final reason):
        await _stopForSession(
          run,
          AccountStatus.needsRelogin,
          reason == SessionReason.challenge ? 'challenge' : 'login_required',
        );
      case AccountRestricted():
        await _stopForSession(run, AccountStatus.restricted, 'restricted');
      case SchemaChanged():
        run.failed++;
        run.errorCode ??= 'schema_changed';
        run.schemaFailures++;
        if (run.schemaFailures == 1) {
          await _event(
            run,
            ActivityType.platformChanged,
            severity: Severity.error,
            payload: {'reason': 'schema_changed'},
          );
        }
        if (run.schemaFailures >= _maxSchemaFailures) {
          run.result = CheckResult.failed;
        }
      case UnknownFailure():
        run.failed++;
        run.errorCode ??= 'unknown';
    }
  }

  Future<void> _stopForSession(
    _Run run,
    AccountStatus status,
    String reason,
  ) async {
    final account = run.account;
    if (account != null) {
      await _accounts.setStatus(account.id, status, reason: reason);
      run.lost.add(
        LostLogin(
          accountId: account.id,
          username: account.username,
          status: status,
        ),
      );
    }
    run.end(CheckResult.failed, 'session_${status.dbValue.toLowerCase()}');
    await _event(
      run,
      ActivityType.sessionProblem,
      severity: Severity.error,
      payload: {'reason': reason},
    );
  }

  /// A login lost its session while others can go on: store it and tell the
  /// log, but do not end the run.
  Future<void> _markSession(
    _Run run,
    LoginAccount login,
    AccountStatus status,
    String reason,
  ) async {
    try {
      await _accounts.setStatus(login.id, status, reason: reason);
    } on Object catch (_) {
      // Removed meanwhile.
    }
    run.lost.add(
      LostLogin(accountId: login.id, username: login.username, status: status),
    );
    await _event(
      run,
      ActivityType.sessionProblem,
      severity: Severity.error,
      payload: {'reason': reason},
    );
  }
}

/// Mutable state of one run.
final class _Run {
  _Run({
    required this.scope,
    required this.trigger,
    required this.runId,
    required this.deadline,
  });

  final CheckScope scope;
  final CheckTrigger trigger;
  final int runId;
  final DateTime? deadline;
  LoginAccount? account;

  /// The login of the latest call.
  int? lastLogin;

  /// Logins that lost their session in this run.
  final List<LostLogin> lost = [];

  /// Logins left out for the rest of this run (limited or lost).
  final Set<int> excluded = {};

  /// Logins whose session was lost in this run.
  final Set<int> sessionLost = {};

  /// Logins that answered at least one call.
  final Set<int> okLogins = {};

  /// The failure that excluded the latest login.
  Failure? lastLoginFailure;
  ExtractionPolicy policy = ExtractionPolicy.directOnly;
  CheckResult? result;
  String? errorCode;
  Duration? retryAfter;
  int checked = 0;
  int failed = 0;
  int calls = 0;
  int pageModeUses = 0;
  int malformed = 0;
  int schemaFailures = 0;
  bool success = false;
  final List<int> newIds = [];

  void end(CheckResult r, String code) {
    result = r;
    errorCode = code;
  }
}
