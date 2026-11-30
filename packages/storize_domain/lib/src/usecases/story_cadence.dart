import 'package:meta/meta.dart';
import 'package:storize_domain/src/entities/target.dart';
import 'package:storize_model/storize_model.dart';

/// How many stories of one target were stored lately (FR-83).
///
/// Days are UTC days, so the numbers do not depend on the phone's time zone.
@immutable
final class StoryActivity {
  /// Creates the counts.
  const StoryActivity({
    this.stories7d = 0,
    this.days7d = 0,
    this.stories30d = 0,
  });

  /// No stories in the last 30 days.
  static const StoryActivity none = StoryActivity();

  /// Stories posted in the last 7 days.
  final int stories7d;

  /// The distinct UTC days of those stories.
  final int days7d;

  /// Stories posted in the last 30 days (includes the last 7).
  final int stories30d;

  @override
  bool operator ==(Object other) =>
      other is StoryActivity &&
      other.stories7d == stories7d &&
      other.days7d == days7d &&
      other.stories30d == stories30d;

  @override
  int get hashCode => Object.hash(stories7d, days7d, stories30d);

  @override
  String toString() =>
      'StoryActivity(7d: $stories7d in $days7d days, 30d: $stories30d)';
}

/// Reads [StoryActivity] from local storage. Makes no Instagram call.
///
/// A separate port so `ContentRepo` does not change. Implemented by
/// `DriftContentRepo` and `FakeContentRepo`.
// Kept as its own port: one method is enough here.
// ignore: one_member_abstracts
abstract interface class StoryActivityRepo {
  /// The story counts per target ID at [now], from `content.posted_at`.
  /// A target without stories in 30 days is absent from the map.
  Future<Map<int, StoryActivity>> storyActivity(DateTime now);
}

/// The adaptive story check interval of a target (FR-83).
abstract final class StoryCadence {
  /// The shortest interval (the WorkManager minimum).
  static const Duration busy = Duration(minutes: 15);

  /// At least one story a day.
  static const Duration daily = Duration(minutes: 30);

  /// Some stories in 7 days.
  static const Duration occasional = Duration(hours: 1);

  /// No story in 7 days.
  static const Duration quiet = Duration(hours: 3);

  /// The longest interval: no story in 30 days, or "Rarely".
  static const Duration idle = Duration(hours: 6);

  /// A "due" check may start this much early, because WorkManager runs a
  /// periodic task a little before or after its period.
  static const Duration slack = Duration(minutes: 2);

  /// Stories per day (over 7 days) for the [busy] tier.
  static const int busyPerDay = 3;

  /// Stories per day (over 7 days) for the [daily] tier.
  static const int dailyPerDay = 1;

  /// The distinct days the busy and daily tiers need, so one burst on a
  /// single day does not make an account "active".
  static const int minActiveDays = 3;

  /// Window of a new target that is never treated as idle: it has had no
  /// time to show its pattern.
  static const Duration newTargetGrace = Duration(days: 30);

  /// The story interval of [target] at [now].
  ///
  /// [normal] is the global story interval of the settings (the "Normal"
  /// choice). An override wins over the computed value. [activity] is the
  /// target's counts from [StoryActivityRepo.storyActivity]; null means none.
  /// Never shorter than 15 min.
  static Duration intervalFor(
    Target target,
    DateTime now, {
    required Duration normal,
    StoryActivity? activity,
  }) {
    switch (target.checkCadence) {
      case CheckCadence.often:
        return busy;
      case CheckCadence.normal:
        return normal < busy ? busy : normal;
      case CheckCadence.rarely:
        return idle;
      case CheckCadence.auto:
        break;
    }
    final a = activity ?? StoryActivity.none;
    if (a.stories7d >= busyPerDay * 7 && a.days7d >= minActiveDays) {
      return busy;
    }
    if (a.stories7d >= dailyPerDay * 7 && a.days7d >= minActiveDays) {
      return daily;
    }
    if (a.stories7d > 0) return occasional;
    if (a.stories30d > 0) return quiet;
    final isNew =
        now.toUtc().difference(target.addedAt.toUtc()) < newTargetGrace;
    return isNew ? quiet : idle;
  }

  /// Whether [target] is due for a story check at [now] with [interval].
  /// A target never checked is always due, and so is one whose last check is
  /// in the future (clock skew), so it can never be starved (T-066 QA).
  static bool isDue(Target target, DateTime now, Duration interval) {
    final last = target.lastStoriesCheckAt;
    if (last == null) return true;
    final n = now.toUtc();
    final l = last.toUtc();
    if (l.isAfter(n)) return true;
    return n.difference(l) >= interval - slack;
  }

  /// Whether the periodic story task must run every 15 minutes: some target
  /// has an interval shorter than the global one ([normal]).
  static bool needsFastTask(Iterable<Duration> intervals, Duration normal) =>
      normal > busy && intervals.any((d) => d < normal);
}
