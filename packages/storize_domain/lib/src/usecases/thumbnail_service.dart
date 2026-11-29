// StateError is what the repo contract throws for a row deleted meanwhile.
// A thumbnail failure of any kind, even a decoder Error, must never stop the
// caller, so this file catches `Object`.
// ignore_for_file: avoid_catching_errors, prefer_initializing_formals

import 'package:storize_domain/src/entities/content_filter.dart';
import 'package:storize_domain/src/entities/media_file.dart';
import 'package:storize_domain/src/ports/content_platform.dart';
import 'package:storize_domain/src/ports/diagnostic_log.dart';
import 'package:storize_domain/src/ports/gallery_store.dart';
import 'package:storize_domain/src/ports/media_cache.dart';
import 'package:storize_domain/src/ports/thumbnail_maker.dart';
import 'package:storize_domain/src/repos/content_repo.dart';
import 'package:storize_model/storize_model.dart';

/// Makes and stores the thumbnails of saved media files (T-062).
///
/// A thumbnail failure is never an error for the caller: every method catches
/// it, logs only its type, and returns "nothing made". Logs carry no URL, path
/// or file name.
final class ThumbnailService {
  /// Creates the service. [platform] is only needed to fetch a thumbnail URL.
  ThumbnailService({
    required ThumbnailMaker maker,
    required MediaCache cache,
    required ContentRepo content,
    required GalleryStore gallery,
    ContentPlatform? platform,
    DiagnosticLog? log,
    this.maxRemoteBytes = 2 * 1024 * 1024,
  }) : _maker = maker,
       _cache = cache,
       _content = content,
       _gallery = gallery,
       _platform = platform,
       _log = log;

  /// A thumbnail download bigger than this is dropped (a thumbnail is small).
  final int maxRemoteBytes;

  final ThumbnailMaker _maker;
  final MediaCache _cache;
  final ContentRepo _content;
  final GalleryStore _gallery;
  final ContentPlatform? _platform;
  final DiagnosticLog? _log;

  /// Rows that failed in this process; the backfill does not retry them until
  /// the next start, so a broken file cannot block the others.
  final Set<int> _giveUp = {};

  /// Makes the thumbnail of the saved [file] and records it on the row.
  ///
  /// Order: the signed [thumbnailUrl] over the plain CDN GET (no cookies, not
  /// an Instagram API call), then the saved file itself. Returns true when
  /// `thumbPath` was stored. Never throws an `Exception`.
  Future<bool> attach(MediaFile file, {String? thumbnailUrl}) async {
    final uri = file.contentUri;
    if (uri == null) return false;
    try {
      final bytes = await _make(file, uri, thumbnailUrl);
      if (bytes == null || bytes.isEmpty) {
        _warn('none');
        return false;
      }
      final path = await _cache.writeThumbnail(file.id, bytes);
      try {
        await _content.updateMediaFile(file.copyWith(thumbPath: path));
      } on StateError {
        await _cache.deleteThumbnail(file.id); // The row was deleted meanwhile.
        return false;
      }
      return true;
    } on Object catch (e) {
      _warn(e.runtimeType.toString());
      return false;
    }
  }

  Future<List<int>?> _make(MediaFile file, String uri, String? url) async {
    if (url != null && url.isNotEmpty) {
      final fetched = await _fetch(url);
      if (fetched != null) {
        final made = await _safe(() => _maker.fromImageBytes(fetched));
        if (made != null && made.isNotEmpty) return made;
      }
    }
    return _safe(() => _maker.fromSavedFile(uri, type: file.mediaType));
  }

  Future<List<int>?> _safe(Future<List<int>?> Function() run) async {
    try {
      return await run();
    } on Object catch (e) {
      _warn(e.runtimeType.toString());
      return null;
    }
  }

  Future<List<int>?> _fetch(String url) async {
    final platform = _platform;
    if (platform == null) return null;
    try {
      final out = <int>[];
      await for (final chunk in platform.openMedia(url)) {
        out.addAll(chunk);
        if (out.length > maxRemoteBytes) return null; // Cancels the stream.
      }
      return out;
    } on Object catch (e) {
      _warn('fetch_${e.runtimeType}');
      return null;
    }
  }

  /// Makes thumbnails for DONE rows without one, oldest first, from the saved
  /// file. At most [limit] thumbnails are made per call, and at most
  /// [maxTries] rows are tried. Rows whose file is missing are skipped.
  /// Returns how many thumbnails were made. Never throws an `Exception`.
  Future<int> backfill({int limit = 30, int maxTries = 90}) async {
    final List<MediaFile> todo;
    try {
      final all = await _content.watchLibrary(ContentFilter()).first;
      todo = [
        for (final c in all)
          for (final m in c.media)
            if (m.status == MediaFileStatus.done &&
                m.contentUri != null &&
                m.thumbPath == null &&
                !_giveUp.contains(m.id))
              m,
      ]..sort(_oldestFirst);
    } on Object catch (e) {
      _warn('backfill_read_${e.runtimeType}');
      return 0;
    }
    var made = 0;
    var tries = 0;
    for (final file in todo) {
      if (made >= limit || tries >= maxTries) break;
      tries++;
      final uri = file.contentUri!;
      bool present;
      try {
        present = await _gallery.exists(uri);
      } on Object {
        present = false;
      }
      if (!present) {
        _giveUp.add(file.id);
        continue;
      }
      if (await attach(file)) {
        made++;
      } else {
        _giveUp.add(file.id);
      }
    }
    return made;
  }

  static int _oldestFirst(MediaFile a, MediaFile b) {
    final byTime = (a.downloadedAt ?? DateTime.fromMillisecondsSinceEpoch(0))
        .compareTo(b.downloadedAt ?? DateTime.fromMillisecondsSinceEpoch(0));
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }

  void _warn(String code) =>
      _log?.log(LogLevel.warn, 'thumb', 'thumbnail_failed code=$code');
}
