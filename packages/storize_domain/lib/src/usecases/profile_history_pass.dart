import 'package:meta/meta.dart';
import 'package:storize_domain/src/ports/clock.dart';
import 'package:storize_domain/src/ports/content_platform.dart';
import 'package:storize_domain/src/ports/diagnostic_log.dart';
import 'package:storize_domain/src/ports/login_selector.dart';
import 'package:storize_domain/src/ports/spare_budget.dart';
import 'package:storize_domain/src/repos/account_repo.dart';
import 'package:storize_domain/src/repos/profile_history_repo.dart';
import 'package:storize_domain/src/repos/target_repo.dart';
import 'package:storize_domain/src/usecases/record_profile_snapshot.dart';
import 'package:storize_model/storize_model.dart';

/// The result of [ProfileHistoryPass.run].
@immutable
final class ProfileHistoryPassResult {
  /// Creates a result.
  const ProfileHistoryPassResult({
    this.looked = 0,
    this.saved = 0,
    this.failed = 0,
    this.skippedBudget = false,
  });

  /// Profiles read (one governed request each).
  final int looked;

  /// New versions saved.
  final int saved;

  /// Profiles that could not be read.
  final int failed;

  /// True when the pass stopped because the budget had no room.
  final bool skippedBudget;
}

/// The daily light pass of the profile history (FR-84), run by the
/// background posts check after the check of its targets.
///
/// For each active, visible target that is due (at most once a day), it asks
/// the platform for the profile (`refreshUser`: one governed in-page query)
/// and hands it to [RecordProfileSnapshot]. It stops, without asking, when
/// [SpareBudget] says the budget has no room beyond the reserve, and at the
/// first rate limit or session problem. A failed read is tried again after
/// [retryAfter]. Never used by the foreground Check now.
final class ProfileHistoryPass {
  /// Creates the pass.
  ProfileHistoryPass({
    required this._platform,
    required this._targets,
    required this._accounts,
    required this._history,
    required this._record,
    required this._budget,
    required this._clock,
    this._log,
  });

  /// The wait before a failed read is tried again.
  static const Duration retryAfter = Duration(hours: 6);

  final ContentPlatform _platform;
  final TargetRepo _targets;
  final AccountRepo _accounts;
  final ProfileHistoryRepo _history;
  final RecordProfileSnapshot _record;
  final SpareBudget _budget;
  final Clock _clock;
  final DiagnosticLog? _log;

  /// Looks at the due targets until [deadline], if given. [targetId] limits
  /// the pass to one target.
  Future<ProfileHistoryPassResult> run({
    DateTime? deadline,
    int? targetId,
  }) async {
    // Background work: any usable login will do (the platform picks one).
    if (await LoginScope.resolve(_accounts) == null) {
      return const ProfileHistoryPassResult();
    }
    final all = await _targets.watchAll().first;
    var looked = 0;
    var saved = 0;
    var failed = 0;
    var skippedBudget = false;
    for (final t in all) {
      if (t.status != TargetStatus.active ||
          t.platform != _platform.id ||
          (targetId != null && t.id != targetId)) {
        continue;
      }
      if (deadline != null && !_clock.now().isBefore(deadline)) break;
      final now = _clock.now();
      final due = await _history.nextDue(t.id);
      if (due != null && now.isBefore(due)) continue;
      if (!await _budget.hasSpare()) {
        skippedBudget = true;
        break;
      }
      looked++;
      final res = await _platform.refreshUser(t.remoteUserId, t.username);
      switch (res) {
        case Ok(:final value):
          final outcome = await _record(t, value);
          if (outcome == ProfileRecordOutcome.first ||
              outcome == ProfileRecordOutcome.changed) {
            saved++;
          }
          if (outcome == ProfileRecordOutcome.noProfileData ||
              outcome == ProfileRecordOutcome.pictureFailed) {
            failed++;
            await _history.setNextDue(t.id, _clock.now().add(retryAfter));
          }
        case Err(:final failure):
          failed++;
          await _history.setNextDue(t.id, _clock.now().add(retryAfter));
          if (failure is RateLimited ||
              failure is SessionInvalid ||
              failure is AccountRestricted) {
            _log?.log(
              LogLevel.info,
              'profile',
              'pass_stopped failure=${failure.runtimeType}',
            );
            return ProfileHistoryPassResult(
              looked: looked,
              saved: saved,
              failed: failed,
            );
          }
      }
    }
    return ProfileHistoryPassResult(
      looked: looked,
      saved: saved,
      failed: failed,
      skippedBudget: skippedBudget,
    );
  }
}
