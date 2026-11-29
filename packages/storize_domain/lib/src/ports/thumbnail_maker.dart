import 'package:storize_model/storize_model.dart';

/// Makes small preview images (thumbnails) for the library grid.
///
/// The production implementation lives in the app (it needs the Flutter
/// engine and the Android plugin); the domain only sees this port. Every
/// method returns null when no thumbnail can be made. It never throws for a
/// bad or missing input, and its errors carry no path or URL.
abstract interface class ThumbnailMaker {
  /// The longest side of a thumbnail, in pixels.
  static const int defaultMaxSize = 360;

  /// Downscales the encoded image [encoded] so its longest side is at most
  /// [maxSize]. Null when the bytes are not a decodable image.
  Future<List<int>?> fromImageBytes(
    List<int> encoded, {
    int maxSize = defaultMaxSize,
  });

  /// A thumbnail of the file Storize saved at [contentUri] (a gallery URI or a
  /// private `file://` URI): a decoded image for a photo, a video frame for a
  /// video. Null when the file is missing or unreadable.
  Future<List<int>?> fromSavedFile(
    String contentUri, {
    required MediaType type,
    int maxSize = defaultMaxSize,
  });
}
