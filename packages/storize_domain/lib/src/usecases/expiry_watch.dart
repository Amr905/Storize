import 'package:meta/meta.dart';
import 'package:storize_domain/src/ports/clock.dart';
import 'package:storize_domain/src/ports/diagnostic_log.dart';
import 'package:storize_domain/src/ports/expiry_alert_store.dart';
import 'package:storize_domain/src/repos/content_repo.dart';
import 'package:storize_domain/src/repos/settings_repo.dart';
import 'package:storize_domain/src/repos/target_repo.dart';
import 'package:storize_model/storize_model.dart';

/// One alert to show: [count] stories of [targetId] expire soon, unsaved.
@immutable
final class ExpiryAlert {
  /// Creates an alert. [contentIds] is copied.
  ExpiryAlert({
    required this.targetId,
    required Set<int> contentIds,
    required this.soonest,
  }) : contentIds = Set<int>.unmodifiable(contentIds);

  /// The target.
  final int targetId;

  /// The stories that are not saved and expire in the window.
  final Set<int> contentIds;

  /// The earliest expiry among them (UTC).
  final DateTime soonest;

  /// How many stories.
  int get count => contentIds.length;

  @override
  String toString() => 'ExpiryAlert(targetId: $targetId, count: $count)';
}

/// The result of [ExpiryWatch.run].
@immutable
final class ExpiryWatchResult {
  /// Creates a result.
  const ExpiryWatchResult({
    this.alerts = const [],
    this.expiringByTarget = const {},
  });

  /// The alerts that are new: show each one.
  final List<ExpiryAlert> alerts;

  /// The count of expiring unsaved stories per target (the badge), including
  /// the ones that were alerted before.
  final Map<int, int> expiringByTarget;
}

/// The story expiry safety net (FR-82). Finds stories of active accounts that
/// a check saw but that are not saved yet and expire within [window], and says
/// which accounts to alert, once per account and story set. Makes no Instagram
/// call: it reads the database only.
final class ExpiryWatch {
  /// Creates the use case.
  ExpiryWatch({
    required this._content,
    required this._targets,
    required this._settings,
    required this._store,
    required this._clock,
    this._log,
    this.window = defaultWindow,
  });

  /// The default alert window: 2 hours before expiry.
  static const Duration defaultWindow = Duration(hours: 2);

  /// How long an alert record is kept (a story lives 24 hours).
  static const Duration recordTtl = Duration(hours: 24);

  /// Stories that expire within this time are alerted.
  final Duration window;

  final ContentRepo _content;
  final TargetRepo _targets;
  final SettingsRepo _settings;
  final ExpiryAlertStore _store;
  final Clock _clock;
  final DiagnosticLog? _log;

  /// The expiring unsaved stories per target at [now], for the badge. Pure
  /// over [stories] and [activeTargetIds].
  static Map<int, Set<int>> expiring(
    Iterable<UnsavedStory> stories,
    Set<int> activeTargetIds,
    DateTime now,
    Duration window,
  ) {
    final until = now.add(window);
    final byTarget = <int, Set<int>>{};
    for (final s in stories) {
      if (!activeTargetIds.contains(s.targetId)) continue;
      final at = s.expiry;
      // Edges: already expired is gone; exactly at the window end counts.
      if (!at.isAfter(now) || at.isAfter(until)) continue;
      (byTarget[s.targetId] ??= {}).add(s.contentId);
    }
    return byTarget;
  }

  /// Runs the watch at [now] (the clock when null). Never throws: a failure
  /// is logged by type and gives an empty result.
  Future<ExpiryWatchResult> run([DateTime? now]) async {
    try {
      return await _run((now ?? _clock.now()).toUtc());
    } on Object catch (error) {
      _log?.log(
        LogLevel.warn,
        'expiry',
        'watch_failed type=${error.runtimeType}',
      );
      return const ExpiryWatchResult();
    }
  }

  Future<ExpiryWatchResult> _run(DateTime now) async {
    final stories = await _content.unsavedStories();
    final active = {
      for (final t in await _targets.listActive(CheckScope.all))
        if (t.status == TargetStatus.active) t.id,
    };
    final byTarget = expiring(stories, active, now, window);

    // Drop records past their TTL.
    final stored = await _store.load();
    final records = {
      for (final e in stored.entries)
        if (now.difference(e.value.alertedAt) < recordTtl) e.key: e.value,
    };
    var changed = records.length != stored.length;

    final alerts = <ExpiryAlert>[];
    if ((await _settings.get()).notifyExpiring) {
      for (final e in byTarget.entries) {
        final known = records[e.key]?.contentIds ?? const <int>{};
        // A new story in the set alerts again; a smaller set does not.
        if (known.containsAll(e.value)) continue;
        final soonest = stories
            .where((s) => s.targetId == e.key && e.value.contains(s.contentId))
            .map((s) => s.expiry)
            .reduce((a, b) => a.isBefore(b) ? a : b);
        alerts.add(
          ExpiryAlert(targetId: e.key, contentIds: e.value, soonest: soonest),
        );
        records[e.key] = ExpiryAlertRecord(
          contentIds: {...known, ...e.value},
          alertedAt: now,
        );
        changed = true;
      }
    }
    if (changed) await _store.save(records);
    if (alerts.isNotEmpty || byTarget.isNotEmpty) {
      _log?.log(
        LogLevel.info,
        'expiry',
        'watch accounts=${byTarget.length} alerts=${alerts.length}',
      );
    }
    return ExpiryWatchResult(
      alerts: alerts,
      expiringByTarget: {
        for (final e in byTarget.entries) e.key: e.value.length,
      },
    );
  }
}
