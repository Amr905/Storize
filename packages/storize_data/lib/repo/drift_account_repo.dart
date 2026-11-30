import 'package:drift/drift.dart';
import 'package:storize_data/db/db.dart';
import 'package:storize_data/repo/repo_support.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

/// [AccountRepo] over [AccountDao].
final class DriftAccountRepo implements AccountRepo {
  /// Creates the repo over [db].
  DriftAccountRepo(StorizeDatabase db) : _dao = db.accountDao;

  final AccountDao _dao;

  @override
  Stream<LoginAccount?> watchActive() => freshStream(
    _dao.watchPrimary().map((row) => row == null ? null : _toAccount(row)),
  );

  @override
  Stream<List<LoginAccount>> watchAll() =>
      freshStream(_dao.watchAll().map((rows) => rows.map(_toAccount).toList()));

  @override
  Future<LoginAccount?> getPrimary() async {
    final row = await _dao.getPrimary();
    return row == null ? null : _toAccount(row);
  }

  @override
  Future<List<LoginAccount>> list() async =>
      (await _dao.getAll()).map(_toAccount).toList();

  @override
  Future<List<LoginAccount>> listUsable() async => [
    for (final a in await list())
      if (a.status == AccountStatus.active) a,
  ];

  @override
  Future<LoginAccount?> getById(int id) async {
    final row = await _dao.getById(id);
    return row == null ? null : _toAccount(row);
  }

  @override
  Future<void> setPrimary(int id) async {
    if (!await _dao.setPrimary(id)) {
      throw StateError('No login account with id $id');
    }
  }

  @override
  Future<void> remove(int id) => _dao.remove(id);

  @override
  Future<LoginAccount> upsert(LoginAccount account) async => _toAccount(
    await _dao.upsert(
      LoginAccountsCompanion(
        platform: Value(account.platform),
        remoteUserId: Value(account.remoteUserId),
        username: Value(account.username),
        status: Value(account.status),
        statusReason: Value(account.statusReason),
        connectedAt: Value(account.connectedAt),
        lastSuccessAt: Value(account.lastSuccessAt),
        userAgent: Value(account.userAgent),
      ),
    ),
  );

  @override
  Future<void> setStatus(
    int id,
    AccountStatus status, {
    String? reason,
    DateTime? lastSuccessAt,
  }) async {
    final rows = await _dao.setStatus(
      id,
      status,
      reason: reason,
      lastSuccessAt: lastSuccessAt,
    );
    requireRowChanged(rows, 'login account', id);
  }
}

LoginAccount _toAccount(LoginAccountRow r) => LoginAccount(
  id: r.id,
  platform: r.platform,
  remoteUserId: r.remoteUserId,
  username: r.username,
  status: r.status,
  statusReason: r.statusReason,
  connectedAt: r.connectedAt,
  lastSuccessAt: r.lastSuccessAt,
  userAgent: r.userAgent,
  isPrimary: r.isPrimary,
);
