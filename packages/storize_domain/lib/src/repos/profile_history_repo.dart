import 'package:storize_domain/src/entities/profile_snapshot.dart';

/// The saved profile versions of each target (FR-84) and when each target's
/// profile is next due for a look.
abstract interface class ProfileHistoryRepo {
  /// The newest version of [targetId], or null when none was saved.
  Future<ProfileSnapshot?> latest(int targetId);

  /// Every version of [targetId], newest first, live.
  Stream<List<ProfileSnapshot>> watch(int targetId);

  /// Every version of [targetId], newest first.
  Future<List<ProfileSnapshot>> list(int targetId);

  /// Stores [snapshot] and returns it with its id.
  Future<ProfileSnapshot> insert(ProfileSnapshot snapshot);

  /// Sets the picture identity of the stored version [id].
  Future<void> setPicKey(int id, String? picKey);

  /// When [targetId] may be looked at again, or null (due now).
  Future<DateTime?> nextDue(int targetId);

  /// Sets when [targetId] may be looked at again.
  Future<void> setNextDue(int targetId, DateTime at);

  /// The distinct picture files of [targetId], for deleting them.
  Future<List<String>> pictureRefs(int targetId);

  /// Deletes every version and the due time of [targetId].
  Future<void> deleteForTarget(int targetId);
}
