import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/core/ui_state.dart';
import 'package:storize_app/core/ui_state_view.dart';
import 'package:storize_app/features/health/health_providers.dart';
import 'package:storize_app/features/logins/logins_model.dart';
import 'package:storize_app/features/logins/logins_providers.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/router/routes.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';

/// Settings > Instagram logins (FR-88): up to three logins, each with its own
/// status and request budget, one of them primary.
class LoginsPage extends ConsumerWidget {
  /// Creates the page.
  const LoginsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final async = ref.watch(loginsStreamProvider);
    final ui = async.toUiState(
      retry: () => ref.invalidate(loginsStreamProvider),
    );
    // The budgets come from the Health read model; a failed read only hides
    // the numbers.
    final snapshot = ref.watch(healthSnapshotProvider).value;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.lgnSettingsTitle)),
      body: UiStateView<List<LoginAccount>>(
        state: ui,
        builder: (context, accounts) => LoginsBody(
          rows: loginRowsOf(accounts, snapshot),
          now: snapshot?.at,
        ),
      ),
    );
  }
}

/// The content of [LoginsPage]: intro, one card per login, the add button.
class LoginsBody extends ConsumerWidget {
  /// Creates the body.
  const LoginsBody({required this.rows, this.now, super.key});

  /// One row per login, primary first.
  final List<LoginRow> rows;

  /// The time of the budget read, for "paused until".
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final full = rows.length >= TooManyLoginsException.maxLogins;
    return ListView(
      padding: const EdgeInsetsDirectional.all(StorizeSpacing.screenMargin),
      children: [
        Text(
          l10n.lgnIntro,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: StorizeSpacing.s16),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: StorizeSpacing.s24),
            child: Text(l10n.lgnEmpty, textAlign: TextAlign.center),
          ),
        for (final row in rows) ...[
          LoginCard(row: row),
          const SizedBox(height: StorizeSpacing.s12),
        ],
        const SizedBox(height: StorizeSpacing.s4),
        if (full)
          Text(
            l10n.lgnAddLimit,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else
          PrimaryButton(
            label: l10n.lgnAdd,
            expand: true,
            onPressed: () => unawaited(context.push(Routes.loginPath)),
          ),
      ],
    );
  }
}

/// One login: handle, primary badge, status chip, budget and actions.
class LoginCard extends ConsumerWidget {
  /// Creates the card.
  const LoginCard({required this.row, super.key});

  /// The login to show.
  final LoginRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final account = row.account;
    final username = account.username;
    return Material(
      color: theme.colorScheme.surfaceContainer,
      borderRadius: StorizeRadii.cardRadius,
      child: Padding(
        padding: const EdgeInsets.all(StorizeSpacing.cardPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                StorizeAvatar(
                  initial: username.isEmpty ? null : username[0].toUpperCase(),
                  size: 44,
                ),
                const SizedBox(width: StorizeSpacing.s12),
                Expanded(
                  child: Text(
                    l10n.actAccountHandle(username),
                    style: theme.textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (account.isPrimary) ...[
                  const SizedBox(width: StorizeSpacing.s8),
                  _PrimaryBadge(label: l10n.lgnPrimaryBadge),
                ],
              ],
            ),
            const SizedBox(height: StorizeSpacing.s12),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: LoginChipView(row: row),
            ),
            if (row.total > 0 && row.chip == LoginChip.ok) ...[
              const SizedBox(height: StorizeSpacing.s8),
              Text(
                l10n.lgnRequests(row.used, row.total),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: StorizeSpacing.s8),
            Wrap(
              spacing: StorizeSpacing.s8,
              children: [
                if (!account.isPrimary && row.chip != LoginChip.loggedOut)
                  StorizeTextButton(
                    label: l10n.lgnMakePrimary,
                    onPressed: () => unawaited(
                      ref.read(loginActionsProvider).makePrimary(account.id),
                    ),
                  ),
                if (row.needsLogin)
                  StorizeTextButton(
                    label: l10n.lgnLogInAgain,
                    onPressed: () => unawaited(context.push(Routes.loginPath)),
                  ),
                if (row.chip == LoginChip.loggedOut)
                  StorizeTextButton(
                    label: l10n.lgnRemove,
                    destructive: true,
                    onPressed: () => unawaited(_remove(context, ref)),
                  )
                else
                  StorizeTextButton(
                    label: l10n.lgnLogOut,
                    destructive: true,
                    onPressed: () => unawaited(_logOut(context, ref)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _logOut(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await ConfirmDialog.show(
      context,
      title: l10n.lgnLogOutTitle(row.account.username),
      body: l10n.lgnLogOutBody,
      confirmLabel: l10n.lgnLogOutConfirm,
      cancelLabel: l10n.setCancel,
      destructive: true,
    );
    if (!confirmed) return;
    await ref.read(loginActionsProvider).logOut(row.account.id);
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await ConfirmDialog.show(
      context,
      title: l10n.lgnRemoveTitle(row.account.username),
      body: l10n.lgnRemoveBody,
      confirmLabel: l10n.lgnRemove,
      cancelLabel: l10n.setCancel,
      destructive: true,
    );
    if (!confirmed) return;
    await ref.read(loginActionsProvider).remove(row.account.id);
  }
}

/// The status chip of a login row.
class LoginChipView extends StatelessWidget {
  /// Creates the chip.
  const LoginChipView({required this.row, super.key});

  /// The login to show.
  final LoginRow row;

  @override
  Widget build(BuildContext context) =>
      LoginChipBadge(chip: row.chip, pausedUntil: row.pausedUntil);
}

/// The status chip of a login: OK, paused until a time, logged out or
/// checkpoint. Icon and text, never colour alone.
class LoginChipBadge extends StatelessWidget {
  /// Creates the chip.
  const LoginChipBadge({required this.chip, this.pausedUntil, super.key});

  /// What to say.
  final LoginChip chip;

  /// When the pause ends, for [LoginChip.paused].
  final DateTime? pausedUntil;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return switch (chip) {
      LoginChip.ok => StatusBadge(
        status: StorizeStatus.active,
        label: l10n.lgnStatusOk,
      ),
      LoginChip.paused => StatusBadge(
        status: StorizeStatus.paused,
        label: l10n.lgnStatusPaused(_time(context, pausedUntil)),
      ),
      LoginChip.loggedOut => StatusBadge(
        status: StorizeStatus.needsRelogin,
        label: l10n.lgnStatusLoggedOut,
      ),
      LoginChip.checkpoint => StatusBadge(
        status: StorizeStatus.restricted,
        label: l10n.lgnStatusCheckpoint,
      ),
    };
  }

  static String _time(BuildContext context, DateTime? at) => at == null
      ? ''
      : MaterialLocalizations.of(
          context,
        ).formatTimeOfDay(TimeOfDay.fromDateTime(at.toLocal()));
}

class _PrimaryBadge extends StatelessWidget {
  const _PrimaryBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(StorizeSpacing.s12),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(
          horizontal: StorizeSpacing.s12,
          vertical: StorizeSpacing.s4,
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: scheme.onPrimaryContainer,
          ),
        ),
      ),
    );
  }
}
