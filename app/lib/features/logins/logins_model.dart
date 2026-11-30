import 'package:flutter/foundation.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

/// What the status chip of one login says (FR-88).
enum LoginChip {
  /// Works.
  ok,

  /// Instagram rate limited it; it resumes by itself.
  paused,

  /// Logged out, or the session ended.
  loggedOut,

  /// Instagram restricted it or asked to verify it.
  checkpoint,
}

/// One row of the logins screen.
@immutable
final class LoginRow {
  /// Creates a row.
  const LoginRow({
    required this.account,
    required this.chip,
    required this.used,
    required this.total,
    this.pausedUntil,
  });

  /// The login.
  final LoginAccount account;

  /// The status chip.
  final LoginChip chip;

  /// When the pause ends (UTC), for [LoginChip.paused].
  final DateTime? pausedUntil;

  /// Requests used out of the burst right now (the budget in use).
  final int used;

  /// The burst: the most requests in a row.
  final int total;

  /// Whether a new session is needed to use this login again.
  bool get needsLogin =>
      chip == LoginChip.loggedOut || chip == LoginChip.checkpoint;
}

/// The chip of [account]; [pausedUntil] is the end of its rate-limit pause
/// when one is running.
LoginChip loginChipOf(LoginAccount account, {DateTime? pausedUntil}) =>
    switch (account.status) {
      AccountStatus.loggedOut => LoginChip.loggedOut,
      AccountStatus.restricted => LoginChip.checkpoint,
      AccountStatus.needsRelogin =>
        (account.statusReason ?? '').toLowerCase().contains('challenge') ||
                (account.statusReason ?? '').toUpperCase() ==
                    VerifySession.reasonCheckpoint
            ? LoginChip.checkpoint
            : LoginChip.loggedOut,
      AccountStatus.active =>
        pausedUntil == null ? LoginChip.ok : LoginChip.paused,
    };

/// Joins the accounts with the budgets of the Health snapshot (null while it
/// loads: a full budget is shown).
List<LoginRow> loginRowsOf(
  List<LoginAccount> accounts,
  HealthSnapshot? snapshot,
) {
  final byId = {
    for (final l in snapshot?.logins ?? const <HealthLogin>[]) l.id: l,
  };
  return [
    for (final a in accounts)
      () {
        final h = byId[a.id];
        final until = h?.budget.pausedUntil;
        final burst = h?.budget.burst ?? 0;
        final left = h?.budget.availableNow ?? burst;
        return LoginRow(
          account: a,
          chip: loginChipOf(a, pausedUntil: until),
          pausedUntil: until,
          used: burst - left,
          total: burst,
        );
      }(),
  ];
}
