import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';

/// The label of a settings key in a backup, for the "settings that differ"
/// list. Unknown keys give null.
String? backupSettingLabel(AppLocalizations l10n, String key) => switch (key) {
  'storyIntervalMin' => l10n.setStoryInterval,
  'postIntervalMin' => l10n.setPostInterval,
  'wifiOnly' => l10n.setWifiOnly,
  'notifyStories' => l10n.setNotifyStories,
  'notifyPosts' => l10n.setNotifyPosts,
  'notifyLogin' => l10n.setNotifyLogin,
  'notifyExpiring' => l10n.setNotifyExpiring,
  'retentionDays' => l10n.setKeepDownloads,
  'themeMode' => l10n.setSectionAppearance,
  'notificationMode' => l10n.setNotifyMode,
  'summaryMinuteOfDay' => l10n.setSummaryTime,
  'requestPace' => l10n.setRequestPace,
  _ => null,
};

/// Shows the restore preview. Resolves to whether settings should be
/// replaced (true or false), or null when the user cancelled.
Future<bool?> showRestorePreviewSheet(
  BuildContext context,
  RestorePreview preview,
) => showModalBottomSheet<bool>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => RestorePreviewSheet(preview: preview),
);

/// What a restore would do (N new, M already present, K skipped, settings
/// that differ) and the choice to replace settings (off by default).
class RestorePreviewSheet extends StatefulWidget {
  /// Creates the sheet. It pops with the "replace settings" choice.
  const RestorePreviewSheet({required this.preview, super.key});

  /// The preview to show.
  final RestorePreview preview;

  @override
  State<RestorePreviewSheet> createState() => _RestorePreviewSheetState();
}

class _RestorePreviewSheetState extends State<RestorePreviewSheet> {
  bool _replace = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final p = widget.preview;
    final labels = [
      for (final key in p.changedSettings) ?backupSettingLabel(l10n, key),
    ];
    final canRestore = p.toAdd.isNotEmpty || (_replace && labels.isNotEmpty);
    Widget line(String text, {IconData? icon}) => Padding(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: StorizeSpacing.s16,
        vertical: StorizeSpacing.s4,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: StorizeSpacing.s12),
          ],
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                StorizeSpacing.s16,
                0,
                StorizeSpacing.s16,
                StorizeSpacing.s8,
              ),
              child: Text(
                l10n.bkpPreviewTitle,
                style: theme.textTheme.titleMedium,
              ),
            ),
            if (p.toAdd.isNotEmpty)
              line(
                l10n.bkpPreviewNew(p.toAdd.length),
                icon: Icons.person_add_alt_1_outlined,
              ),
            if (p.alreadyPresent > 0)
              line(
                l10n.bkpPreviewPresent(p.alreadyPresent),
                icon: Icons.check_circle_outline_rounded,
              ),
            if (p.overLimit > 0)
              line(
                l10n.bkpPreviewOver(p.overLimit),
                icon: Icons.block_outlined,
              ),
            if (p.invalid > 0)
              line(
                l10n.bkpPreviewInvalid(p.invalid),
                icon: Icons.warning_amber_rounded,
              ),
            if (p.toAdd.isNotEmpty)
              Padding(
                padding: const EdgeInsetsDirectional.symmetric(
                  horizontal: StorizeSpacing.s16,
                  vertical: StorizeSpacing.s8,
                ),
                child: Text(
                  l10n.bkpPreviewLookup,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (labels.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  StorizeSpacing.s16,
                  StorizeSpacing.s12,
                  StorizeSpacing.s16,
                  StorizeSpacing.s4,
                ),
                child: Text(
                  l10n.bkpPreviewSettingsHeader,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              line(labels.join(', ')),
              SwitchListTile(
                title: Text(l10n.bkpReplaceSettings),
                subtitle: Text(l10n.bkpReplaceSettingsHint),
                value: _replace,
                onChanged: (v) {
                  unawaited(HapticFeedback.selectionClick());
                  setState(() => _replace = v);
                },
              ),
            ],
            if (p.toAdd.isEmpty && labels.isEmpty) line(l10n.bkpNothingToDo),
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                StorizeSpacing.s16,
                StorizeSpacing.s12,
                StorizeSpacing.s16,
                StorizeSpacing.s16,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  StorizeTextButton(
                    label: l10n.setCancel,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: StorizeSpacing.s8),
                  PrimaryButton(
                    label: l10n.bkpRestoreAction,
                    onPressed: canRestore
                        ? () => Navigator.of(context).pop(_replace)
                        : null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
