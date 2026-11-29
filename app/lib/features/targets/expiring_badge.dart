import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/core/providers.dart';
import 'package:storize_app/features/targets/targets_providers.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

/// The unsaved stories, live (FR-82).
final unsavedStoriesProvider = StreamProvider<List<UnsavedStory>>(
  (ref) => ref.watch(contentRepoProvider).watchUnsavedStories(),
);

/// A tick every minute, so a story that moves into the 2-hour window shows
/// its badge without another database change.
final _expiryTickProvider = StreamProvider<int>(
  (ref) => Stream<int>.periodic(const Duration(minutes: 1), (i) => i),
);

/// How many unsaved stories of each active account expire within
/// [ExpiryWatch.defaultWindow] (FR-82). Accounts without any are absent.
final expiringCountsProvider = Provider<Map<int, int>>((ref) {
  ref.watch(_expiryTickProvider);
  final stories = ref.watch(unsavedStoriesProvider).value;
  final targets = ref.watch(targetsProvider).value;
  if (stories == null || targets == null) return const {};
  final active = {
    for (final t in targets)
      if (t.status == TargetStatus.active) t.id,
  };
  final byTarget = ExpiryWatch.expiring(
    stories,
    active,
    ref.watch(clockProvider).now().toUtc(),
    ExpiryWatch.defaultWindow,
  );
  return {for (final e in byTarget.entries) e.key: e.value.length};
});

/// The accent pill "N expiring" with a tooltip and a screen-reader label that
/// explain it (FR-82). Shows nothing when [count] is zero.
class ExpiringBadge extends StatelessWidget {
  /// Creates the pill.
  const ExpiringBadge({required this.count, super.key});

  /// How many stories expire soon and are not saved.
  final int count;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final tone = StorizeColors.of(context).accent;
    final hint = l10n.tgtExpiringHint(count);
    return Tooltip(
      message: hint,
      excludeFromSemantics: true,
      child: Semantics(
        container: true,
        label: hint,
        child: ExcludeSemantics(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: tone.container,
              borderRadius: StorizeRadii.fullRadius,
            ),
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(
                horizontal: StorizeSpacing.s8,
                vertical: StorizeSpacing.s4,
              ),
              child: Text(
                l10n.tgtExpiringBadge(count),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: tone.onContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
