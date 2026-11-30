import 'package:drift/drift.dart';
import 'package:storize_data/db/storize_database.dart';
import 'package:storize_data/db/tables.dart';
import 'package:storize_domain/storize_domain.dart' show TooManyLoginsException;
import 'package:storize_model/storize_model.dart';

part 'account_dao.g.dart';

/// Raw queries for `login_account`.
@DriftAccessor(tables: [LoginAccounts])
class AccountDao extends DatabaseAccessor<StorizeDatabase>
    with _$AccountDaoMixin {
  AccountDao(super.attachedDatabase);

  /// Primary first; with no flagged row the newest connection leads.
  SimpleSelectStatement<$LoginAccountsTable, LoginAccountRow> _primaryFirst() =>
      select(loginAccounts)..orderBy([
        (a) => OrderingTerm.desc(a.isPrimary),
        (a) => OrderingTerm.desc(a.connectedAt),
        (a) => OrderingTerm.desc(a.id),
      ]);

  /// Primary first, then oldest connection first (a stable list order).
  SimpleSelectStatement<$LoginAccountsTable, LoginAccountRow> _listOrder() =>
      select(loginAccounts)..orderBy([
        (a) => OrderingTerm.desc(a.isPrimary),
        (a) => OrderingTerm.asc(a.connectedAt),
        (a) => OrderingTerm.asc(a.id),
      ]);

  /// The primary account (T-071).
  Stream<LoginAccountRow?> watchPrimary() =>
      (_primaryFirst()..limit(1)).watchSingleOrNull();

  /// One-shot version of [watchPrimary].
  Future<LoginAccountRow?> getPrimary() =>
      (_primaryFirst()..limit(1)).getSingleOrNull();

  /// Every account, primary first.
  Stream<List<LoginAccountRow>> watchAll() => _listOrder().watch();

  /// One-shot version of [watchAll].
  Future<List<LoginAccountRow>> getAll() => _listOrder().get();

  /// The account with [id], or null.
  Future<LoginAccountRow?> getById(int id) =>
      (select(loginAccounts)..where((a) => a.id.equals(id))).getSingleOrNull();

  /// Inserts the account, or updates the row with the same `remote_user_id`
  /// (keeping its id and its primary flag). The first account becomes the
  /// primary. Returns the stored row. Throws [TooManyLoginsException] when a
  /// new row would be the fourth.
  Future<LoginAccountRow> upsert(LoginAccountsCompanion account) =>
      transaction(() async {
        final existing =
            await (select(
                  loginAccounts,
                )..where(
                  (a) => a.remoteUserId.equals(account.remoteUserId.value),
                ))
                .getSingleOrNull();
        if (existing == null) {
          final count = await loginAccounts.count().getSingle();
          if (count >= TooManyLoginsException.maxLogins) {
            throw const TooManyLoginsException();
          }
        }
        await into(loginAccounts).insert(
          account,
          onConflict: DoUpdate(
            (_) => account,
            target: [loginAccounts.remoteUserId],
          ),
        );
        final stored =
            await (select(loginAccounts)..where(
                  (a) => a.remoteUserId.equals(account.remoteUserId.value),
                ))
                .getSingle();
        final anyPrimary =
            await (select(loginAccounts)
                  ..where((a) => a.isPrimary.equals(true))
                  ..limit(1))
                .getSingleOrNull();
        if (anyPrimary == null) {
          await _setPrimary(stored.id);
          return stored.copyWith(isPrimary: true);
        }
        return stored;
      });

  Future<void> _setPrimary(int id) async {
    await (update(loginAccounts)..where((a) => a.id.equals(id).not())).write(
      const LoginAccountsCompanion(isPrimary: Value(false)),
    );
    await (update(loginAccounts)..where((a) => a.id.equals(id))).write(
      const LoginAccountsCompanion(isPrimary: Value(true)),
    );
  }

  /// Makes [id] the only primary. Returns false when it does not exist.
  Future<bool> setPrimary(int id) => transaction(() async {
    if (await getById(id) == null) return false;
    await _setPrimary(id);
    return true;
  });

  /// Deletes the account; when it was primary the next usable (else the
  /// first remaining) account becomes primary. Targets keep existing.
  Future<void> remove(int id) => transaction(() async {
    final row = await getById(id);
    if (row == null) return;
    await deleteById(id);
    if (!row.isPrimary) return;
    final rest = await getAll();
    if (rest.isEmpty) return;
    final next = rest.firstWhere(
      (a) => a.status == AccountStatus.active,
      orElse: () => rest.first,
    );
    await _setPrimary(next.id);
  });

  /// Sets the status and reason (a null [reason] clears it). A null
  /// [lastSuccessAt] leaves the stored value alone. Returns rows changed.
  Future<int> setStatus(
    int id,
    AccountStatus status, {
    String? reason,
    DateTime? lastSuccessAt,
  }) => (update(loginAccounts)..where((a) => a.id.equals(id))).write(
    LoginAccountsCompanion(
      status: Value(status),
      statusReason: Value(reason),
      lastSuccessAt: lastSuccessAt == null
          ? const Value.absent()
          : Value(lastSuccessAt),
    ),
  );

  /// Deletes the account. Targets keep existing with a null
  /// `login_account_id` (FK `SET NULL`).
  Future<int> deleteById(int id) =>
      (delete(loginAccounts)..where((a) => a.id.equals(id))).go();
}
