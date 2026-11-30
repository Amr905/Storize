import 'package:flutter/services.dart';
import 'package:storize_platform_android/src/models.dart';
import 'package:storize_platform_android/src/storize_platform_exception.dart';

/// Name of the media channel (gallery operations).
const String storizeMediaChannelName = 'storize/media';

/// Name of the system channel (battery, OEM screens, stop reasons).
const String storizeSystemChannelName = 'storize/system';

/// The gallery channel.
const MethodChannel storizeMediaChannel = MethodChannel(
  storizeMediaChannelName,
);

/// The system channel.
const MethodChannel storizeSystemChannel = MethodChannel(
  storizeSystemChannelName,
);

/// Name of the backup channel (save, pick and share the backup file, FR-86).
const String storizeBackupChannelName = 'storize/backup';

/// The backup channel.
const MethodChannel storizeBackupChannel = MethodChannel(
  storizeBackupChannelName,
);

/// The largest backup file the plugin saves, shares or reads, in bytes.
const int storizeBackupMaxBytes = 2 * 1024 * 1024;

/// Thin typed wrapper over the two native channels (ADR-11).
///
/// It has no domain dependencies: `GalleryStore` adapts it in T-010. Every
/// native failure surfaces as a [StorizePlatformException].
class StorizePlatformAndroid {
  StorizePlatformAndroid({
    MethodChannel? media,
    MethodChannel? system,
    MethodChannel? backup,
  }) : _media = media ?? storizeMediaChannel,
       _system = system ?? storizeSystemChannel,
       _backup = backup ?? storizeBackupChannel;

  final MethodChannel _media;
  final MethodChannel _system;
  final MethodChannel _backup;

  /// Lets the user save [bytes] as a JSON file (Storage Access Framework,
  /// suggested folder Downloads). Returns false when the user cancelled.
  /// Files over [storizeBackupMaxBytes] are refused with `INVALID_ARGUMENT`.
  /// Errors carry no file content.
  Future<bool> saveBackup(String name, Uint8List bytes) async {
    _requireBackupSize(bytes);
    return _requireBool(
      'saveBackup',
      await _call<Object?>(_backup, 'saveBackup', {
        'name': name,
        'bytes': bytes,
      }),
    );
  }

  /// Lets the user pick a backup file and returns its bytes, or null when
  /// cancelled. A file over [storizeBackupMaxBytes] is refused with
  /// `INVALID_ARGUMENT` before it is read fully.
  Future<Uint8List?> pickBackup() async {
    final raw = await _call<Object?>(_backup, 'pickBackup');
    if (raw == null) return null;
    return raw is Uint8List ? raw : throw _bad('pickBackup', raw);
  }

  /// Opens the share sheet with [bytes] as a JSON file named [name].
  Future<void> shareBackup(String name, Uint8List bytes) async {
    _requireBackupSize(bytes);
    _requireBool(
      'shareBackup',
      await _call<Object?>(_backup, 'shareBackup', {
        'name': name,
        'bytes': bytes,
      }),
    );
  }

  void _requireBackupSize(Uint8List bytes) {
    if (bytes.length > storizeBackupMaxBytes) {
      throw const StorizePlatformException(
        'INVALID_ARGUMENT',
        'File is too large',
      );
    }
  }

  /// Copies [sourcePath] into `Pictures/Storize/<relativeDir>/<displayName>`.
  Future<InsertedMedia> insert({
    required String sourcePath,
    required String relativeDir,
    required String displayName,
    required String mime,
  }) async {
    final map = await _call<Map<Object?, Object?>>(_media, 'insert', {
      'sourcePath': sourcePath,
      'relativeDir': relativeDir,
      'displayName': displayName,
      'mime': mime,
    });
    final uri = map?['uri'];
    final size = map?['size'];
    final relativePath = map?['relativePath'];
    final finalName = map?['displayName'];
    if (uri is! String || size is! int) {
      throw _bad('insert', map);
    }
    return InsertedMedia(
      uri: uri,
      size: size,
      displayName: finalName is String ? finalName : displayName,
      relativePath: relativePath is String ? relativePath : null,
    );
  }

  /// Deletes the file. False if it was already gone. No system prompt for
  /// files the app owns. A file outside `Storize/` is refused with
  /// `PERMISSION_DENIED`.
  Future<bool> delete(String uri) async => _requireBool(
    'delete',
    await _call<Object?>(_media, 'delete', {'uri': uri}),
  );

  /// Whether the file is still there (false for files outside `Storize/`).
  Future<bool> exists(String uri) async => _requireBool(
    'exists',
    await _call<Object?>(_media, 'exists', {'uri': uri}),
  );

  /// Size in bytes, or null if the file is missing.
  Future<int?> size(String uri) async {
    final value = await _call<Object?>(_media, 'size', {'uri': uri});
    if (value == null) return null;
    if (value is int) return value;
    throw _bad('size', value);
  }

  /// The default cap of [readBytes]: 30 MB.
  static const int defaultReadCap = 30 * 1024 * 1024;

  /// The bytes of a file this app saved (a `content://media/` URI), for the
  /// full-size viewer. Null when the file is missing, not owned by the app, or
  /// bigger than [maxBytes] (default [defaultReadCap]). Errors carry no path.
  Future<Uint8List?> readBytes(
    String contentUri, {
    int maxBytes = defaultReadCap,
  }) async {
    if (maxBytes <= 0) throw ArgumentError.value(maxBytes, 'maxBytes');
    final value = await _call<Object?>(_media, 'readBytes', {
      'uri': contentUri,
      'maxBytes': maxBytes,
    });
    if (value == null) return null;
    if (value is Uint8List) return value;
    throw _bad('readBytes', value);
  }

  /// Streams the file this app saved at [uri] (a `content://media/` URI) into
  /// [destPath], a file inside this app's private pictures folder
  /// (`getExternalFilesDir(Pictures)/Storize/...`, FR-79). Returns the bytes
  /// written and their SHA-256. The native side removes a partial file on
  /// failure. A missing source is a `sourceNotFound` error.
  Future<ExportedFile> exportToFile({
    required String uri,
    required String destPath,
  }) async {
    final map = await _call<Map<Object?, Object?>>(_media, 'exportToFile', {
      'uri': uri,
      'destPath': destPath,
    });
    final size = map?['size'];
    final sha = map?['sha256'];
    if (size is! int || sha is! String) throw _bad('exportToFile', map);
    return ExportedFile(size: size, sha256: sha);
  }

  /// Finds a finished file this app saved under `Storize/<relativeDir>/` with
  /// exactly [displayName], or null. Only files the app owns are returned.
  /// Used to adopt a file saved just before a kill (NFR-7).
  Future<InsertedMedia?> findByName({
    required String relativeDir,
    required String displayName,
  }) async {
    final map = await _call<Map<Object?, Object?>>(_media, 'findByName', {
      'relativeDir': relativeDir,
      'displayName': displayName,
    });
    if (map == null) return null;
    final uri = map['uri'];
    final size = map['size'];
    final relativePath = map['relativePath'];
    final name = map['displayName'];
    if (uri is! String || size is! int) throw _bad('findByName', map);
    return InsertedMedia(
      uri: uri,
      size: size,
      displayName: name is String ? name : displayName,
      relativePath: relativePath is String ? relativePath : null,
    );
  }

  /// Opens the system share sheet for [uris] (one `ACTION_SEND`, several
  /// `ACTION_SEND_MULTIPLE`) with a temporary read grant. [mimes] has one entry
  /// per URI: `image/*`, `video/*` or a specific saved type.
  ///
  /// `content://media/` items pass as they are; `file://` paths must be inside
  /// the app's private `Pictures/Storize/` folder and are handed over through
  /// the app's FileProvider. Anything else is refused with `INVALID_ARGUMENT`
  /// or `PERMISSION_DENIED`, a missing file is `SOURCE_NOT_FOUND`, and no app
  /// that can handle it is `UNAVAILABLE`. Errors carry no path.
  Future<void> shareFiles({
    required List<String> uris,
    required List<String> mimes,
  }) async {
    if (uris.isEmpty || uris.length != mimes.length) {
      throw ArgumentError('uris and mimes must be equal-length and not empty');
    }
    for (final uri in uris) {
      if (!_isShareable(uri)) {
        throw const StorizePlatformException(
          'PERMISSION_DENIED',
          'Uri is outside the Storize folders',
        );
      }
    }
    _requireBool(
      'shareFiles',
      await _call<Object?>(_media, 'shareFiles', {
        'uris': List<String>.of(uris),
        'mimes': List<String>.of(mimes),
      }),
    );
  }

  static bool _isShareable(String uri) {
    if (uri.startsWith('content://media/')) return true;
    if (!uri.startsWith('file:///')) return false;
    final Uri parsed;
    try {
      parsed = Uri.parse(uri);
    } on FormatException {
      return false;
    }
    final segments = parsed.pathSegments;
    if (segments.contains('..') || segments.contains('.')) return false;
    for (var i = 0; i + 2 < segments.length; i++) {
      if (segments[i] == 'Pictures' && segments[i + 1] == 'Storize') {
        return true;
      }
    }
    return false;
  }

  /// Free and total bytes of the primary shared storage (the gallery volume).
  Future<StorageStats> storageStats() async {
    final raw = await _call<Object?>(_media, 'storageStats');
    if (raw is! Map) throw _bad('storageStats', raw);
    final free = raw['freeBytes'];
    final total = raw['totalBytes'];
    if (free is! int || total is! int || free < 0 || total <= 0) {
      throw _bad('storageStats', raw);
    }
    return StorageStats(freeBytes: free, totalBytes: total);
  }

  /// A WEBP frame of a video, scaled so the longer side is at most [maxSize].
  /// Pass exactly one of [uri] or [path].
  Future<Uint8List> videoThumbnail({
    String? uri,
    String? path,
    int maxSize = 512,
  }) async {
    if ((uri == null) == (path == null)) {
      throw ArgumentError('Pass exactly one of uri or path');
    }
    final bytes = await _call<Uint8List>(_media, 'videoThumbnail', {
      'uri': ?uri,
      'path': ?path,
      'maxSize': maxSize,
    });
    if (bytes == null) throw _bad('videoThumbnail', bytes);
    return bytes;
  }

  /// A WEBP thumbnail of a photo, decoded with sub-sampling and scaled so the
  /// longer side is at most [maxSize]. Pass exactly one of [uri] or [path].
  Future<Uint8List> imageThumbnail({
    String? uri,
    String? path,
    int maxSize = 360,
  }) async {
    if ((uri == null) == (path == null)) {
      throw ArgumentError('Pass exactly one of uri or path');
    }
    final bytes = await _call<Uint8List>(_media, 'imageThumbnail', {
      'uri': ?uri,
      'path': ?path,
      'maxSize': maxSize,
    });
    if (bytes == null) throw _bad('imageThumbnail', bytes);
    return bytes;
  }

  /// Whether the app is exempt from battery optimization.
  Future<bool> isIgnoringBatteryOptimizations() async => _requireBool(
    'isIgnoringBatteryOptimizations',
    await _call<bool>(_system, 'isIgnoringBatteryOptimizations'),
  );

  /// Opens the best battery screen: the exemption request, then the OEM
  /// screen, then app details. [oem] defaults to this device's manufacturer.
  Future<BatterySettingsOutcome> openBatterySettings({String? oem}) async {
    final raw = await _call<String>(_system, 'openBatterySettings', {
      'oem': ?oem,
    });
    return BatterySettingsOutcome.parse(raw);
  }

  /// Normalised manufacturer: `samsung`, `xiaomi`, `oppo` (also Realme),
  /// `vivo`, `huawei` or `other`.
  Future<String> manufacturer() async {
    final value = await _call<String>(_system, 'manufacturer');
    if (value == null) throw _bad('manufacturer', value);
    return value;
  }

  /// Recent reasons the app's process was stopped (Android 11+, empty below).
  Future<List<StopReason>> lastStopReasons({int limit = 10}) async {
    final list = await _call<List<Object?>>(_system, 'lastStopReasons', {
      'limit': limit,
    });
    if (list == null) throw _bad('lastStopReasons', list);
    return [
      for (final item in list)
        if (item is Map &&
            item['workName'] is String &&
            item['reason'] is String)
          StopReason(
            workName: item['workName']! as String,
            reason: item['reason']! as String,
            timestampMs: item['timestampMs'] is int
                ? item['timestampMs']! as int
                : null,
          )
        else
          throw _bad('lastStopReasons', item),
    ];
  }

  /// The Android API level of this device (26 = Android 8).
  Future<int> sdkInt() async {
    final value = await _call<Object?>(_system, 'sdkInt');
    if (value is! int || value <= 0) throw _bad('sdkInt', value);
    return value;
  }

  /// Whether the runtime permission [name] is granted, without prompting.
  /// Only `POST_NOTIFICATIONS` and `WRITE_EXTERNAL_STORAGE` are accepted.
  /// A permission that does not apply to this Android version counts as
  /// granted.
  Future<bool> checkPermission(String name) async => _requireBool(
    'checkPermission',
    await _call<Object?>(_system, 'checkPermission', {'name': name}),
  );

  /// Shows the system prompt for [name] (`POST_NOTIFICATIONS` on Android 13+,
  /// `WRITE_EXTERNAL_STORAGE` on Android 8-9; granted at once elsewhere). With
  /// no activity on screen the answer is [PermissionStatus.denied].
  Future<PermissionStatus> requestPermission(String name) async {
    final raw = await _call<Object?>(_system, 'requestPermission', {
      'name': name,
    });
    return switch (raw) {
      'granted' => PermissionStatus.granted,
      'denied' => PermissionStatus.denied,
      'permanentlyDenied' => PermissionStatus.permanentlyDenied,
      _ => throw _bad('requestPermission', raw),
    };
  }

  /// Opens this app's system settings page. Returns false if it could not be
  /// opened.
  Future<bool> openAppSettings() async => _requireBool(
    'openAppSettings',
    await _call<Object?>(_system, 'openAppSettings'),
  );

  Future<T?> _call<T>(
    MethodChannel channel,
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      throw StorizePlatformException.fromPlatform(e);
    } on MissingPluginException catch (e) {
      throw StorizePlatformException(
        StorizePlatformErrorKind.unavailable.code,
        e.message,
      );
    }
  }

  bool _requireBool(String method, Object? value) =>
      value is bool ? value : throw _bad(method, value);

  StorizePlatformException _bad(String method, Object? value) =>
      StorizePlatformException(
        StorizePlatformErrorKind.badResponse.code,
        'Unexpected $method result type: ${value.runtimeType}',
      );
}
