import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/logins/logins_providers.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/router/routes.dart';
import 'package:storize_app/ui/ui.dart';

/// The Settings row that opens the logins screen (FR-88).
class LoginsRow extends ConsumerWidget {
  /// Creates the row.
  const LoginsRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final logins = ref.watch(loginsStreamProvider).value;
    return SettingRow.navigation(
      title: l10n.lgnSettingsTitle,
      subtitle: logins == null ? null : l10n.lgnSettingsSubtitle(logins.length),
      leadingIcon: Icons.group_outlined,
      onTap: () => unawaited(context.push(Routes.loginsPath)),
    );
  }
}
