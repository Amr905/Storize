import 'package:storize_domain/src/entities/login_account.dart';
import 'package:storize_model/storize_model.dart';

/// Access to the logged-in accounts (table `login_account`).
///
/// FR-88: up to three logins (`TooManyLoginsException.maxLogins`). Exactly
/// one is the **primary** (interactive actions); the **usable** ones (status
/// `active`) share the background checks. Every caller must pick one of the
/// two on purpose: [getPrimary] for what the user does right now,
/// [listUsable] for scheduled work.
abstract interface class AccountRepo {
  /// Emits the primary account now and after every change, or null if none.
  Stream<LoginAccount?> watchActive();

  /// Emits every login (primary first) now and after every change.
  Stream<List<LoginAccount>> watchAll();

  /// The primary login for interactive actions, or null.
  ///
  /// It is returned whatever its status is: an interactive action on a
  /// logged-out primary must say so.
  Future<LoginAccount?> getPrimary();

  /// Every login, primary first, then by connection time.
  Future<List<LoginAccount>> list();

  /// The logins background work may use: status `active`, primary first.
  /// (A rate-limit pause lives in the governor, not here.)
  Future<List<LoginAccount>> listUsable();

  /// The login with [id], or null.
  Future<LoginAccount?> getById(int id);

  /// Inserts the account, or updates the row with the same `remoteUserId`
  /// (which is unique). An update never changes the primary flag. The first
  /// login ever stored becomes primary. Returns the stored row with its ID.
  ///
  /// Throws `TooManyLoginsException` when inserting would exceed the limit.
  Future<LoginAccount> upsert(LoginAccount account);

  /// Makes [id] the only primary login.
  ///
  /// Throws [StateError] when the account does not exist.
  Future<void> setPrimary(int id);

  /// Deletes the login. When it was primary, the next usable login (else the
  /// next login) becomes primary. Targets keep existing.
  Future<void> remove(int id);

  /// Sets the status and its reason (null clears it). When [lastSuccessAt] is
  /// given it is stored too.
  ///
  /// Throws [StateError] when the account does not exist.
  Future<void> setStatus(
    int id,
    AccountStatus status, {
    String? reason,
    DateTime? lastSuccessAt,
  });
}
