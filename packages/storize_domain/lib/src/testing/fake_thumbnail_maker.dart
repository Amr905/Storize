import 'package:storize_domain/src/ports/thumbnail_maker.dart';
import 'package:storize_model/storize_model.dart';

/// An in-memory [ThumbnailMaker]. The "thumbnail" of a source is its bytes
/// prefixed with `thumb:`, so tests can tell where it came from.
final class FakeThumbnailMaker implements ThumbnailMaker {
  /// Prefix of every fake thumbnail made from bytes.
  static const String bytesPrefix = 'thumb:bytes:';

  /// Prefix of every fake thumbnail made from a saved file.
  static const String filePrefix = 'thumb:file:';

  /// When true, every method returns null.
  bool failAll = false;

  /// When true, every method throws a [StateError] (a crashing decoder).
  bool throwAll = false;

  /// The URIs [fromSavedFile] was asked about, in order.
  final List<String> savedFileCalls = [];

  /// How many times [fromImageBytes] was called.
  int bytesCalls = 0;

  @override
  Future<List<int>?> fromImageBytes(
    List<int> encoded, {
    int maxSize = ThumbnailMaker.defaultMaxSize,
  }) async {
    bytesCalls++;
    if (throwAll) throw StateError('decoder crashed');
    if (failAll || encoded.isEmpty) return null;
    return [...bytesPrefix.codeUnits, ...encoded];
  }

  @override
  Future<List<int>?> fromSavedFile(
    String contentUri, {
    required MediaType type,
    int maxSize = ThumbnailMaker.defaultMaxSize,
  }) async {
    savedFileCalls.add(contentUri);
    if (throwAll) throw StateError('decoder crashed');
    if (failAll) return null;
    return [...filePrefix.codeUnits, ...type.name.codeUnits];
  }
}
