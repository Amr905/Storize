import 'package:storize_domain/storize_domain.dart';
import 'package:storize_instagram/governor/governor.dart';

/// [SpareBudget] over the request governor (FR-84): there is room for one
/// more optional request when the bucket holds one request plus the
/// interactive reserve, and Instagram is not paused. A snapshot: another
/// isolate may use tokens right after, and the governor itself still decides
/// when the request runs.
final class GovernorSpareBudget implements SpareBudget {
  /// Creates the check for the active account of [_accounts].
  GovernorSpareBudget({required this._governor, required this._accounts});

  final RequestGovernor _governor;
  final AccountRepo _accounts;

  @override
  Future<bool> hasSpare() async {
    final account = await _accounts.getActive();
    if (account == null) return false;
    if (await _governor.isPaused(account.id)) return false;
    final config = _governor.config;
    final need = config.weightOf(RequestCost.api) + config.interactiveReserve;
    return (await _governor.remainingTokens(account.id)) >= need;
  }
}
