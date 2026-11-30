import 'package:meta/meta.dart';
import 'package:storize_domain/src/entities/media_file.dart';

/// Saved media of one account: bytes and item count (FR-85).
@immutable
final class TargetStorageUsage {
  /// Creates a usage row.
  const TargetStorageUsage({
    required this.targetId,
    required this.bytes,
    required this.items,
  });

  /// The account.
  final int targetId;

  /// Sum of `sizeBytes` of its saved (DONE) media files.
  final int bytes;

  /// Content items (stories, posts, highlights) with at least one saved file.
  final int items;

  @override
  bool operator ==(Object other) =>
      other is TargetStorageUsage &&
      other.targetId == targetId &&
      other.bytes == bytes &&
      other.items == items;

  @override
  int get hashCode => Object.hash(targetId, bytes, items);

  @override
  String toString() =>
      'TargetStorageUsage(target: $targetId, bytes: $bytes, items: $items)';
}

/// Queries and writes behind the storage tools (FR-85): space per account,
/// per-account retention, and content hashes for the duplicate finder.
///
/// A separate port, so `ContentRepo` and `TargetRepo` keep their contracts.
abstract interface class StorageRepo {
  /// Usage per account, only for accounts with saved bytes or files. No
  /// particular order.
  Future<List<TargetStorageUsage>> usageByTarget();

  /// The per-account keep-last-N-days values. Accounts that follow the global
  /// setting are absent.
  Future<Map<int, int>> retentionOverrides();

  /// Sets the keep-last-N-days of [targetId]; null follows the global setting.
  /// An unknown ID is ignored. Throws [ArgumentError] for a value below 1.
  Future<void> setRetentionDays(int targetId, int? days);

  /// Saved (DONE, with a reference) media files that have no hash yet, oldest
  /// ID first.
  Future<List<MediaFile>> unhashedMedia();

  /// Stores the hash of media file [mediaFileId]. An unknown ID is ignored.
  Future<void> setContentHash(int mediaFileId, String hash);

  /// Saved media files grouped by hash, only groups of two or more. Each group
  /// is ordered by ID.
  Future<Map<String, List<MediaFile>>> duplicateGroups();

  /// The saved media files that have [hash], ordered by ID.
  Future<List<MediaFile>> mediaByHash(String hash);
}
