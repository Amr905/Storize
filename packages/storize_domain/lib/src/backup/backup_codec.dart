import 'dart:convert';

import 'package:storize_domain/src/backup/backup_document.dart';
import 'package:storize_domain/src/usecases/add_target.dart';
import 'package:storize_model/storize_model.dart';

/// Why a backup file was refused. Never carries file content.
enum BackupErrorKind {
  /// The text is not JSON, or not a JSON object.
  notJson,

  /// It is JSON but not a Storize backup.
  wrongFormat,

  /// `version` is missing or not a positive whole number.
  missingVersion,

  /// The file was made by a newer app.
  newerVersion,

  /// The file is bigger than [BackupCodec.maxBytes].
  tooLarge,

  /// More than [BackupCodec.maxTargets] accounts.
  tooManyTargets,
}

/// A backup file that cannot be read. The message has no file content.
final class BackupFormatException implements Exception {
  /// Creates the exception.
  const BackupFormatException(this.kind);

  /// What is wrong.
  final BackupErrorKind kind;

  @override
  String toString() => 'BackupFormatException(${kind.name})';
}

/// A decoded file and how many account entries were skipped as unusable.
final class BackupDecodeResult {
  /// Creates the result.
  const BackupDecodeResult(this.document, this.skipped);

  /// The usable part.
  final BackupDocument document;

  /// Entries skipped (bad username, category or options).
  final int skipped;
}

/// Reads and writes the backup JSON with strict checks (FR-86).
abstract final class BackupCodec {
  /// The largest file read, in bytes.
  static const int maxBytes = 2 * 1024 * 1024;

  /// The most account entries a file may hold.
  static const int maxTargets = 500;

  /// The JSON text of [doc], indented. Written only from allowlisted fields.
  static String encode(BackupDocument doc) =>
      const JsonEncoder.withIndent('  ').convert({
        'format': BackupDocument.format,
        'version': BackupDocument.currentVersion,
        'exportedAt': doc.exportedAt.toUtc().toIso8601String(),
        'appVersion': doc.appVersion,
        'targets': [for (final t in doc.targets) t.toJson()],
        'settings': doc.settings.toJson(),
      });

  /// The file name for a backup made at [at]: `storize-backup-YYYYMMDD.json`.
  static String fileName(DateTime at) {
    final d = at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return 'storize-backup-${d.year.toString().padLeft(4, '0')}'
        '${two(d.month)}${two(d.day)}.json';
  }

  /// Decodes [bytes]. Throws [BackupFormatException].
  static BackupDecodeResult decodeBytes(List<int> bytes) {
    if (bytes.length > maxBytes) {
      throw const BackupFormatException(BackupErrorKind.tooLarge);
    }
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      throw const BackupFormatException(BackupErrorKind.notJson);
    }
    return decode(text);
  }

  /// Decodes [text]. Throws [BackupFormatException]. Unknown keys are
  /// ignored; bad account entries are skipped and counted.
  static BackupDecodeResult decode(String text) {
    // A character takes at least one byte, so this check is cheap and exact
    // enough before the precise one.
    if (text.length > maxBytes || utf8.encode(text).length > maxBytes) {
      throw const BackupFormatException(BackupErrorKind.tooLarge);
    }
    final Object? root;
    try {
      root = jsonDecode(text);
    } on FormatException {
      throw const BackupFormatException(BackupErrorKind.notJson);
    }
    if (root is! Map<String, Object?>) {
      throw const BackupFormatException(BackupErrorKind.notJson);
    }
    if (root['format'] != BackupDocument.format) {
      throw const BackupFormatException(BackupErrorKind.wrongFormat);
    }
    final version = root['version'];
    if (version is! int || version < 1) {
      throw const BackupFormatException(BackupErrorKind.missingVersion);
    }
    if (version > BackupDocument.currentVersion) {
      throw const BackupFormatException(BackupErrorKind.newerVersion);
    }
    final rawTargets = root['targets'];
    final entries = rawTargets is List<Object?> ? rawTargets : <Object?>[];
    if (entries.length > maxTargets) {
      throw const BackupFormatException(BackupErrorKind.tooManyTargets);
    }
    final targets = <BackupTarget>[];
    var skipped = 0;
    for (final entry in entries) {
      final t = entry is Map<String, Object?> ? _target(entry) : null;
      if (t == null) {
        skipped++;
      } else {
        targets.add(t);
      }
    }
    final rawSettings = root['settings'];
    final exportedAt = root['exportedAt'];
    final appVersion = root['appVersion'];
    return BackupDecodeResult(
      BackupDocument(
        exportedAt:
            (exportedAt is String ? DateTime.tryParse(exportedAt) : null)
                ?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        appVersion: appVersion is String && appVersion.length <= 40
            ? appVersion
            : '',
        targets: targets,
        settings: BackupSettings.parse(
          rawSettings is Map<String, Object?> ? rawSettings : const {},
        ),
      ),
      skipped,
    );
  }

  /// The canonical username of [raw], or null when it is not a plain
  /// username (links, `@`, upper case tricks, `.`, `..`, `a/b`).
  static String? validUsername(Object? raw) {
    if (raw is! String || raw.length > 30) return null;
    final lower = raw.trim().toLowerCase();
    return AddTarget.normalizeUsername(lower) == lower ? lower : null;
  }

  static BackupTarget? _target(Map<String, Object?> m) {
    final username = validUsername(m['username']);
    final category = _enum(
      TargetCategory.values,
      (e) => e.dbValue,
      m['category'],
    );
    if (username == null || category == null) return null;
    final stories = _bool(m['trackStories']);
    final posts = _bool(m['trackPosts']);
    final reels = _bool(m['trackReels']);
    if (!(stories || posts || reels)) return null;
    final range =
        _enum(HistoryRange.values, (e) => e.dbValue, m['historyRange']) ??
        HistoryRange.none;
    final sinceRaw = m['historySince'];
    final since = sinceRaw is String ? DateTime.tryParse(sinceRaw) : null;
    final retention = m['retentionDays'];
    return BackupTarget(
      username: username,
      category: category,
      paused: m['paused'] == true,
      trackStories: stories,
      trackPosts: posts,
      trackReels: reels,
      highlights: m['highlights'] == true,
      historyRange: range == HistoryRange.since && since == null
          ? HistoryRange.none
          : range,
      historySince: range == HistoryRange.since ? since?.toUtc() : null,
      cadence:
          _enum(CheckCadence.values, (e) => e.dbValue, m['cadence']) ??
          CheckCadence.auto,
      retentionDays: retention is int && retention > 0 && retention <= 36500
          ? retention
          : null,
    );
  }

  static bool _bool(Object? v) => v is! bool || v;

  static T? _enum<T>(List<T> values, String Function(T) db, Object? raw) {
    for (final v in values) {
      if (db(v) == raw) return v;
    }
    return null;
  }
}
