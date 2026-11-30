import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/health/health_view.dart';
import 'package:storize_app/features/logins/logins_model.dart';
import 'package:storize_app/features/logins/logins_page.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

/// The per-login rows of the Health screen (FR-88): each login's own budget,
/// pause reason and last success. The usernames are the user's own accounts
/// and appear in the UI only.
class HealthLoginRows extends StatelessWidget {
  /// Creates the rows for [logins] read at [now].
  const HealthLoginRows({required this.logins, required this.now, super.key});

  /// One entry per login, primary first.
  final List<HealthLogin> logins;

  /// When the snapshot was read.
  final DateTime now;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainer,
    borderRadius: StorizeRadii.cardRadius,
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < logins.length; i++) ...[
          if (i > 0) const Divider(height: 1),
          _LoginHealthRow(login: logins[i], now: now),
        ],
      ],
    ),
  );
}

class _LoginHealthRow extends StatelessWidget {
  const _LoginHealthRow({required this.login, required this.now});

  final HealthLogin login;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = login.budget;
    final chip = loginChipOf(
      LoginAccount(
        id: login.id,
        platform: PlatformId.instagram,
        remoteUserId: '',
        username: login.username,
        status: login.status,
        statusReason: login.statusReason,
        connectedAt: now,
      ),
      pausedUntil: b.pausedUntil,
    );
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final fraction = b.burst == 0 ? 0.0 : b.availableNow / b.burst;
    final paused = b.pausedUntil;
    final reason = switch (chip) {
      LoginChip.loggedOut => l10n.hltLoginNeedsAttention,
      LoginChip.checkpoint => l10n.hltLoginCheckpoint,
      _ => null,
    };
    return Padding(
      padding: const EdgeInsets.all(StorizeSpacing.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StorizeAvatar(
                initial: login.username.isEmpty ? null : login.username[0],
              ),
              const SizedBox(width: StorizeSpacing.s12),
              Expanded(
                child: Text(
                  l10n.actAccountHandle(login.username),
                  style: theme.textTheme.titleMedium,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (login.isPrimary)
                Text(l10n.lgnPrimaryBadge, style: theme.textTheme.labelMedium),
            ],
          ),
          const SizedBox(height: StorizeSpacing.s8),
          LoginChipBadge(
            chip: chip,
            pausedUntil: paused,
          ),
          if (chip == LoginChip.ok || chip == LoginChip.paused) ...[
            const SizedBox(height: StorizeSpacing.s8),
            Text(
              l10n.hltLoginBudget(b.availableNow, b.burst),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: StorizeSpacing.s4),
            Semantics(
              label: l10n.hltLoginBudget(b.availableNow, b.burst),
              child: ExcludeSemantics(
                child: LinearProgressIndicator(value: fraction),
              ),
            ),
          ],
          if (paused != null) ...[
            const SizedBox(height: StorizeSpacing.s4),
            Text(
              l10n.hltPausedUntil(
                MaterialLocalizations.of(
                  context,
                ).formatTimeOfDay(TimeOfDay.fromDateTime(paused.toLocal())),
                healthMinutesLeft(paused, now),
              ),
              style: muted,
            ),
          ],
          if (reason != null) ...[
            const SizedBox(height: StorizeSpacing.s4),
            Text(reason, style: muted),
          ],
          const SizedBox(height: StorizeSpacing.s4),
          Text(
            l10n.hltLoginLastSuccess(
              healthAgoText(l10n, login.lastSuccessAt, now),
            ),
            style: muted,
          ),
        ],
      ),
    );
  }
}
