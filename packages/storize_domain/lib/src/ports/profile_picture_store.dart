import 'package:meta/meta.dart';

/// A picture kept in Storize's private storage.
@immutable
final class StoredProfilePicture {
  /// Creates the result.
  const StoredProfilePicture({required this.fileRef, required this.hash});

  /// The `file://` URI of the picture.
  final String fileRef;

  /// The sha256 of the file, lower-case hex.
  final String hash;
}

/// Where profile pictures are kept (FR-84): Storize's private storage
/// (`Storize/<username>/.profile/<time>.jpg`), never the gallery.
abstract interface class ProfilePictureStore {
  /// Writes [bytes] as a new picture of [username] taken at [takenAt] and
  /// returns where it is and its hash. Throws when the write fails; nothing
  /// is left behind.
  Future<StoredProfilePicture> save({
    required String username,
    required DateTime takenAt,
    required Stream<List<int>> bytes,
  });

  /// Deletes the picture at [fileRef]. False when it was already gone.
  Future<bool> delete(String fileRef);
}
