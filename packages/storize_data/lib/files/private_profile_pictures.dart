import 'dart:io';

import 'package:cryptography/dart.dart';
import 'package:storize_data/files/private_files.dart';
import 'package:storize_domain/storize_domain.dart';

/// [ProfilePictureStore] on Storize's private storage (FR-84, T-058
/// helpers): `Storize/<username>/.profile/<time>.jpg` under the app-specific
/// `Pictures` folder. The gallery never sees these files.
///
/// The write goes to a hidden temporary file that is verified (size and
/// sha256, computed while the bytes arrive) and renamed into place by
/// [PrivateFiles.writeNew], so a failed or cut download leaves nothing. A
/// delete first checks the address is inside the Storize folder.
final class PrivateProfilePictures implements ProfilePictureStore {
  /// Creates the store over [_files].
  PrivateProfilePictures(this._files);

  final PrivateFiles _files;

  /// The folder under each username's folder.
  static const String folder = '.profile';

  @override
  Future<StoredProfilePicture> save({
    required String username,
    required DateTime takenAt,
    required Stream<List<int>> bytes,
  }) async {
    final sink = const DartSha256().newHashSink();
    final file = await _files.writeNew(
      relativeDir: '$username/$folder',
      displayName: '${takenAt.toUtc().millisecondsSinceEpoch}.jpg',
      fill: (tmp) async {
        final out = tmp.openWrite();
        var size = 0;
        try {
          await for (final chunk in bytes) {
            sink.add(chunk);
            out.add(chunk);
            size += chunk.length;
          }
        } finally {
          await out.close();
        }
        if (size == 0) throw const GalleryWriteFailed('EMPTY_DOWNLOAD');
        sink.close();
        return CopyCheck(
          size: size,
          sha256: PrivateFiles.hex((await sink.hash()).bytes),
        );
      },
    );
    final path = await _files.pathOf(file.uri);
    if (path == null) throw const GalleryWriteFailed('VERIFY_FAILED');
    return StoredProfilePicture(
      fileRef: file.uri,
      hash: await PrivateFiles.sha256Of(File(path)),
    );
  }

  @override
  Future<bool> delete(String fileRef) => _files.delete(fileRef);
}
