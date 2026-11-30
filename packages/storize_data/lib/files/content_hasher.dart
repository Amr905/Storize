// The channel cast throws a TypeError on a malformed answer.
// ignore_for_file: avoid_catching_errors
import 'dart:io';

import 'package:storize_data/files/private_files.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_platform_android/storize_platform_android.dart';

/// [ContentHasher] over private files and the native plugin (FR-85).
///
/// Every read streams: [hashPath] and private files go through
/// [PrivateFiles.sha256Of] (`openRead`), and a gallery `content://` file is
/// exported natively into a scratch file in the private folder, which also
/// reports the SHA-256 of what it wrote. Nothing loads a whole file into
/// memory, and no error text with a path or URI leaves this class.
final class PluginContentHasher implements ContentHasher {
  /// Creates the hasher.
  PluginContentHasher(this._plugin, this._private);

  final StorizePlatformAndroid _plugin;
  final PrivateFiles _private;

  @override
  Future<String> hashPath(String path) => PrivateFiles.sha256Of(File(path));

  @override
  Future<String?> hashReference(String contentUri) async {
    try {
      if (storageTargetOf(contentUri) == StorageTarget.private) {
        final path = await _private.pathOf(contentUri);
        if (path == null) return null;
        final file = File(path);
        if (!file.existsSync()) return null;
        return await PrivateFiles.sha256Of(file);
      }
      return await _private.withScratchFile((scratch) async {
        final out = await _plugin.exportToFile(
          uri: contentUri,
          destPath: scratch.path,
        );
        return out.sha256;
      });
    } on StorizePlatformException {
      return null;
    } on GalleryStoreException {
      return null;
    } on FileSystemException {
      return null;
    } on TypeError {
      return null;
    }
  }
}
