import 'package:storize_domain/src/entities/login_account.dart';
import 'package:storize_domain/src/exceptions.dart';
import 'package:storize_domain/src/repos/account_repo.dart';
import 'package:storize_domain/src/testing/change_feed.dart';
import 'package:storize_model/storize_model.dart';

/// An in-memory [AccountRepo] with the UNIQUE `remoteUserId` rule, the
/// three-login limit and the single primary.
final class FakeAccountRepo implements AccountRepo {
  final Map<int, LoginAccount> _rows = {};
  final ChangeFeed _feed = ChangeFeed();
  int _nextId = 1;

  List<LoginAccount> _sorted() {
    final all = _rows.values.toList()
      ..sort((a, b) {
        if (a.isPrimary != b.isPrimary) return a.isPrimary ? -1 : 1;
        final c = a.connectedAt.compareTo(b.connectedAt);
        return c != 0 ? c : a.id.compareTo(b.id);
      });
    return all;
  }

  LoginAccount? _primary() {
    final all = _sorted();
    if (all.isEmpty) return null;
    if (all.first.isPrimary) return all.first;
    // No flagged row: the newest connection counts as primary.
    return all.reduce(
      (a, b) =>
          b.connectedAt.isAfter(a.connectedAt) ||
              (b.connectedAt == a.connectedAt && b.id > a.id)
          ? b
          : a,
    );
  }

  @override
  Stream<LoginAccount?> watchActive() => _feed.watch(_primary);

  @override
  Stream<List<LoginAccount>> watchAll() => _feed.watch(_sorted);

  @override
  Future<LoginAccount?> getPrimary() async => _primary();

  @override
  Future<List<LoginAccount>> list() async => _sorted();

  @override
  Future<List<LoginAccount>> listUsable() async => [
    for (final a in _sorted())
      if (a.status == AccountStatus.active) a,
  ];

  @override
  Future<LoginAccount?> getById(int id) async => _rows[id];

  @override
  Future<LoginAccount> upsert(LoginAccount account) async {
    final existing = _rows.values
        .where((a) => a.remoteUserId == account.remoteUserId)
        .firstOrNull;
    if (existing == null && _rows.length >= TooManyLoginsException.maxLogins) {
      throw const TooManyLoginsException();
    }
    final stored = account.copyWith(
      id: existing?.id ?? _nextId++,
      isPrimary: existing?.isPrimary ?? _rows.isEmpty,
    );
    _rows[stored.id] = stored;
    _feed.notify();
    return stored;
  }

  @override
  Future<void> setPrimary(int id) async {
    if (!_rows.containsKey(id)) {
      throw StateError('No login account with id $id');
    }
    for (final e in _rows.entries.toList()) {
      _rows[e.key] = e.value.copyWith(isPrimary: e.key == id);
    }
    _feed.notify();
  }

  @override
  Future<void> remove(int id) async {
    final gone = _rows.remove(id);
    if (gone == null) return;
    if (gone.isPrimary && _rows.isNotEmpty) {
      final rest = _sorted();
      final next = rest.firstWhere(
        (a) => a.status == AccountStatus.active,
        orElse: () => rest.first,
      );
      _rows[next.id] = next.copyWith(isPrimary: true);
    }
    _feed.notify();
  }

  @override
  Future<void> setStatus(
    int id,
    AccountStatus status, {
    String? reason,
    DateTime? lastSuccessAt,
  }) async {
    final row = _rows[id];
    if (row == null) throw StateError('No login account with id $id');
    _rows[id] = row.copyWith(
      status: status,
      statusReason: reason,
      lastSuccessAt: lastSuccessAt ?? row.lastSuccessAt,
    );
    _feed.notify();
  }
}
