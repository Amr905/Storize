import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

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
