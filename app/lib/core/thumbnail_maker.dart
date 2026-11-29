// ignore_for_file: prefer_initializing_formals, the fields are private.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

/// The bytes of a saved file, or null when it is missing or too big.
typedef SavedBytesReader = Future<Uint8List?> Function(String contentUri);

/// A frame of a saved video, scaled to [maxSize], or null.
typedef VideoFrameReader = Future<Uint8List?> Function(
  String contentUri,
  int maxSize,
);

/// Makes thumbnails with the Flutter engine (T-062).
///
/// Photos are decoded straight at the thumbnail size through
/// `ImageDescriptor.instantiateCodec` (no full-size bitmap) and encoded as
/// PNG, the only encoder `dart:ui` has. Videos use the native frame grabber
/// (WEBP). It works in a background isolate that has a Flutter engine. Every
/// failure gives null; nothing here logs a path or URL.
final class FlutterThumbnailMaker implements ThumbnailMaker {
  /// Creates the maker over the two readers of the Android plugin.
  FlutterThumbnailMaker({
    required SavedBytesReader readBytes,
    required VideoFrameReader videoFrame,
  }) : _readBytes = readBytes,
       _videoFrame = videoFrame;

  final SavedBytesReader _readBytes;
  final VideoFrameReader _videoFrame;

  @override
  Future<List<int>?> fromImageBytes(
    List<int> encoded, {
    int maxSize = ThumbnailMaker.defaultMaxSize,
  }) async {
    if (encoded.isEmpty || maxSize <= 0) return null;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(
        encoded is Uint8List ? encoded : Uint8List.fromList(encoded),
      );
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final w = descriptor.width;
      final h = descriptor.height;
      if (w <= 0 || h <= 0) return null;
      final longest = math.max(w, h);
      final scale = longest > maxSize ? maxSize / longest : 1.0;
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (w * scale).round()),
        targetHeight: math.max(1, (h * scale).round()),
      );
      image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } on Object {
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  @override
  Future<List<int>?> fromSavedFile(
    String contentUri, {
    required MediaType type,
    int maxSize = ThumbnailMaker.defaultMaxSize,
  }) async {
    try {
      if (type == MediaType.video) {
        return await _videoFrame(contentUri, maxSize);
      }
      final bytes = await _readBytes(contentUri);
      if (bytes == null) return null;
      return await fromImageBytes(bytes, maxSize: maxSize);
    } on Object {
      return null;
    }
  }
}
