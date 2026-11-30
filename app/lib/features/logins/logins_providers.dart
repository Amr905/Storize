import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:storize_app/core/providers.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

/// Every Instagram login, primary first. One repo subscription.
final loginsStreamProvider = StreamProvider<List<LoginAccount>>(
  (ref) => ref.watch(accountRepoProvider).watchAll(),
);

/// The write actions of the logins screen (FR-88).
final loginActionsProvider = Provider<LoginActions>(LoginActions.new);

/// Make primary, log out, remove.
class LoginActions {
  /// Creates the actions on [_ref].
  LoginActions(this._ref);

  final Ref _ref;

  /// Makes [id] the login that interactive actions use.
  Future<void> makePrimary(int id) =>
      _ref.read(accountRepoProvider).setPrimary(id);

  /// Logs out login [id] only: marks it logged out, removes its vault entry
  /// (the discovery store follows the vault), promotes the next usable login
  /// when [id] was primary, and stops the schedules only when no usable login
  /// is left. Every other login, its vault entry and its governor state stay.
  ///
  /// The order is fail-safe (as for the single login before): if the status
  /// write fails nothing has changed; if the session clear fails, a session
  /// lingers under a logged-out login that nothing uses.
  ///
  /// The login's request budget and pause are kept on purpose: logging out
  /// and in again must not hand out a fresh budget.
  Future<void> logOut(int id) async {
    final accounts = _ref.read(accountRepoProvider);
    final account = await accounts.getById(id);
    if (account == null) return;
    await accounts.setStatus(id, AccountStatus.loggedOut);
    await _ref.read(sessionStoreProvider).clear(id);
    if (account.isPrimary) await _promoteNext(excluding: id);
    if ((await accounts.listUsable()).isEmpty) {
      await _ref.read(schedulerProvider).cancelAll();
    }
  }

  /// Removes login [id] from the list (a logged-out one, to free a slot).
  /// A login that still has a session is logged out first.
  Future<void> remove(int id) async {
    final accounts = _ref.read(accountRepoProvider);
    final account = await accounts.getById(id);
    if (account == null) return;
    if (account.status != AccountStatus.loggedOut) await logOut(id);
    await accounts.remove(id);
  }

  Future<void> _promoteNext({required int excluding}) async {
    final accounts = _ref.read(accountRepoProvider);
    for (final a in await accounts.listUsable()) {
      if (a.id == excluding) continue;
      await accounts.setPrimary(a.id);
      return;
    }
  }
}
