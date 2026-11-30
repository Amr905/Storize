import 'package:meta/meta.dart';
import 'package:storize_domain/src/ports/clock.dart';
import 'package:storize_domain/src/repos/content_repo.dart';
import 'package:storize_domain/src/repos/settings_repo.dart';
import 'package:storize_domain/src/repos/storage_repo.dart';
import 'package:storize_domain/src/usecases/apply_retention.dart';

/// What a retention setting would delete now.
@immutable
final class RetentionPreviewResult {
  /// Creates a result.
  const RetentionPreviewResult({required this.items, required this.bytes});

  /// Items that would be deleted.
  final int items;

  /// Stored media bytes of those items.
  final int bytes;

  @override
  bool operator ==(Object other) =>
      other is RetentionPreviewResult &&
      other.items == items &&
      other.bytes == bytes;

  @override
  int get hashCode => Object.hash(items, bytes);

  @override
  String toString() => 'RetentionPreviewResult(items: $items, bytes: $bytes)';
}

/// The "X items, Y MB" preview of a retention change (FR-54, FR-85).
///
/// It selects with [planRetention], the same function [ApplyRetention] uses,
/// so the preview matches what the run deletes. It does not apply the
/// clock-skew guard of the run (the preview deletes nothing).
final class PreviewRetention {
  /// Creates the use case.
  PreviewRetention({
    required this._settings,
    required this._content,
    required this._storage,
    required this._clock,
  });

  final SettingsRepo _settings;
  final ContentRepo _content;
  final StorageRepo _storage;
  final Clock _clock;

  /// What the global window [days] would delete, with the accounts that have
  /// their own window left as they are.
  Future<RetentionPreviewResult> forGlobal(int days) async => _run(
    globalDays: days,
    overrides: await _storage.retentionOverrides(),
  );

  /// What setting account [targetId] to [days] (null: follow the global
  /// setting) would delete. Counts only that account.
  Future<RetentionPreviewResult> forTarget(int targetId, int? days) async {
    final overrides = await _storage.retentionOverrides();
    if (days == null) {
      overrides.remove(targetId);
    } else {
      overrides[targetId] = days;
    }
    return _run(
      globalDays: (await _settings.get()).retentionDays,
      overrides: overrides,
      onlyTargetId: targetId,
    );
  }

  Future<RetentionPreviewResult> _run({
    required int? globalDays,
    required Map<int, int> overrides,
    int? onlyTargetId,
  }) async {
    final now = _clock.now();
    final cutoff = retentionCandidateCutoff(
      now,
      globalDays: globalDays,
      overrides: overrides,
    );
    if (cutoff == null) return const RetentionPreviewResult(items: 0, bytes: 0);
    final plan = planRetention(
      await _content.olderThan(cutoff),
      now: now,
      globalDays: globalDays,
      overrides: overrides,
    );
    var items = 0;
    var bytes = 0;
    for (final item in plan.eligible) {
      if (onlyTargetId != null && item.content.targetId != onlyTargetId) {
        continue;
      }
      items++;
      for (final m in item.media) {
        bytes += m.sizeBytes ?? 0;
      }
    }
    return RetentionPreviewResult(items: items, bytes: bytes);
  }
}
