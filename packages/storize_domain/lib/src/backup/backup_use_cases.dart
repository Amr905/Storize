import 'package:meta/meta.dart';
import 'package:storize_domain/src/backup/backup_codec.dart';
import 'package:storize_domain/src/backup/backup_document.dart';
import 'package:storize_domain/src/entities/target.dart';
import 'package:storize_domain/src/exceptions.dart';
import 'package:storize_domain/src/ports/clock.dart';
import 'package:storize_domain/src/ports/diagnostic_log.dart';
import 'package:storize_domain/src/ports/scheduler.dart';
import 'package:storize_domain/src/repos/settings_repo.dart';
import 'package:storize_domain/src/repos/storage_repo.dart';
import 'package:storize_domain/src/repos/target_repo.dart';
import 'package:storize_domain/src/usecases/add_target.dart';
import 'package:storize_model/storize_model.dart';

/// Builds a [BackupDocument] from the stored accounts and settings (FR-86).
///
/// Reads only: targets, per-account keep-days and the allowlisted settings.
/// It never touches the login, the session vault, the app lock or content.
final class ExportBackup {
  /// Creates the use case. `appVersion` goes into the file header.
  ExportBackup({
    required this._targets,
    required this._settings,
    required this._storage,
    required this._clock,
    required this._appVersion,
  });

  final TargetRepo _targets;
  final SettingsRepo _settings;
  final StorageRepo _storage;
  final Clock _clock;
  final String _appVersion;

  /// The current backup document.
  Future<BackupDocument> call() async {
    final all = await _targets.watchAll().first;
    final keepDays = await _storage.retentionOverrides();
    final settings = await _settings.get();
    return BackupDocument(
      exportedAt: _clock.now().toUtc(),
      appVersion: _appVersion,
      targets: [
        for (final t in all)
          if (t.platform == PlatformId.instagram &&
              BackupCodec.validUsername(t.username) != null)
            BackupTarget(
              username: t.username.toLowerCase(),
              category: t.category,
              paused: t.status == TargetStatus.paused,
              trackStories: t.trackStories,
              trackPosts: t.trackPosts,
              trackReels: t.trackReels,
              highlights: t.highlightsEnabled,
              historyRange: t.historyRange,
              historySince: t.historySince?.toUtc(),
              cadence: t.checkCadence,
              retentionDays: keepDays[t.id],
            ),
      ],
      settings: BackupSettings.fromAppSettings(settings),
    );
  }
}

/// What a restore would do. Nothing has changed yet.
@immutable
final class RestorePreview {
  /// Creates a preview.
  const RestorePreview({
    required this.document,
    required this.toAdd,
    required this.alreadyPresent,
    required this.overLimit,
    required this.invalid,
    required this.changedSettings,
  });

  /// The decoded backup.
  final BackupDocument document;

  /// Accounts that will be added.
  final List<BackupTarget> toAdd;

  /// Accounts skipped because the username is tracked already (they stay
  /// unchanged) or repeats inside the file.
  final int alreadyPresent;

  /// New accounts skipped because the account limit is reached.
  final int overLimit;

  /// Entries skipped as unusable.
  final int invalid;

  /// Keys of the settings whose backup value differs from now.
  final List<String> changedSettings;

  /// Whether applying changes anything without replacing settings.
  bool get hasNewAccounts => toAdd.isNotEmpty;
}

/// What a restore did.
@immutable
final class RestoreResult {
  /// Creates a result.
  const RestoreResult({
    required this.added,
    required this.alreadyPresent,
    required this.overLimit,
    required this.settingsReplaced,
  });

  /// Accounts added (waiting to look up).
  final int added;

  /// Accounts that were tracked already.
  final int alreadyPresent;

  /// Accounts skipped for the limit.
  final int overLimit;

  /// Whether the settings were replaced.
  final bool settingsReplaced;
}

/// Restores a backup (FR-86): merge accounts, optionally replace settings.
///
/// New accounts are stored as "waiting to look up" (FR-73) exactly like an
/// add while Instagram is unreachable, so restore sends no Instagram request.
/// The normal pending lookup resolves them later. Accounts already tracked
/// (case-insensitive username) are left as they are. Login, session and app
/// lock are never read or written.
final class RestoreBackup {
  /// Creates the use case. `reapplySchedule` re-registers the periodic tasks.
  RestoreBackup({
    required this._targets,
    required this._settings,
    required this._storage,
    required this._scheduler,
    required this._clock,
    required this._reapplySchedule,
    this._log,
    this.targetLimit = defaultTargetLimit,
  });

  /// The most accounts that restore tracks in total.
  static const int defaultTargetLimit = 200;

  final TargetRepo _targets;
  final SettingsRepo _settings;
  final StorageRepo _storage;
  final Scheduler _scheduler;
  final Clock _clock;
  final Future<void> Function() _reapplySchedule;
  final DiagnosticLog? _log;

  /// See [defaultTargetLimit].
  final int targetLimit;

  /// Reads [bytes] and says what would happen. Throws
  /// [BackupFormatException].
  Future<RestorePreview> previewBytes(List<int> bytes) =>
      preview(BackupCodec.decodeBytes(bytes));

  /// Says what restoring [decoded] would do.
  Future<RestorePreview> preview(BackupDecodeResult decoded) async {
    final existing = await _existingNames();
    final seen = {...existing};
    final toAdd = <BackupTarget>[];
    var present = 0;
    var over = 0;
    for (final t in decoded.document.targets) {
      if (!seen.add(t.username)) {
        present++;
      } else if (existing.length + toAdd.length >= targetLimit) {
        over++;
      } else {
        toAdd.add(t);
      }
    }
    final current = await _settings.get();
    return RestorePreview(
      document: decoded.document,
      toAdd: toAdd,
      alreadyPresent: present,
      overLimit: over,
      invalid: decoded.skipped,
      changedSettings: decoded.document.settings.changedKeys(current),
    );
  }

  /// Applies [preview]. Settings are replaced only when [replaceSettings] is
  /// true. Never throws for a single bad account.
  Future<RestoreResult> apply(
    RestorePreview preview, {
    required bool replaceSettings,
  }) async {
    final existing = await _existingNames();
    final now = _clock.now();
    final local = now.toLocal();
    final watermark = DateTime(local.year, local.month, local.day).toUtc();
    var added = 0;
    var present = preview.alreadyPresent;
    var over = preview.overLimit;
    for (final t in preview.toAdd) {
      if (existing.contains(t.username)) {
        present++;
        continue;
      }
      if (existing.length >= targetLimit) {
        over++;
        continue;
      }
      try {
        final stored = await _targets.insert(
          Target(
            id: Target.unsavedId,
            platform: PlatformId.instagram,
            remoteUserId: AddTarget.pendingRemoteUserId(t.username),
            username: t.username,
            category: t.category,
            status: TargetStatus.pendingLookup,
            trackStories: t.trackStories,
            trackPosts: t.trackPosts,
            trackReels: t.trackReels,
            postsWatermarkAt: watermark,
            addedAt: now,
            historyRange: t.historyRange,
            historySince: t.historySince,
            highlightsEnabled: t.highlights,
            checkCadence: t.cadence,
          ),
        );
        if (t.retentionDays != null) {
          await _storage.setRetentionDays(stored.id, t.retentionDays);
        }
        existing.add(t.username);
        added++;
      } on DuplicateEntityException {
        present++;
      }
    }

    var replaced = false;
    if (replaceSettings && !preview.document.settings.isEmpty) {
      try {
        await _settings.update(preview.document.settings.applyTo);
        replaced = true;
      } on SettingsValidationException {
        // The values were validated on read; keep the current settings.
        _log?.log(LogLevel.warn, 'backup', 'settings_rejected');
      }
    }

    if (added > 0 || replaced) {
      try {
        await _reapplySchedule();
      } on Object catch (e) {
        _log?.log(
          LogLevel.warn,
          'backup',
          'schedule_failed type=${e.runtimeType}',
        );
      }
    }
    if (added > 0) {
      // Only queues the lookup task; no request is sent from here.
      try {
        await _scheduler.checkNow(scope: CheckScope.posts);
      } on Object catch (e) {
        _log?.log(
          LogLevel.warn,
          'backup',
          'check_enqueue_failed type=${e.runtimeType}',
        );
      }
    }
    _log?.log(
      LogLevel.info,
      'backup',
      'restored added=$added present=$present over=$over '
          'invalid=${preview.invalid} settings=$replaced',
    );
    return RestoreResult(
      added: added,
      alreadyPresent: present,
      overLimit: over,
      settingsReplaced: replaced,
    );
  }

  Future<Set<String>> _existingNames() async {
    final all = await _targets.watchAll().first;
    return {
      for (final t in all)
        if (t.platform == PlatformId.instagram) t.username.toLowerCase(),
    };
  }
}
