import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:storize_platform_android/storize_platform_android.dart';

/// The phone's file helpers for backups: share sheet, save to a folder such
/// as Downloads, and the system file picker.
///
/// A port so the screens and tests do not depend on a plugin. Implementations
/// never log file content or names the user picked.
abstract interface class BackupFileGateway {
  /// Opens the share sheet with a JSON file named [name].
  Future<void> share(String name, Uint8List bytes);

  /// Lets the user save the file (for example to Downloads). Returns false
  /// when the user cancelled.
  Future<bool> save(String name, Uint8List bytes);

  /// Lets the user pick a backup file. Returns null when cancelled. Throws
  /// [BackupFileException] when the file cannot be read.
  Future<Uint8List?> pick();
}

/// A file helper failed or is missing.
final class BackupFileException implements Exception {
  /// Creates the exception. [unavailable] means no helper in this build.
  const BackupFileException({this.unavailable = false});

  /// Whether this build has no file helper.
  final bool unavailable;

  @override
  String toString() => 'BackupFileException(unavailable: $unavailable)';
}

/// [BackupFileGateway] over the native plugin: the Storage Access Framework
/// for save and pick, the share sheet for share. Native errors become
/// [BackupFileException] with no message, so no file detail can leak.
final class PlatformBackupFileGateway implements BackupFileGateway {
  /// Creates the gateway over the native plugin.
  PlatformBackupFileGateway(this._plugin);

  final StorizePlatformAndroid _plugin;

  Future<T> _guard<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on StorizePlatformException catch (e) {
      throw BackupFileException(
        unavailable: e.kind == StorizePlatformErrorKind.unavailable,
      );
    }
  }

  @override
  Future<void> share(String name, Uint8List bytes) =>
      _guard(() => _plugin.shareBackup(name, bytes));

  @override
  Future<bool> save(String name, Uint8List bytes) =>
      _guard(() => _plugin.saveBackup(name, bytes));

  @override
  Future<Uint8List?> pick() => _guard(_plugin.pickBackup);
}

/// The default gateway: no helper is wired, so every call says so. The
/// composition replaces it once a share and picker implementation exists.
final class UnavailableBackupFileGateway implements BackupFileGateway {
  /// Creates the gateway.
  const UnavailableBackupFileGateway();

  @override
  Future<void> share(String name, Uint8List bytes) =>
      Future.error(const BackupFileException(unavailable: true));

  @override
  Future<bool> save(String name, Uint8List bytes) =>
      Future.error(const BackupFileException(unavailable: true));

  @override
  Future<Uint8List?> pick() =>
      Future.error(const BackupFileException(unavailable: true));
}

/// [BackupFileGateway] of the app.
final backupFileGatewayProvider = Provider<BackupFileGateway>(
  (ref) => const UnavailableBackupFileGateway(),
);
