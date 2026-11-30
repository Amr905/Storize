import 'package:storize_domain/storize_domain.dart';
import 'package:storize_instagram/governor/governor.dart';

/// [LoginBudgets] over the request governor: each login's own bucket and
/// pause (FR-88). A snapshot; the governor still gates every call.
final class GovernorLoginBudgets implements LoginBudgets {
  /// Creates the adapter.
  const GovernorLoginBudgets(this._governor);

  final RequestGovernor _governor;

  @override
  Future<LoginBudget> budgetOf(int accountId) async => LoginBudget(
    tokens: await _governor.remainingTokens(accountId),
    pausedUntil: await _governor.pausedUntil(accountId),
  );
}
