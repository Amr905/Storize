import 'package:meta/meta.dart';
import 'package:storize_domain/src/entities/content.dart';
import 'package:storize_domain/src/entities/content_with_media.dart';
import 'package:storize_domain/src/entities/media_file.dart';
import 'package:storize_domain/src/ports/content_hasher.dart';
import 'package:storize_domain/src/ports/diagnostic_log.dart';
import 'package:storize_domain/src/repos/content_repo.dart';
import 'package:storize_domain/src/repos/storage_repo.dart';
import 'package:storize_domain/src/usecases/delete_content.dart';
import 'package:storize_domain/src/usecases/remove_media_file.dart';

/// Lets the caller stop a running scan.
final class ScanCancel {
  bool _cancelled = false;

  /// True once [cancel] was called.
  bool get isCancelled => _cancelled;

  /// Asks the scan to stop after the file it is hashing.
  void cancel() => _cancelled = true;
}

/// Progress of a scan: [done] of [total] files looked at.
typedef ScanProgress = void Function(int done, int total);

/// One saved copy in a duplicate group.
@immutable
final class DuplicateCopy {
  /// Creates a copy.
  const DuplicateCopy({required this.media, required this.content});

  /// The saved file.
  final MediaFile media;

  /// The item it belongs to (for the account and the dates).
  final Content content;

  /// When Storize saved it (the download time, else the detection time).
  DateTime get savedAt => media.downloadedAt ?? content.detectedAt;

  /// The file size, 0 when unknown.
  int get sizeBytes => media.sizeBytes ?? 0;
}

/// Two or more saved files with the same content.
@immutable
final class DuplicateGroup {
  /// Creates a group. [copies] is copied and ordered oldest first (by
  /// [DuplicateCopy.savedAt], then media ID).
  DuplicateGroup(this.hash, List<DuplicateCopy> copies)
    : copies = List.unmodifiable(
        copies.toList()..sort((a, b) {
          final byTime = a.savedAt.compareTo(b.savedAt);
          return byTime != 0 ? byTime : a.media.id.compareTo(b.media.id);
        }),
      );

  /// The shared content hash.
  final String hash;

  /// The copies, oldest first.
  final List<DuplicateCopy> copies;

  /// The copy kept by default: the oldest.
  DuplicateCopy get defaultKeep => copies.first;

  /// Bytes freed when everything but [defaultKeep] is deleted.
  int get extraBytes => copies.skip(1).fold(0, (a, c) => a + c.sizeBytes);
}

/// The outcome of [FindDuplicates].
@immutable
final class DuplicateScanResult {
  /// Creates a result.
  DuplicateScanResult({
    required List<DuplicateGroup> groups,
    required this.hashed,
    required this.skipped,
    required this.cancelled,
  }) : groups = List.unmodifiable(groups);

  /// Groups of two or more copies, the most space to win first.
  final List<DuplicateGroup> groups;

  /// Files hashed in this scan (the lazy backfill).
  final int hashed;

  /// Files skipped because they are missing or unreadable.
  final int skipped;

  /// True when the user stopped the scan early. The groups found so far are
  /// still listed.
  final bool cancelled;
}

/// Finds duplicate files by content hash (FR-85).
///
/// New downloads are hashed when they are saved. This hashes the older files
/// that have no hash yet, one at a time, with progress and cancellation; a
/// missing or unreadable file is skipped and counted. Then it groups files
/// with the same hash. It makes no Instagram call and logs only counts.
final class FindDuplicates {
  /// Creates the use case.
  FindDuplicates({
    required this._storage,
    required this._content,
    required this._hasher,
    this._log,
  });

  final StorageRepo _storage;
  final ContentRepo _content;
  final ContentHasher _hasher;
  final DiagnosticLog? _log;

  /// Runs the scan.
  Future<DuplicateScanResult> call({
    ScanProgress? onProgress,
    ScanCancel? cancel,
  }) async {
    final pending = await _storage.unhashedMedia();
    var done = 0;
    var hashed = 0;
    var skipped = 0;
    var cancelled = false;
    onProgress?.call(0, pending.length);
    for (final file in pending) {
      if (cancel?.isCancelled ?? false) {
        cancelled = true;
        break;
      }
      final uri = file.contentUri;
      String? hash;
      if (uri != null) {
        try {
          hash = await _hasher.hashReference(uri);
        } on Object {
          hash = null;
        }
      }
      if (hash == null) {
        skipped++;
      } else {
        await _storage.setContentHash(file.id, hash);
        hashed++;
      }
      done++;
      onProgress?.call(done, pending.length);
    }
    final groups = await _groups();
    _log?.log(
      LogLevel.info,
      'duplicates',
      'scan: hashed $hashed, skipped $skipped, groups ${groups.length}, '
          'cancelled $cancelled',
    );
    return DuplicateScanResult(
      groups: groups,
      hashed: hashed,
      skipped: skipped,
      cancelled: cancelled,
    );
  }

  Future<List<DuplicateGroup>> _groups() async {
    final raw = await _storage.duplicateGroups();
    final contentIds = {
      for (final g in raw.values)
        for (final m in g) m.contentId,
    };
    final byId = <int, ContentWithMedia>{
      for (final c in await _content.getByIds(contentIds)) c.content.id: c,
    };
    final groups = <DuplicateGroup>[];
    for (final entry in raw.entries) {
      final copies = [
        for (final m in entry.value)
          if (byId[m.contentId] case final ContentWithMedia c)
            DuplicateCopy(media: m, content: c.content),
      ];
      if (copies.length >= 2) groups.add(DuplicateGroup(entry.key, copies));
    }
    groups.sort((a, b) {
      final bySpace = b.extraBytes.compareTo(a.extraBytes);
      return bySpace != 0 ? bySpace : a.hash.compareTo(b.hash);
    });
    return groups;
  }
}

/// The extras the user chose to delete from one group.
@immutable
final class DuplicateDeletion {
  /// Creates a choice.
  DuplicateDeletion(this.hash, Iterable<int> mediaFileIds)
    : mediaFileIds = Set.unmodifiable(mediaFileIds);

  /// The group's hash.
  final String hash;

  /// The media files to delete.
  final Set<int> mediaFileIds;
}

/// Why a duplicate was not deleted.
enum DuplicateSkip {
  /// Deleting it would remove every copy of the group (or no copy could be
  /// verified to stay).
  lastCopy,

  /// It is not (any more) a saved file of that group.
  notInGroup,

  /// Its file is missing or its hash changed since the scan.
  changed,

  /// The gallery refused or failed to delete it.
  failed,
}

/// The outcome of [DeleteDuplicates]. Carries no names, paths or URLs.
@immutable
final class DeleteDuplicatesResult {
  /// Creates a result.
  DeleteDuplicatesResult({
    required this.deletedFiles,
    required this.freedBytes,
    required Map<int, DuplicateSkip> skipped,
  }) : skipped = Map.unmodifiable(skipped);

  /// Media files deleted.
  final int deletedFiles;

  /// Bytes freed.
  final int freedBytes;

  /// Media file ID to the reason it was kept.
  final Map<int, DuplicateSkip> skipped;
}

/// Deletes the extra copies of duplicate groups (FR-85).
///
/// **Invariant: the last copy of a group is never deleted.** It is enforced
/// here, not only in the UI. Per group, just before deleting:
/// 1. The group is read again. A requested ID that is no longer a saved file
///    with that hash is skipped ([DuplicateSkip.notInGroup]).
/// 2. If the request covers every copy of the group, nothing is deleted
///    ([DuplicateSkip.lastCopy]).
/// 3. The files are hashed again. At least one copy that stays must still hold
///    the group's hash, else nothing is deleted ([DuplicateSkip.lastCopy]).
///    A file to delete whose hash changed or is missing is skipped
///    ([DuplicateSkip.changed]).
///
/// An extra that is the only file of its item is deleted with the item
/// ([DeleteContent]). An extra that is one slide of a carousel is removed as a
/// slide ([RemoveMediaFile], EC-20); the other slides stay. Gallery files go
/// first, then rows (BR-9).
final class DeleteDuplicates {
  /// Creates the use case.
  DeleteDuplicates({
    required this._storage,
    required this._content,
    required this._hasher,
    required this._deleteContent,
    required this._removeSlide,
    this._log,
  });

  final StorageRepo _storage;
  final ContentRepo _content;
  final ContentHasher _hasher;
  final DeleteContent _deleteContent;
  final RemoveMediaFile _removeSlide;
  final DiagnosticLog? _log;

  /// Runs one at a time in this isolate, whichever instance is used, so two
  /// overlapping requests (a page left and opened again mid-delete) can never
  /// each pass the keeper check and remove every copy (T-068 QA-1).
  static Future<void> _queue = Future<void>.value();

  /// Deletes the chosen extras. Calls are serialised: each one reads its
  /// groups again only after the previous call has finished.
  Future<DeleteDuplicatesResult> call(Iterable<DuplicateDeletion> choices) {
    final list = choices.toList(growable: false);
    final run = _queue.then((_) => _run(list));
    _queue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  Future<DeleteDuplicatesResult> _run(List<DuplicateDeletion> choices) async {
    final merged = <String, Set<int>>{};
    for (final c in choices) {
      merged.putIfAbsent(c.hash, () => {}).addAll(c.mediaFileIds);
    }
    var deleted = 0;
    var freed = 0;
    final skipped = <int, DuplicateSkip>{};
    for (final entry in merged.entries) {
      final group = await _storage.mediaByHash(entry.key);
      final inGroup = {for (final m in group) m.id: m};
      final wanted = <MediaFile>[];
      for (final id in entry.value) {
        final m = inGroup[id];
        if (m == null) {
          skipped[id] = DuplicateSkip.notInGroup;
        } else {
          wanted.add(m);
        }
      }
      if (wanted.isEmpty) continue;
      final keepers = group.where((m) => !entry.value.contains(m.id)).toList();
      if (keepers.isEmpty) {
        for (final m in wanted) {
          skipped[m.id] = DuplicateSkip.lastCopy;
        }
        continue;
      }
      var verifiedKeeper = false;
      for (final k in keepers) {
        if (await _holds(k, entry.key)) {
          verifiedKeeper = true;
          break;
        }
      }
      if (!verifiedKeeper) {
        for (final m in wanted) {
          skipped[m.id] = DuplicateSkip.lastCopy;
        }
        continue;
      }
      for (final m in wanted) {
        if (!await _holds(m, entry.key)) {
          skipped[m.id] = DuplicateSkip.changed;
          continue;
        }
        if (await _delete(m)) {
          deleted++;
          freed += m.sizeBytes ?? 0;
        } else {
          skipped[m.id] = DuplicateSkip.failed;
        }
      }
    }
    _log?.log(
      LogLevel.info,
      'duplicates',
      'delete: deleted $deleted, skipped ${skipped.length}',
    );
    return DeleteDuplicatesResult(
      deletedFiles: deleted,
      freedBytes: freed,
      skipped: skipped,
    );
  }

  Future<bool> _holds(MediaFile file, String hash) async {
    final uri = file.contentUri;
    if (uri == null) return false;
    try {
      return await _hasher.hashReference(uri) == hash;
    } on Object {
      return false;
    }
  }

  Future<bool> _delete(MediaFile file) async {
    final item = await _content.getById(file.contentId);
    if (item == null) return false;
    if (item.media.length <= 1) {
      final r = await _deleteContent.deleteLoaded([item]);
      return r.deletedContentIds.contains(item.content.id);
    }
    final r = await _removeSlide(file.contentId, file.id);
    return r.removed;
  }
}
