import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/settings/settings_format.dart';
import 'package:storize_app/features/settings/settings_providers.dart';
import 'package:storize_app/features/storage/duplicates_page.dart';
import 'package:storize_app/features/storage/retention_picker.dart';
import 'package:storize_app/features/storage/storage_providers.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/router/routes.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';

/// Settings, Storage tools (FR-85): space per account, keep last days per
/// account, and the duplicate finder.
class StoragePage extends ConsumerWidget {
  /// Creates the page.
  const StoragePage({super.key});

  /// Opens the page above the current one.
  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push<void>(MaterialPageRoute<void>(builder: (_) => const StoragePage()));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final report = ref.watch(accountStorageProvider);
    final targets = ref.watch(settingsTargetsProvider).value ?? const [];
    final overrides = ref.watch(retentionOverridesProvider).value ?? const {};
    final names = {for (final t in targets) t.id: t.username};
    return Scaffold(
      appBar: AppBar(title: Text(l10n.stgTitle)),
      body: report.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.stgLoadError),
              const SizedBox(height: StorizeSpacing.s12),
              TextButton(
                onPressed: () => ref.invalidate(accountStorageProvider),
                child: Text(l10n.stgRetry),
              ),
            ],
          ),
        ),
        data: (r) => _Body(report: r, names: names, overrides: overrides),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({
    required this.report,
    required this.names,
    required this.overrides,
  });

  final AccountStorageReport report;
  final Map<int, String> names;
  final Map<int, int> overrides;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: StorizeSpacing.s16,
        vertical: StorizeSpacing.s12,
      ),
      children: [
        if (report.accounts.isEmpty)
          Padding(
            padding: const EdgeInsets.all(StorizeSpacing.s24),
            child: Text(l10n.stgNone, textAlign: TextAlign.center),
          )
        else ...[
          Text(
            l10n.stgTotal(
              formatBytes(l10n, report.totalBytes),
              report.totalItems,
            ),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: StorizeSpacing.s12),
          for (final u in report.accounts)
            _AccountRow(
              usage: u,
              username: names[u.targetId] ?? '',
              fraction: report.fractionOf(u.bytes),
              keepDays: overrides[u.targetId],
            ),
        ],
        const SizedBox(height: StorizeSpacing.s16),
        Material(
          color: theme.colorScheme.surfaceContainer,
          borderRadius: StorizeRadii.cardRadius,
          clipBehavior: Clip.antiAlias,
          child: SettingRow.navigation(
            title: l10n.stgDuplicatesRow,
            subtitle: l10n.stgDuplicatesRowHint,
            leadingIcon: Icons.content_copy_outlined,
            onTap: () => unawaited(DuplicatesPage.open(context)),
          ),
        ),
      ],
    );
  }
}

class _AccountRow extends ConsumerWidget {
  const _AccountRow({
    required this.usage,
    required this.username,
    required this.fraction,
    required this.keepDays,
  });

  final TargetStorageUsage usage;
  final String username;
  final double fraction;
  final int? keepDays;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final size = formatBytes(l10n, usage.bytes);
    final keep = keepLabel(l10n, keepDays);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: StorizeSpacing.s8),
      child: Material(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: StorizeRadii.cardRadius,
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                excludeSemantics: true,
                label: l10n.stgRowA11y(username, size, usage.items, keep),
                onTap: () => unawaited(_openDetail(context)),
                child: InkWell(
                  onTap: () => unawaited(_openDetail(context)),
                  child: Padding(
                    padding: const EdgeInsets.all(StorizeSpacing.s12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                l10n.actAccountHandle(username),
                                style: theme.textTheme.bodyLarge,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              l10n.stgRowSummary(size, usage.items),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: muted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: StorizeSpacing.s8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: fraction,
                            minHeight: 8,
                          ),
                        ),
                        const SizedBox(height: StorizeSpacing.s4),
                        Text(
                          keep,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: l10n.stgKeepRowTitle,
              icon: const Icon(Icons.auto_delete_outlined, size: 20),
              onPressed: () => unawaited(
                RetentionPickerSheet.show(
                  context,
                  targetId: usage.targetId,
                  username: username,
                  current: keepDays,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openDetail(BuildContext context) =>
      context.push<void>(Routes.targetDetailLocation(usage.targetId));
}
