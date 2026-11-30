import 'package:storize_domain/storize_domain.dart';
import 'package:storize_instagram/governor/governor.dart';

/// [SpareBudget] over the request governor (FR-84): there is room for one
/// more optional request when a usable login's bucket holds one request plus
/// the interactive reserve and that login is not paused. A snapshot: another
/// isolate may use tokens right after, and the governor itself still decides
/// when the request runs.
final class GovernorSpareBudget implements SpareBudget {
  /// Creates the check over the usable logins of [_accounts].
  GovernorSpareBudget({required this._governor, required this._accounts});

  final RequestGovernor _governor;
  final AccountRepo _accounts;

  @override
  Future<bool> hasSpare() async {
    final config = _governor.config;
    final need = config.weightOf(RequestCost.api) + config.interactiveReserve;
    // Optional work runs on whichever login has room (FR-88).
    for (final account in await _accounts.listUsable()) {
      if (await _governor.isPaused(account.id)) continue;
      if ((await _governor.remainingTokens(account.id)) >= need) return true;
    }
    return false;
  }
}
