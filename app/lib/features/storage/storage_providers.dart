import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:storize_app/core/providers.dart';
import 'package:storize_app/features/settings/settings_providers.dart';
import 'package:storize_domain/storize_domain.dart';

/// Space used per account, biggest first (FR-85).
final FutureProvider<AccountStorageReport> accountStorageProvider =
    FutureProvider.autoDispose<AccountStorageReport>(
      (ref) => ComputeAccountStorage(ref.watch(storageRepoProvider)).call(),
    );

/// The per-account keep-last-N-days values. Accounts that follow the global
/// setting are absent.
final FutureProvider<Map<int, int>> retentionOverridesProvider =
    FutureProvider.autoDispose<Map<int, int>>(
      (ref) => ref.watch(storageRepoProvider).retentionOverrides(),
    );

/// What setting [TargetRetentionQuery.targetId] to
/// [TargetRetentionQuery.days] would delete now. Same selection as the run.
final FutureProviderFamily<RetentionPreviewResult, TargetRetentionQuery>
targetRetentionPreviewProvider = FutureProvider.autoDispose
    .family<RetentionPreviewResult, TargetRetentionQuery>(
      (ref, q) => PreviewRetention(
        settings: ref.watch(settingsRepoProvider),
        content: ref.watch(contentRepoProvider),
        storage: ref.watch(storageRepoProvider),
        clock: ref.watch(clockProvider),
      ).forTarget(q.targetId, q.days),
    );

/// The key of [targetRetentionPreviewProvider].
@immutable
final class TargetRetentionQuery {
  /// Creates a key. A null [days] means "follow the global setting".
  const TargetRetentionQuery(this.targetId, this.days);

  /// The account.
  final int targetId;

  /// The keep-last days, or null.
  final int? days;

  @override
  bool operator ==(Object other) =>
      other is TargetRetentionQuery &&
      other.targetId == targetId &&
      other.days == days;

  @override
  int get hashCode => Object.hash(targetId, days);
}

/// The choices of the per-account window (FR-85). Null follows the global
/// setting.
const List<int?> retentionChoices = [null, 1, 3, 7, 14, 30, 90];

/// The storage write actions. Widgets call these; they never touch the repo.
final storageActionsProvider = Provider<StorageActions>(StorageActions.new);

/// Writes the per-account window and runs retention after it.
class StorageActions {
  /// Creates the actions.
  StorageActions(this._ref);

  final Ref _ref;

  /// Stores [days] for [targetId] (null follows the global setting). When
  /// [applyNow] is true, a retention pass follows, which deletes what the new
  /// window makes eligible.
  Future<void> setRetention(
    int targetId,
    int? days, {
    required bool applyNow,
  }) async {
    await _ref.read(storageRepoProvider).setRetentionDays(targetId, days);
    _ref
      ..invalidate(retentionOverridesProvider)
      ..invalidate(accountStorageProvider);
    if (applyNow) {
      await _ref.read(applyRetentionProvider).call();
      _ref.invalidate(accountStorageProvider);
    }
  }
}

/// Phases of the duplicate finder.
enum DuplicatesPhase {
  /// Nothing started.
  idle,

  /// Hashing old files and grouping.
  scanning,

  /// Groups are listed.
  ready,

  /// Deleting the chosen extras.
  deleting,
}

/// The state of the duplicates page.
@immutable
final class DuplicatesState {
  /// Creates a state.
  const DuplicatesState({
    this.phase = DuplicatesPhase.idle,
    this.done = 0,
    this.total = 0,
    this.groups = const [],
    this.toDelete = const {},
    this.skippedFiles = 0,
    this.cancelled = false,
    this.lastResult,
  });

  /// The phase.
  final DuplicatesPhase phase;

  /// Files looked at in the scan.
  final int done;

  /// Files the scan has to look at.
  final int total;

  /// The groups found.
  final List<DuplicateGroup> groups;

  /// Media IDs chosen for deletion, per group hash.
  final Map<String, Set<int>> toDelete;

  /// Files the scan could not read.
  final int skippedFiles;

  /// The user stopped the scan.
  final bool cancelled;

  /// The outcome of the last deletion.
  final DeleteDuplicatesResult? lastResult;

  /// How many files are chosen.
  int get chosenCount => toDelete.values.fold(0, (a, s) => a + s.length);

  /// Bytes of the chosen files.
  int get chosenBytes {
    var bytes = 0;
    for (final g in groups) {
      final chosen = toDelete[g.hash] ?? const <int>{};
      for (final c in g.copies) {
        if (chosen.contains(c.media.id)) bytes += c.sizeBytes;
      }
    }
    return bytes;
  }

  /// A copy with changes.
  DuplicatesState copyWith({
    DuplicatesPhase? phase,
    int? done,
    int? total,
    List<DuplicateGroup>? groups,
    Map<String, Set<int>>? toDelete,
    int? skippedFiles,
    bool? cancelled,
    DeleteDuplicatesResult? lastResult,
  }) => DuplicatesState(
    phase: phase ?? this.phase,
    done: done ?? this.done,
    total: total ?? this.total,
    groups: groups ?? this.groups,
    toDelete: toDelete ?? this.toDelete,
    skippedFiles: skippedFiles ?? this.skippedFiles,
    cancelled: cancelled ?? this.cancelled,
    lastResult: lastResult ?? this.lastResult,
  );
}

/// Builds [FindDuplicates]; null when no hasher is wired.
final findDuplicatesProvider = Provider<FindDuplicates?>((ref) {
  final hasher = ref.watch(contentHasherProvider);
  if (hasher == null) return null;
  return FindDuplicates(
    storage: ref.watch(storageRepoProvider),
    content: ref.watch(contentRepoProvider),
    hasher: hasher,
  );
});

/// Builds [DeleteDuplicates]; null when no hasher is wired.
final deleteDuplicatesProvider = Provider<DeleteDuplicates?>((ref) {
  final hasher = ref.watch(contentHasherProvider);
  if (hasher == null) return null;
  return DeleteDuplicates(
    storage: ref.watch(storageRepoProvider),
    content: ref.watch(contentRepoProvider),
    hasher: hasher,
    deleteContent: ref.watch(deleteContentProvider),
    removeSlide: RemoveMediaFile(
      content: ref.watch(contentRepoProvider),
      gallery: ref.watch(galleryStoreProvider),
      cache: ref.watch(mediaCacheProvider),
    ),
  );
});

/// Runs the scan and holds the user's choices on the review page.
final NotifierProvider<DuplicatesController, DuplicatesState>
duplicatesControllerProvider =
    NotifierProvider.autoDispose<DuplicatesController, DuplicatesState>(
      DuplicatesController.new,
    );

/// Scan, choose, delete.
class DuplicatesController extends Notifier<DuplicatesState> {
  ScanCancel? _cancel;

  @override
  DuplicatesState build() {
    ref.onDispose(() => _cancel?.cancel());
    return const DuplicatesState();
  }

  /// Hashes the old files (cancellable) and lists the groups. The oldest copy
  /// of each group is kept by default; every other copy is chosen.
  Future<void> scan() async {
    final find = ref.read(findDuplicatesProvider);
    if (find == null || state.phase == DuplicatesPhase.scanning) return;
    final cancel = _cancel = ScanCancel();
    state = const DuplicatesState(phase: DuplicatesPhase.scanning);
    final result = await find(
      cancel: cancel,
      onProgress: (done, total) {
        if (ref.mounted) {
          state = state.copyWith(done: done, total: total);
        }
      },
    );
    if (!ref.mounted) return;
    state = DuplicatesState(
      phase: DuplicatesPhase.ready,
      groups: result.groups,
      toDelete: {
        for (final g in result.groups)
          g.hash: {for (final c in g.copies.skip(1)) c.media.id},
      },
      skippedFiles: result.skipped,
      cancelled: result.cancelled,
    );
  }

  /// Stops a running scan; the groups found so far are listed.
  void stop() => _cancel?.cancel();

  /// Flips one copy between keep and delete. A group always keeps at least
  /// one copy: the last kept copy cannot be chosen.
  void toggle(String hash, int mediaId) {
    final group = state.groups.where((g) => g.hash == hash).firstOrNull;
    if (group == null) return;
    final chosen = {...?state.toDelete[hash]};
    if (chosen.contains(mediaId)) {
      chosen.remove(mediaId);
    } else {
      final kept = group.copies.where((c) => !chosen.contains(c.media.id));
      if (kept.length <= 1) return;
      chosen.add(mediaId);
    }
    state = state.copyWith(toDelete: {...state.toDelete, hash: chosen});
  }

  /// Deletes the chosen extras through [DeleteDuplicates], then scans again
  /// (without hashing anything new) to show what is left.
  Future<DeleteDuplicatesResult?> deleteChosen() async {
    final delete = ref.read(deleteDuplicatesProvider);
    if (delete == null || state.phase != DuplicatesPhase.ready) return null;
    final choices = [
      for (final e in state.toDelete.entries)
        if (e.value.isNotEmpty) DuplicateDeletion(e.key, e.value),
    ];
    state = state.copyWith(phase: DuplicatesPhase.deleting);
    final result = await delete(choices);
    if (!ref.mounted) return result;
    ref.invalidate(accountStorageProvider);
    await scan();
    if (ref.mounted) state = state.copyWith(lastResult: result);
    return result;
  }
}
