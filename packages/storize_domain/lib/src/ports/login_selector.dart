import 'dart:async';

import 'package:meta/meta.dart';
import 'package:storize_domain/src/entities/login_account.dart';
import 'package:storize_domain/src/ports/clock.dart';
import 'package:storize_domain/src/repos/account_repo.dart';

/// Zone key: the login account that the work in this zone must use.
final Object _loginKey = Object();

/// Binds Instagram work to one login account (FR-88).
///
/// The platform adapter reads [current] at each call: inside [run] it uses
/// that login's session, budget and pause; outside it falls back to the
/// primary login. Nothing about the login travels in a signature, so the
/// ports stay as they are.
abstract final class LoginScope {
  /// The login ID bound to the current zone, or null.
  static int? get current => Zone.current[_loginKey] as int?;

  /// Runs [body] so that every platform call inside uses login [accountId].
  static Future<T> run<T>(int accountId, Future<T> Function() body) =>
      runZoned(body, zoneValues: {_loginKey: accountId});

  /// The usable login that platform calls made now will use: the bound one,
  /// else the first usable (the primary when it is usable). Null when no
  /// login is usable.
  static Future<LoginAccount?> resolve(AccountRepo accounts) async {
    final usable = await accounts.listUsable();
    final bound = current;
    for (final a in usable) {
      if (a.id == bound) return a;
    }
    return usable.firstOrNull;
  }
}

/// The request budget of one login, as the selector needs it.
@immutable
final class LoginBudget {
  /// Creates the snapshot.
  const LoginBudget({required this.tokens, this.pausedUntil});

  /// Tokens available now (fractional).
  final double tokens;

  /// When the pause of this login ends, or null when it is not paused.
  final DateTime? pausedUntil;

  /// Whether the login is paused at [now].
  bool isPaused(DateTime now) =>
      pausedUntil != null && now.isBefore(pausedUntil!);
}

/// Reads the budget of a login (the request governor in the app).
// ignore: one_member_abstracts, a port that tests replace.
abstract interface class LoginBudgets {
  /// The budget snapshot of [accountId].
  Future<LoginBudget> budgetOf(int accountId);
}

/// Chooses which login makes the next batch of Instagram calls (FR-88).
abstract interface class LoginSelector {
  /// The login for the next batch, or null when none may be used.
  ///
  /// [exclude] holds logins that already failed in this run. [preferredId] is
  /// the soft affinity (the login that last checked these targets).
  Future<LoginAccount?> pick({
    Set<int> exclude = const {},
    int? preferredId,
  });

  /// Remembers that [accountId] has just been used (least-recently-used
  /// tie-break).
  void markUsed(int accountId);
}

/// The default [LoginSelector]:
///
/// 1. Candidates are the usable logins (status `active`) not in `exclude`.
/// 2. The ones that are not paused are ranked by available tokens, most
///    first. The preferred login wins when it has at least as many tokens as
///    the best minus [affinitySlack]. Equal tokens: least recently used.
/// 3. When every candidate is paused, the first call of a run still gets the
///    primary-first candidate (so a single paused login behaves as it always
///    did: the governor answers "paused"); a retry gets null.
final class BudgetLoginSelector implements LoginSelector {
  /// Creates the selector.
  BudgetLoginSelector({
    required this._accounts,
    required this._budgets,
    required this._clock,
    this.affinitySlack = 3,
  });

  final AccountRepo _accounts;
  final LoginBudgets _budgets;
  final Clock _clock;

  /// How many tokens the preferred login may have less than the best one and
  /// still be chosen.
  final double affinitySlack;

  final Map<int, DateTime> _lastUsed = {};
  static const double _eps = 1e-6;

  @override
  void markUsed(int accountId) => _lastUsed[accountId] = _clock.now();

  @override
  Future<LoginAccount?> pick({
    Set<int> exclude = const {},
    int? preferredId,
  }) async {
    final candidates = [
      for (final a in await _accounts.listUsable())
        if (!exclude.contains(a.id)) a,
    ];
    if (candidates.isEmpty) return null;
    final now = _clock.now();
    final ready = <(LoginAccount, double)>[];
    for (final a in candidates) {
      LoginBudget budget;
      try {
        budget = await _budgets.budgetOf(a.id);
      } on Object {
        continue; // An unreadable budget is not a reason to use the login.
      }
      if (!budget.isPaused(now)) ready.add((a, budget.tokens));
    }
    if (ready.isEmpty) return exclude.isEmpty ? candidates.first : null;
    ready.sort((x, y) {
      final byTokens = y.$2.compareTo(x.$2);
      if ((x.$2 - y.$2).abs() > _eps && byTokens != 0) return byTokens;
      final byUse = _usedAt(x.$1).compareTo(_usedAt(y.$1));
      if (byUse != 0) return byUse;
      if (x.$1.isPrimary != y.$1.isPrimary) return x.$1.isPrimary ? -1 : 1;
      return x.$1.id.compareTo(y.$1.id);
    });
    final best = ready.first;
    if (preferredId != null) {
      for (final r in ready) {
        if (r.$1.id == preferredId && r.$2 >= best.$2 - affinitySlack) {
          return r.$1;
        }
      }
    }
    return best.$1;
  }

  DateTime _usedAt(LoginAccount a) =>
      _lastUsed[a.id] ??
      a.lastSuccessAt ??
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}
