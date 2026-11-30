import 'package:drift/drift.dart';
import 'package:storize_data/db/db.dart';
import 'package:storize_domain/storize_domain.dart';

/// [ProfileHistoryRepo] over `profile_snapshot` and `profile_check` (v5).
final class DriftProfileHistoryRepo implements ProfileHistoryRepo {
  /// Creates the repo over [_db].
  DriftProfileHistoryRepo(this._db);

  final StorizeDatabase _db;

  SimpleSelectStatement<$ProfileSnapshotsTable, ProfileSnapshotRow> _of(
    int targetId,
  ) => _db.select(_db.profileSnapshots)
    ..where((r) => r.targetId.equals(targetId))
    ..orderBy([
      (r) => OrderingTerm.desc(r.takenAt),
      (r) => OrderingTerm.desc(r.id),
    ]);

  @override
  Future<ProfileSnapshot?> latest(int targetId) async {
    final row = await (_of(targetId)..limit(1)).getSingleOrNull();
    return row == null ? null : _toEntity(row);
  }

  @override
  Stream<List<ProfileSnapshot>> watch(int targetId) =>
      _of(targetId).watch().map((rows) => rows.map(_toEntity).toList());

  @override
  Future<List<ProfileSnapshot>> list(int targetId) async =>
      (await _of(targetId).get()).map(_toEntity).toList();

  @override
  Future<ProfileSnapshot> insert(ProfileSnapshot s) async {
    final id = await _db
        .into(_db.profileSnapshots)
        .insert(
          ProfileSnapshotsCompanion.insert(
            targetId: s.targetId,
            takenAt: s.takenAt,
            displayName: Value(s.displayName),
            biography: Value(s.biography),
            externalUrl: Value(s.externalUrl),
            picFileRef: Value(s.picFileRef),
            picHash: Value(s.picHash),
            picKey: Value(s.picKey),
          ),
        );
    return s.copyWith(id: id);
  }

  @override
  Future<void> setPicKey(int id, String? picKey) =>
      (_db.update(_db.profileSnapshots)..where((r) => r.id.equals(id))).write(
        ProfileSnapshotsCompanion(picKey: Value(picKey)),
      );

  @override
  Future<DateTime?> nextDue(int targetId) async {
    final row = await (_db.select(
      _db.profileChecks,
    )..where((r) => r.targetId.equals(targetId))).getSingleOrNull();
    return row?.nextDueAt;
  }

  @override
  Future<void> setNextDue(int targetId, DateTime at) => _db
      .into(_db.profileChecks)
      .insertOnConflictUpdate(
        ProfileChecksCompanion.insert(targetId: Value(targetId), nextDueAt: at),
      );

  @override
  Future<List<String>> pictureRefs(int targetId) async {
    final rows =
        await (_db.select(
              _db.profileSnapshots,
            )..where(
              (r) => r.targetId.equals(targetId) & r.picFileRef.isNotNull(),
            ))
            .get();
    return {for (final r in rows) r.picFileRef!}.toList();
  }

  @override
  Future<void> deleteForTarget(int targetId) async {
    await (_db.delete(
      _db.profileSnapshots,
    )..where((r) => r.targetId.equals(targetId))).go();
    await (_db.delete(
      _db.profileChecks,
    )..where((r) => r.targetId.equals(targetId))).go();
  }

  static ProfileSnapshot _toEntity(ProfileSnapshotRow r) => ProfileSnapshot(
    id: r.id,
    targetId: r.targetId,
    takenAt: r.takenAt,
    displayName: r.displayName,
    biography: r.biography,
    externalUrl: r.externalUrl,
    picFileRef: r.picFileRef,
    picHash: r.picHash,
    picKey: r.picKey,
  );
}
