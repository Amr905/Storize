import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/backup/backup_file_gateway.dart';
import 'package:storize_app/features/backup/backup_providers.dart';
import 'package:storize_app/features/backup/restore_preview_sheet.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';

/// The two rows of Settings -> Backup and restore (FR-86).
class BackupRows extends ConsumerWidget {
  /// Creates the rows.
  const BackupRows({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingRow.navigation(
          title: l10n.bkpExportRow,
          subtitle: l10n.bkpExportHint,
          leadingIcon: Icons.upload_file_outlined,
          onTap: () => unawaited(_export(context, ref)),
        ),
        SettingRow.navigation(
          title: l10n.bkpRestoreRow,
          subtitle: l10n.bkpRestoreHint,
          leadingIcon: Icons.download_outlined,
          onTap: () => unawaited(_restore(context, ref)),
        ),
      ],
    );
  }

  static void _say(ScaffoldMessengerState messenger, String text) =>
      messenger.showSnackBar(SnackBar(content: Text(text)));

  static String _fileError(AppLocalizations l10n, Object error) =>
      error is BackupFileException && error.unavailable
      ? l10n.bkpUnavailable
      : l10n.bkpFailed;

  Future<void> _export(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final gateway = ref.read(backupFileGatewayProvider);
    final BackupDocument doc;
    try {
      doc = await ref.read(exportBackupProvider)();
    } on Object {
      _say(messenger, l10n.bkpFailed);
      return;
    }
    if (!context.mounted) return;
    final choice = await showModalBottomSheet<_ExportChoice>(
      context: context,
      showDragHandle: true,
      builder: (_) => const _ExportSheet(),
    );
    if (choice == null || !context.mounted) return;
    final name = BackupCodec.fileName(doc.exportedAt);
    final bytes = Uint8List.fromList(utf8.encode(BackupCodec.encode(doc)));
    try {
      final done = switch (choice) {
        _ExportChoice.share =>
          await gateway.share(name, bytes).then((_) => true),
        _ExportChoice.save => await gateway.save(name, bytes),
      };
      if (done) _say(messenger, l10n.bkpSaved);
    } on Object catch (e) {
      _say(messenger, _fileError(l10n, e));
    }
  }

  Future<void> _restore(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final restore = ref.read(restoreBackupProvider);
    final RestorePreview preview;
    try {
      final bytes = await ref.read(backupFileGatewayProvider).pick();
      if (bytes == null) return;
      preview = await restore.previewBytes(bytes);
    } on BackupFormatException catch (e) {
      _say(messenger, _formatError(l10n, e.kind));
      return;
    } on Object catch (e) {
      _say(messenger, _fileError(l10n, e));
      return;
    }
    if (!context.mounted) return;
    final replace = await showRestorePreviewSheet(context, preview);
    if (replace == null || !context.mounted) return;
    try {
      final r = await restore.apply(preview, replaceSettings: replace);
      final text = l10n.bkpRestoreDone(r.added, r.alreadyPresent);
      _say(
        messenger,
        r.settingsReplaced ? '$text ${l10n.bkpRestoreDoneSettings}' : text,
      );
    } on Object {
      _say(messenger, l10n.bkpFailed);
    }
  }

  static String _formatError(AppLocalizations l10n, BackupErrorKind kind) =>
      switch (kind) {
        BackupErrorKind.notJson ||
        BackupErrorKind.wrongFormat => l10n.bkpErrNotBackup,
        BackupErrorKind.missingVersion => l10n.bkpErrVersion,
        BackupErrorKind.newerVersion => l10n.bkpErrNewer,
        BackupErrorKind.tooLarge => l10n.bkpErrTooLarge,
        BackupErrorKind.tooManyTargets => l10n.bkpErrTooMany,
      };
}

enum _ExportChoice { share, save }

class _ExportSheet extends StatelessWidget {
  const _ExportSheet();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
          StorizeSpacing.s16,
          0,
          StorizeSpacing.s16,
          StorizeSpacing.s16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.bkpExportTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: StorizeSpacing.s8),
            Text(l10n.bkpExportBody, style: theme.textTheme.bodyMedium),
            const SizedBox(height: StorizeSpacing.s16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TonalButton(
                  label: l10n.bkpSave,
                  onPressed: () =>
                      Navigator.of(context).pop(_ExportChoice.save),
                ),
                const SizedBox(width: StorizeSpacing.s8),
                PrimaryButton(
                  label: l10n.bkpShare,
                  onPressed: () =>
                      Navigator.of(context).pop(_ExportChoice.share),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
