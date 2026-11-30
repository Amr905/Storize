import 'package:storize_domain/src/entities/profile_snapshot.dart';
import 'package:storize_domain/src/ports/profile_picture_store.dart';
import 'package:storize_domain/src/ports/spare_budget.dart';
import 'package:storize_domain/src/repos/profile_history_repo.dart';
import 'package:storize_domain/src/testing/change_feed.dart';

/// An in-memory [ProfileHistoryRepo].
final class FakeProfileHistoryRepo implements ProfileHistoryRepo {
  final List<ProfileSnapshot> _rows = [];
  final Map<int, DateTime> _due = {};
  final ChangeFeed _feed = ChangeFeed();
  int _nextId = 1;

  /// Every stored version, oldest first.
  List<ProfileSnapshot> get rows => List.unmodifiable(_rows);

  List<ProfileSnapshot> _of(int targetId) =>
      _rows.where((r) => r.targetId == targetId).toList().reversed.toList();

  @override
  Future<ProfileSnapshot?> latest(int targetId) async =>
      _of(targetId).firstOrNull;

  @override
  Stream<List<ProfileSnapshot>> watch(int targetId) =>
      _feed.watch(() => _of(targetId));

  @override
  Future<List<ProfileSnapshot>> list(int targetId) async => _of(targetId);

  @override
  Future<ProfileSnapshot> insert(ProfileSnapshot snapshot) async {
    final stored = snapshot.copyWith(id: _nextId++);
    _rows.add(stored);
    _feed.notify();
    return stored;
  }

  @override
  Future<void> setPicKey(int id, String? picKey) async {
    final i = _rows.indexWhere((r) => r.id == id);
    if (i < 0) return;
    final old = _rows[i];
    _rows[i] = ProfileSnapshot(
      id: old.id,
      targetId: old.targetId,
      takenAt: old.takenAt,
      displayName: old.displayName,
      biography: old.biography,
      externalUrl: old.externalUrl,
      picFileRef: old.picFileRef,
      picHash: old.picHash,
      picKey: picKey,
    );
    _feed.notify();
  }

  @override
  Future<DateTime?> nextDue(int targetId) async => _due[targetId];

  @override
  Future<void> setNextDue(int targetId, DateTime at) async =>
      _due[targetId] = at;

  @override
  Future<List<String>> pictureRefs(int targetId) async => {
    for (final r in _rows)
      if (r.targetId == targetId && r.picFileRef != null) r.picFileRef!,
  }.toList();

  @override
  Future<void> deleteForTarget(int targetId) async {
    _rows.removeWhere((r) => r.targetId == targetId);
    _due.remove(targetId);
    _feed.notify();
  }
}

/// An in-memory [ProfilePictureStore]. A saved picture's hash is a simple
/// function of its bytes, so equal bytes give equal hashes.
final class FakeProfilePictureStore implements ProfilePictureStore {
  /// The files by `file://` ref: their bytes.
  final Map<String, List<int>> files = {};

  /// Every `save` call, as `(username, takenAt)`.
  final List<(String, DateTime)> saves = [];

  /// Every ref passed to `delete`.
  final List<String> deleted = [];

  /// When set, the next `save` throws it.
  Exception? failWith;

  int _seq = 0;

  @override
  Future<StoredProfilePicture> save({
    required String username,
    required DateTime takenAt,
    required Stream<List<int>> bytes,
  }) async {
    saves.add((username, takenAt));
    final data = <int>[];
    await bytes.forEach(data.addAll);
    final error = failWith;
    if (error != null) {
      failWith = null;
      throw error;
    }
    final ref =
        'file:///fake/Storize/$username/.profile/'
        '${takenAt.millisecondsSinceEpoch}-${_seq++}.jpg';
    files[ref] = data;
    return StoredProfilePicture(fileRef: ref, hash: 'h${data.join(',')}');
  }

  @override
  Future<bool> delete(String fileRef) async {
    deleted.add(fileRef);
    return files.remove(fileRef) != null;
  }
}

/// A [SpareBudget] that answers [spare].
final class FakeSpareBudget implements SpareBudget {
  /// Creates the fake.
  FakeSpareBudget({this.spare = true});

  /// The answer.
  bool spare;

  @override
  Future<bool> hasSpare() async => spare;
}
