import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/settings/settings_format.dart';
import 'package:storize_app/features/storage/storage_providers.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';

/// The row value of a per-account window: "Follow global" or "Keep last N
/// days".
String keepLabel(AppLocalizations l10n, int? days) =>
    days == null ? l10n.stgKeepFollow : l10n.stgKeepLast(days);

/// The sheet that picks the keep-last-N-days of one account (FR-85).
///
/// A window that would delete items asks first and states how many and how
/// much, from the same selection the retention run uses.
class RetentionPickerSheet extends ConsumerWidget {
  /// Creates the sheet for [targetId] (shown as [username]).
  const RetentionPickerSheet({
    required this.targetId,
    required this.username,
    required this.current,
    super.key,
  });

  /// The account.
  final int targetId;

  /// Its username.
  final String username;

  /// The stored window, null when it follows the global setting.
  final int? current;

  /// Shows the sheet.
  static Future<void> show(
    BuildContext context, {
    required int targetId,
    required String username,
    required int? current,
  }) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => RetentionPickerSheet(
      targetId: targetId,
      username: username,
      current: current,
    ),
  );

  Future<void> _choose(BuildContext context, WidgetRef ref, int? days) async {
    if (days == current) {
      Navigator.of(context).pop();
      return;
    }
    final l10n = AppLocalizations.of(context);
    final navigator = Navigator.of(context);
    final actions = ref.read(storageActionsProvider);
    var applyNow = false;
    if (days != null) {
      final preview = await ref.read(
        targetRetentionPreviewProvider(
          TargetRetentionQuery(targetId, days),
        ).future,
      );
      if (!context.mounted) return;
      if (preview.items > 0) {
        final ok = await ConfirmDialog.show(
          context,
          title: l10n.stgKeepConfirmTitle,
          body: l10n.stgKeepConfirmBody(
            username,
            preview.items,
            formatBytes(l10n, preview.bytes),
            days,
          ),
          confirmLabel: l10n.stgKeepConfirm,
          cancelLabel: l10n.stgCancel,
          destructive: true,
        );
        if (!ok) return;
        applyNow = true;
      }
    }
    await actions.setRetention(targetId, days, applyNow: applyNow);
    navigator.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        child: RadioGroup<int?>(
          groupValue: current,
          onChanged: (days) => unawaited(_choose(context, ref, days)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  StorizeSpacing.s16,
                  0,
                  StorizeSpacing.s16,
                  StorizeSpacing.s4,
                ),
                child: Text(
                  l10n.stgKeepRowTitle,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  StorizeSpacing.s16,
                  0,
                  StorizeSpacing.s16,
                  StorizeSpacing.s8,
                ),
                child: Text(
                  l10n.stgKeepSheetHint,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              for (final days in retentionChoices)
                RadioListTile<int?>(
                  value: days,
                  title: Text(keepLabel(l10n, days)),
                ),
              const SizedBox(height: StorizeSpacing.s8),
            ],
          ),
        ),
      ),
    );
  }
}

/// The "Keep last days" row of the account detail page (S-09), also usable
/// on its own. It stays hidden until the overrides are loaded, so a screen
/// without the storage tools wired shows nothing.
class TargetRetentionRow extends ConsumerWidget {
  /// Creates the row for [targetId] (shown as [username]).
  const TargetRetentionRow({
    required this.targetId,
    required this.username,
    super.key,
  });

  /// The account.
  final int targetId;

  /// Its username.
  final String username;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overrides = ref.watch(retentionOverridesProvider).value;
    if (overrides == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final days = overrides[targetId];
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: StorizeSpacing.s12),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: StorizeRadii.cardRadius,
        clipBehavior: Clip.antiAlias,
        child: SettingRow.navigation(
          title: l10n.stgKeepRowTitle,
          subtitle: keepLabel(l10n, days),
          leadingIcon: Icons.auto_delete_outlined,
          onTap: () => unawaited(
            RetentionPickerSheet.show(
              context,
              targetId: targetId,
              username: username,
              current: days,
            ),
          ),
        ),
      ),
    );
  }
}
