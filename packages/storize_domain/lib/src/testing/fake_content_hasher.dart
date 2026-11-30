import 'package:storize_domain/src/ports/content_hasher.dart';

/// An in-memory [ContentHasher]. Tests set the hash of each reference or path;
/// a reference with no entry counts as missing.
final class FakeContentHasher implements ContentHasher {
  /// Hash by saved-file reference. Remove an entry to make the file missing.
  final Map<String, String> byReference = {};

  /// Hash by local path.
  final Map<String, String> byPath = {};

  /// Called with the reference before each [hashReference] answer.
  void Function(String contentUri)? onReference;

  /// How many times [hashReference] ran.
  int referenceCalls = 0;

  /// How many times [hashPath] ran.
  int pathCalls = 0;

  /// Makes [hashPath] throw when true.
  bool failPath = false;

  @override
  Future<String> hashPath(String path) async {
    pathCalls++;
    if (failPath) throw StateError('unreadable');
    return byPath[path] ?? 'path-hash-of-$path';
  }

  @override
  Future<String?> hashReference(String contentUri) async {
    referenceCalls++;
    onReference?.call(contentUri);
    return byReference[contentUri];
  }
}
