/// Hashes saved media files for the duplicate finder (FR-85).
///
/// The implementation lives in the data/app layer: it reads private files and
/// gallery `content://` references through the existing file helpers. Hashes
/// are SHA-256 as lower-case hex. Implementations stream the bytes; they never
/// load a whole file into memory.
abstract interface class ContentHasher {
  /// The hash of the local file at [path] (for example the finished `.part`
  /// file of a download). Throws when the file cannot be read.
  Future<String> hashPath(String path);

  /// The hash of the saved file behind [contentUri] (a gallery `content://`
  /// URI or a private `file://` reference), or null when the file is missing
  /// or cannot be read. Never throws for a missing file.
  Future<String?> hashReference(String contentUri);
}
