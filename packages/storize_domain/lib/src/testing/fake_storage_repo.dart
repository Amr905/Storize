import 'package:storize_domain/src/entities/media_file.dart';
import 'package:storize_domain/src/repos/storage_repo.dart';
import 'package:storize_domain/src/testing/fake_content_repo.dart';
import 'package:storize_model/storize_model.dart';

/// An in-memory [StorageRepo] over a [FakeContentRepo].
final class FakeStorageRepo implements StorageRepo {
  /// Creates the fake over [content].
  FakeStorageRepo(this.content);

  /// The content store it reads.
  final FakeContentRepo content;

  final Map<int, int> _overrides = {};

  bool _saved(MediaFile m) =>
      m.status == MediaFileStatus.done && m.contentUri != null;

  @override
  Future<List<TargetStorageUsage>> usageByTarget() async {
    final bytes = <int, int>{};
    final items = <int, Set<int>>{};
    for (final m in content.allMedia) {
      if (m.status != MediaFileStatus.done) continue;
      final c = content.contentRow(m.contentId);
      if (c == null) continue;
      bytes[c.targetId] = (bytes[c.targetId] ?? 0) + (m.sizeBytes ?? 0);
      items.putIfAbsent(c.targetId, () => {}).add(c.id);
    }
    return [
      for (final id in bytes.keys)
        TargetStorageUsage(
          targetId: id,
          bytes: bytes[id]!,
          items: items[id]!.length,
        ),
    ];
  }

  @override
  Future<Map<int, int>> retentionOverrides() async => Map.of(_overrides);

  @override
  Future<void> setRetentionDays(int targetId, int? days) async {
    if (days != null && days < 1) {
      throw ArgumentError.value(days, 'days', 'must be at least 1');
    }
    if (days == null) {
      _overrides.remove(targetId);
    } else {
      _overrides[targetId] = days;
    }
  }

  @override
  Future<List<MediaFile>> unhashedMedia() async => [
    for (final m in content.allMedia)
      if (_saved(m) && m.contentHash == null) m,
  ]..sort((a, b) => a.id.compareTo(b.id));

  @override
  Future<void> setContentHash(int mediaFileId, String hash) async {
    for (final m in content.allMedia) {
      if (m.id == mediaFileId) {
        content.putMedia(m.copyWith(contentHash: hash));
        return;
      }
    }
  }

  @override
  Future<Map<String, List<MediaFile>>> duplicateGroups() async {
    final groups = <String, List<MediaFile>>{};
    for (final m in content.allMedia) {
      final h = m.contentHash;
      if (_saved(m) && h != null) groups.putIfAbsent(h, () => []).add(m);
    }
    groups.removeWhere((_, v) => v.length < 2);
    for (final v in groups.values) {
      v.sort((a, b) => a.id.compareTo(b.id));
    }
    return groups;
  }

  @override
  Future<List<MediaFile>> mediaByHash(String hash) async => [
    for (final m in content.allMedia)
      if (_saved(m) && m.contentHash == hash) m,
  ]..sort((a, b) => a.id.compareTo(b.id));
}
