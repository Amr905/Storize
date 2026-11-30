import 'package:meta/meta.dart';
import 'package:storize_domain/src/entities/target.dart';
import 'package:storize_domain/src/exceptions.dart';
import 'package:storize_domain/src/ports/clock.dart';
import 'package:storize_domain/src/ports/content_platform.dart';
import 'package:storize_domain/src/ports/login_selector.dart';
import 'package:storize_domain/src/repos/account_repo.dart';
import 'package:storize_domain/src/repos/target_repo.dart';
import 'package:storize_domain/src/usecases/backfill_history.dart';
import 'package:storize_domain/src/usecases/record_profile_snapshot.dart';
import 'package:storize_model/storize_model.dart';

/// Why a [ResolvePendingTargets] run stopped before the end of its list.
enum ResolveStop {
  /// It went through every pending target.
  none,

  /// Instagram asked us to slow down (or the governor is paused).
  rateLimited,

  /// The network failed.
  network,

  /// No usable session (BR-7), or Instagram rejected it.
  session,

  /// Another failure (Instagram changed shape, unknown); the rest waits.
  other,

  /// The deadline passed.
  deadline,
}

/// The result of [ResolvePendingTargets.run].
@immutable
final class ResolvePendingResult {
  /// Creates a result.
  const ResolvePendingResult({
    this.resolved = 0,
    this.merged = 0,
    this.unavailable = 0,
    this.notVisible = 0,
    this.gaveUp = 0,
    this.remaining = 0,
    this.stop = ResolveStop.none,
  });

  /// Targets that became active.
  final int resolved;

  /// Pending rows dropped because the account was already tracked.
  final int merged;

  /// Targets whose account does not exist.
  final int unavailable;

  /// Targets whose account cannot be seen.
  final int notVisible;

  /// Targets the lookup gave up on in this run (T-072, visible error).
  final int gaveUp;

  /// Targets still pending after the run.
  final int remaining;

  /// Why the run stopped early, or [ResolveStop.none].
  final ResolveStop stop;
}

/// Looks up the targets that were added while Instagram was limited or
/// unreachable (FR-73), one by one, oldest first.
///
/// A lookup that hits a rate limit or a network failure stops the run and
/// leaves the rest pending. A pending row is re-read before each write, so a
/// target the user removed or changed meanwhile is not overwritten. Never
/// throws for expected failures.
final class ResolvePendingTargets {
  /// Creates the use case.
  ResolvePendingTargets({
    required this._platform,
    required this._targets,
    required this._accounts,
    required this._history,
    required this._clock,
    this._profileSnapshot,
  });

  final ContentPlatform _platform;
  final TargetRepo _targets;
  final AccountRepo _accounts;
  final BackfillHistory _history;
  final Clock _clock;
  final RecordProfileSnapshot? _profileSnapshot;

  /// Resolves the pending targets until [deadline], if given.
  Future<ResolvePendingResult> run({DateTime? deadline}) async =>
      _resolve(await _pendingIds(), deadline);

  /// "Try again" on a target the lookup gave up on (T-072): clears the failed
  /// attempts and looks the account up now. Meant for a user-initiated,
  /// foreground call. Does nothing for a target that is neither pending nor
  /// in the lookup-failed state.
  Future<ResolvePendingResult> retry(int id) async {
    final t = await _targets.getById(id);
    if (t == null ||
        (t.status != TargetStatus.pendingLookup &&
            !LookupFailures.isGaveUp(t))) {
      return const ResolvePendingResult();
    }
    await _targets.update(
      t.copyWith(
        status: TargetStatus.pendingLookup,
        statusReason: null,
        lastCheckCode: null,
      ),
    );
    return _resolve([id], null);
  }

  Future<ResolvePendingResult> _resolve(
    List<int> ids,
    DateTime? deadline,
  ) async {
    if (ids.isEmpty) return const ResolvePendingResult();
    // Any usable login will do (the platform picks one).
    if (await LoginScope.resolve(_accounts) == null) {
      return ResolvePendingResult(
        remaining: ids.length,
        stop: ResolveStop.session,
      );
    }

    var resolved = 0;
    var merged = 0;
    var unavailable = 0;
    var notVisible = 0;
    var gaveUp = 0;
    var stop = ResolveStop.none;
    for (final id in ids) {
      if (deadline != null && !_clock.now().isBefore(deadline)) {
        stop = ResolveStop.deadline;
        break;
      }
      final pending = await _targets.getById(id);
      if (pending == null || pending.status != TargetStatus.pendingLookup) {
        continue;
      }
      final res = await _platform.resolveUser(pending.username);
      switch (res) {
        case Ok(:final value):
          switch (await _apply(id, value)) {
            case _Applied.active:
              resolved++;
            case _Applied.notVisible:
              notVisible++;
            case _Applied.merged:
              merged++;
            case _Applied.gone:
              break;
          }
        case Err(:final failure):
          switch (failure) {
            case TargetNotFound():
              if (await _finish(id, TargetStatus.unavailable, 'not_found')) {
                unavailable++;
              }
            case TargetNotVisible():
              if (await _finish(id, TargetStatus.notVisible, 'not_visible')) {
                notVisible++;
              }
            case RateLimited():
              stop = ResolveStop.rateLimited;
            case NetworkFailure():
              stop = ResolveStop.network;
            case SessionInvalid() || AccountRestricted():
              stop = ResolveStop.session;
            case SchemaChanged() || UnknownFailure():
              stop = ResolveStop.other;
              if (await _countFailure(id, failure)) gaveUp++;
          }
      }
      if (stop != ResolveStop.none) break;
    }
    return ResolvePendingResult(
      resolved: resolved,
      merged: merged,
      unavailable: unavailable,
      notVisible: notVisible,
      gaveUp: gaveUp,
      remaining: (await _pendingIds()).length,
      stop: stop,
    );
  }

  Future<List<int>> _pendingIds() async {
    final all = await _targets.watchAll().first;
    final ids = [
      for (final t in all)
        if (t.status == TargetStatus.pendingLookup &&
            t.platform == _platform.id)
          t.id,
    ]..sort();
    return ids;
  }

  /// Sets a final status on a still-pending target. False if it changed.
  Future<bool> _finish(int id, TargetStatus status, String reason) async {
    final t = await _targets.getById(id);
    if (t == null || t.status != TargetStatus.pendingLookup) return false;
    await _targets.update(
      t.copyWith(status: status, statusReason: reason, lastCheckCode: null),
    );
    return true;
  }

  /// Counts one SchemaChanged/Unknown failure of a pending target (T-072).
  /// After [LookupFailures.maxAttempts] failures spread over at least
  /// [LookupFailures.minSpan] the target gets the visible lookup-failed state
  /// (status error). Returns true when it did.
  Future<bool> _countFailure(int id, Failure failure) async {
    final t = await _targets.getById(id);
    if (t == null || t.status != TargetStatus.pendingLookup) return false;
    final now = _clock.now();
    final before = LookupFailures.read(t);
    final count = (before?.count ?? 0) + 1;
    final first = before?.first ?? now;
    if (count >= LookupFailures.maxAttempts &&
        now.difference(first) >= LookupFailures.minSpan) {
      await _targets.update(
        t.copyWith(
          status: TargetStatus.error,
          statusReason: failure is SchemaChanged
              ? LookupFailures.reasonSchema
              : LookupFailures.reasonUnknown,
          lastCheckCode: LookupFailures.gaveUpCode,
        ),
      );
      return true;
    }
    await _targets.update(
      t.copyWith(lastCheckCode: LookupFailures.encode(count, first)),
    );
    return false;
  }

  Future<_Applied> _apply(int id, RemoteUser user) async {
    final t = await _targets.getById(id);
    if (t == null || t.status != TargetStatus.pendingLookup) {
      return _Applied.gone;
    }
    // The same account is already tracked: keep that row, drop this one. A
    // pending row never has content (checks skip it), so no file is lost.
    final existing = await _targets.getByRemoteUserId(
      t.platform,
      user.remoteUserId,
    );
    if (existing != null && existing.id != t.id) {
      await _targets.delete(t.id);
      return _Applied.merged;
    }

    final hidden =
        user.blockedByViewer || (user.isPrivate && !user.followedByViewer);
    final next = t.copyWith(
      remoteUserId: user.remoteUserId,
      username: user.username,
      displayName: user.displayName ?? t.displayName,
      isPrivate: user.isPrivate,
      status: hidden ? TargetStatus.notVisible : TargetStatus.active,
      lastCheckCode: null,
      statusReason: hidden
          ? (user.blockedByViewer ? 'blocked' : 'private')
          : null,
    );
    try {
      await _targets.update(next);
    } on DuplicateEntityException {
      // Lost a race with another run or an add: the other row wins.
      await _targets.delete(t.id);
      return _Applied.merged;
    }
    if (hidden) return _Applied.notVisible;

    // FR-84: the first copy of the profile, from the lookup just made (no
    // extra Instagram request). Best effort.
    try {
      await _profileSnapshot?.call(next, user);
    } on Object {
      // The daily pass takes the first copy later.
    }

    final since = t.historySince;
    final badSince =
        t.historyRange == HistoryRange.since &&
        (since == null || since.isAfter(_clock.now()));
    if (t.historyRange != HistoryRange.none && !badSince) {
      await _history.start(t.id, t.historyRange, since: since);
    }
    return _Applied.active;
  }
}

enum _Applied { active, notVisible, merged, gone }

/// The failed lookup attempts of a pending target (T-072), kept in the
/// existing `lastCheckCode` column (a pending target is never checked, so the
/// column is free): `lookup:<count>:<first failure, ms since epoch>`. The
/// final state is status `error` with `lastCheckCode == gaveUpCode`.
abstract final class LookupFailures {
  /// Failures needed before the lookup gives up.
  static const int maxAttempts = 5;

  /// The least time between the first and the last of those failures.
  static const Duration minSpan = Duration(hours: 6);

  /// `lastCheckCode` of a target the lookup gave up on.
  static const String gaveUpCode = 'lookup_failed';

  /// `statusReason` when Instagram's reply had an unexpected shape.
  static const String reasonSchema = 'schema_changed';

  /// `statusReason` for any other failure.
  static const String reasonUnknown = 'unknown';

  /// Whether the lookup gave up on [t] (it shows "Couldn't look up").
  static bool isGaveUp(Target t) =>
      t.status == TargetStatus.error && t.lastCheckCode == gaveUpCode;

  /// The stored attempts of [t], or null.
  static ({int count, DateTime first})? read(Target t) {
    final parts = t.lastCheckCode?.split(':');
    if (parts == null || parts.length != 3 || parts[0] != 'lookup') return null;
    final count = int.tryParse(parts[1]);
    final ms = int.tryParse(parts[2]);
    if (count == null || ms == null || count < 0) return null;
    return (
      count: count,
      first: DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
    );
  }

  /// The stored form of [count] failures since [first].
  static String encode(int count, DateTime first) =>
      'lookup:$count:${first.millisecondsSinceEpoch}';
}
