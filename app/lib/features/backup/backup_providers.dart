import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:storize_app/core/providers.dart';
import 'package:storize_app/features/settings/settings_providers.dart';
import 'package:storize_domain/storize_domain.dart';

/// Builds the backup document (FR-86).
final exportBackupProvider = Provider<ExportBackup>(
  (ref) => ExportBackup(
    targets: ref.watch(targetRepoProvider),
    settings: ref.watch(settingsRepoProvider),
    storage: ref.watch(storageRepoProvider),
    clock: ref.watch(clockProvider),
    appVersion: ref.watch(appVersionProvider),
  ),
);

/// Restores a backup (FR-86): merges accounts, replaces settings on request,
/// then re-registers the schedule.
final restoreBackupProvider = Provider<RestoreBackup>(
  (ref) => RestoreBackup(
    targets: ref.watch(targetRepoProvider),
    settings: ref.watch(settingsRepoProvider),
    storage: ref.watch(storageRepoProvider),
    scheduler: ref.watch(schedulerProvider),
    clock: ref.watch(clockProvider),
    reapplySchedule: () => ref.read(scheduleReapplyProvider)(),
  ),
);
