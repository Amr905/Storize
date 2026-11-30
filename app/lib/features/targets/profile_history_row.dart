import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/core/providers.dart';
import 'package:storize_app/features/targets/profile_history_page.dart';
import 'package:storize_app/features/targets/profile_history_providers.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';

/// The S-09 "Profile history" row (FR-84): `N versions · last change <date>`.
/// Opens the timeline. Hidden when profile history is not wired.
class ProfileHistoryRow extends ConsumerWidget {
  /// Creates the row for the target [targetId] named [username].
  const ProfileHistoryRow({
    required this.targetId,
    required this.username,
    super.key,
  });

  /// The target.
  final int targetId;

  /// Its username, for the page title.
  final String username;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(profileHistoryRepoProvider) == null) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final versions =
        ref.watch(profileHistoryProvider(targetId)).value ?? const [];
    final summary = versions.isEmpty
        ? l10n.phRowNone
        : l10n.phRowSummary(
            versions.length,
            DateFormat.yMMMd(locale).format(versions.first.takenAt.toLocal()),
          );
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: StorizeSpacing.s12),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: StorizeRadii.cardRadius,
        clipBehavior: Clip.antiAlias,
        child: SettingRow.navigation(
          title: l10n.phTitle,
          subtitle: summary,
          leadingIcon: Icons.history_outlined,
          onTap: () => unawaited(
            ProfileHistoryPage.open(
              context,
              targetId: targetId,
              username: username,
            ),
          ),
        ),
      ),
    );
  }
}
