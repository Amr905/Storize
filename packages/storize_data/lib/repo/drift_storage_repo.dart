import 'package:drift/drift.dart';
import 'package:storize_data/db/db.dart';
import 'package:storize_data/repo/drift_content_repo.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

/// [StorageRepo] over the drift database (FR-85).
final class DriftStorageRepo implements StorageRepo {
  /// Creates the repo over the database.
  DriftStorageRepo(this._db);

  final StorizeDatabase _db;

  /// DONE rows that have a file reference: what "saved" means here.
  Expression<bool> get _saved =>
      _db.mediaFiles.status.equalsValue(MediaFileStatus.done) &
      _db.mediaFiles.contentUri.isNotNull();

  @override
  Future<List<TargetStorageUsage>> usageByTarget() async {
    final m = _db.mediaFiles;
    final c = _db.contents;
    final bytes = m.sizeBytes.sum();
    final items = c.id.count(distinct: true);
    final query =
        _db.selectOnly(m).join([innerJoin(c, c.id.equalsExp(m.contentId))])
          ..addColumns([c.targetId, bytes, items])
          ..where(m.status.equalsValue(MediaFileStatus.done))
          ..groupBy([c.targetId]);
    return [
      for (final r in await query.get())
        TargetStorageUsage(
          targetId: r.read(c.targetId)!,
          bytes: r.read(bytes) ?? 0,
          items: r.read(items) ?? 0,
        ),
    ];
  }

  @override
  Future<Map<int, int>> retentionOverrides() async {
    final t = _db.targets;
    final rows = await (_db.select(
      t,
    )..where((x) => x.retentionDays.isNotNull())).get();
    return {for (final r in rows) r.id: r.retentionDays!};
  }

  @override
  Future<void> setRetentionDays(int targetId, int? days) async {
    if (days != null && days < 1) {
      throw ArgumentError.value(days, 'days', 'must be at least 1');
    }
    await (_db.update(_db.targets)..where((t) => t.id.equals(targetId))).write(
      TargetsCompanion(retentionDays: Value(days)),
    );
  }

  @override
  Future<List<MediaFile>> unhashedMedia() async {
    final m = _db.mediaFiles;
    final rows =
        await (_db.select(m)
              ..where((x) => _saved & x.contentHash.isNull())
              ..orderBy([(x) => OrderingTerm.asc(x.id)]))
            .get();
    return rows.map(mediaFileFromRow).toList();
  }

  @override
  Future<void> setContentHash(int mediaFileId, String hash) async {
    await (_db.update(_db.mediaFiles)..where((m) => m.id.equals(mediaFileId)))
        .write(MediaFilesCompanion(contentHash: Value(hash)));
  }

  @override
  Future<Map<String, List<MediaFile>>> duplicateGroups() async {
    final m = _db.mediaFiles;
    final shared = _db.selectOnly(m)
      ..addColumns([m.contentHash])
      ..where(_saved & m.contentHash.isNotNull())
      ..groupBy([m.contentHash], having: m.id.count().isBiggerThanValue(1));
    final rows =
        await (_db.select(m)
              ..where((x) => _saved & x.contentHash.isInQuery(shared))
              ..orderBy([(x) => OrderingTerm.asc(x.id)]))
            .get();
    final groups = <String, List<MediaFile>>{};
    for (final r in rows) {
      groups.putIfAbsent(r.contentHash!, () => []).add(mediaFileFromRow(r));
    }
    return groups;
  }

  @override
  Future<List<MediaFile>> mediaByHash(String hash) async {
    final m = _db.mediaFiles;
    final rows =
        await (_db.select(m)
              ..where((x) => _saved & x.contentHash.equals(hash))
              ..orderBy([(x) => OrderingTerm.asc(x.id)]))
            .get();
    return rows.map(mediaFileFromRow).toList();
  }
}
