import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/library/library_providers.dart';
import 'package:storize_app/features/settings/settings_format.dart';
import 'package:storize_app/features/settings/settings_providers.dart';
import 'package:storize_app/features/storage/storage_providers.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';

/// The duplicates review (FR-85): scan, then per group pick the extras to
/// delete. The oldest copy is kept by default and a group always keeps one.
class DuplicatesPage extends ConsumerStatefulWidget {
  /// Creates the page.
  const DuplicatesPage({super.key});

  /// Opens the page above the current one.
  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push<void>(MaterialPageRoute<void>(builder: (_) => const DuplicatesPage()));

  @override
  ConsumerState<DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends ConsumerState<DuplicatesPage> {
  @override
  void initState() {
    super.initState();
    // Provider changes are not allowed while the tree builds.
    unawaited(
      Future<void>.microtask(() async {
        if (!mounted) return;
        await ref.read(duplicatesControllerProvider.notifier).scan();
      }),
    );
  }

  Future<void> _delete(DuplicatesState s) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final controller = ref.read(duplicatesControllerProvider.notifier);
    final ok = await ConfirmDialog.show(
      context,
      title: l10n.stgDupConfirmTitle,
      body: l10n.stgDupConfirmBody(
        s.chosenCount,
        formatBytes(l10n, s.chosenBytes),
      ),
      confirmLabel: l10n.stgDupConfirm,
      cancelLabel: l10n.stgCancel,
      destructive: true,
    );
    if (!ok || !mounted) return;
    final r = await controller.deleteChosen();
    if (r == null) return;
    final done = l10n.stgDupDone(
      r.deletedFiles,
      formatBytes(l10n, r.freedBytes),
    );
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          r.skipped.isEmpty
              ? done
              : l10n.stgDupDoneSkipped(done, r.skipped.length),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final s = ref.watch(duplicatesControllerProvider);
    final theme = Theme.of(context);
    final Widget body;
    if (s.phase == DuplicatesPhase.scanning ||
        s.phase == DuplicatesPhase.idle) {
      body = _Scanning(state: s);
    } else if (s.groups.isEmpty) {
      body = ListView(
        padding: const EdgeInsets.all(StorizeSpacing.s24),
        children: [
          ..._notices(l10n, s, theme),
          Text(l10n.stgDupNone, textAlign: TextAlign.center),
        ],
      );
    } else {
      body = ListView(
        padding: const EdgeInsetsDirectional.symmetric(
          horizontal: StorizeSpacing.s16,
          vertical: StorizeSpacing.s12,
        ),
        children: [
          ..._notices(l10n, s, theme),
          for (final g in s.groups) _GroupCard(group: g, state: s),
          const SizedBox(height: 64),
        ],
      );
    }
    final canDelete = s.phase == DuplicatesPhase.ready && s.chosenCount > 0;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.stgDupTitle)),
      body: body,
      bottomNavigationBar: s.groups.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(StorizeSpacing.s16),
                child: FilledButton(
                  onPressed: canDelete ? () => unawaited(_delete(s)) : null,
                  child: Text(l10n.stgDupDeleteButton(s.chosenCount)),
                ),
              ),
            ),
    );
  }

  List<Widget> _notices(
    AppLocalizations l10n,
    DuplicatesState s,
    ThemeData theme,
  ) => [
    for (final text in [
      if (s.cancelled) l10n.stgDupStopped,
      if (s.skippedFiles > 0) l10n.stgDupSkipped(s.skippedFiles),
    ])
      Padding(
        padding: const EdgeInsetsDirectional.only(bottom: StorizeSpacing.s8),
        child: Text(
          text,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
  ];
}

class _Scanning extends ConsumerWidget {
  const _Scanning({required this.state});

  final DuplicatesState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = state.total == 0 ? null : state.done / state.total;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(StorizeSpacing.s24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              liveRegion: true,
              label: l10n.stgDupScanningA11y(state.done, state.total),
              child: ExcludeSemantics(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LinearProgressIndicator(value: value),
                    const SizedBox(height: StorizeSpacing.s12),
                    Text(l10n.stgDupScanning(state.done, state.total)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: StorizeSpacing.s16),
            OutlinedButton(
              onPressed: ref.read(duplicatesControllerProvider.notifier).stop,
              child: Text(l10n.stgDupStop),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupCard extends ConsumerWidget {
  const _GroupCard({required this.group, required this.state});

  final DuplicateGroup group;
  final DuplicatesState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final names = {
      for (final t
          in ref.watch(settingsTargetsProvider).value ?? const <Target>[])
        t.id: t.username,
    };
    final chosen = state.toDelete[group.hash] ?? const <int>{};
    final locale = Localizations.localeOf(context).toString();
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: StorizeSpacing.s12),
      child: Material(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: StorizeRadii.cardRadius,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: StorizeSpacing.s8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.symmetric(
                  horizontal: StorizeSpacing.s16,
                  vertical: StorizeSpacing.s4,
                ),
                child: Text(
                  l10n.stgDupGroupTitle(
                    group.copies.length,
                    formatBytes(l10n, group.defaultKeep.sizeBytes),
                  ),
                  style: theme.textTheme.titleSmall,
                ),
              ),
              for (final c in group.copies)
                _CopyRow(
                  copy: c,
                  username: names[c.content.targetId] ?? '',
                  date: DateFormat.yMMMd(locale).format(c.savedAt.toLocal()),
                  selected: chosen.contains(c.media.id),
                  onToggle: () => ref
                      .read(duplicatesControllerProvider.notifier)
                      .toggle(group.hash, c.media.id),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CopyRow extends ConsumerWidget {
  const _CopyRow({
    required this.copy,
    required this.username,
    required this.date,
    required this.selected,
    required this.onToggle,
  });

  final DuplicateCopy copy;
  final String username;
  final String date;
  final bool selected;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final size = formatBytes(l10n, copy.sizeBytes);
    final action = selected ? l10n.stgDupCopyDelete : l10n.stgDupCopyKeep;
    final thumb = copy.media.thumbPath;
    final image = thumb == null
        ? const ThumbPlaceholder()
        : ref.watch(libraryThumbBuilderProvider)(context, thumb, 112);
    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      checked: selected,
      label: l10n.stgDupCopyA11y(username, date, size, action),
      onTap: onToggle,
      child: InkWell(
        onTap: onToggle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: StorizeSpacing.s16,
              vertical: StorizeSpacing.s8,
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(width: 56, height: 56, child: image),
                ),
                const SizedBox(width: StorizeSpacing.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.actAccountHandle(username),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '$date · $size',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  action,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: selected
                        ? theme.colorScheme.error
                        : theme.colorScheme.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
