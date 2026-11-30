import 'package:meta/meta.dart';
import 'package:storize_domain/src/repos/storage_repo.dart';

/// Space used per account, biggest first (FR-85).
@immutable
final class AccountStorageReport {
  /// Creates a report. [accounts] is copied.
  AccountStorageReport(List<TargetStorageUsage> accounts)
    : accounts = List.unmodifiable(accounts);

  /// Accounts with saved files, by bytes descending, then item count
  /// descending, then ID.
  final List<TargetStorageUsage> accounts;

  /// Bytes of all accounts.
  int get totalBytes => accounts.fold(0, (a, u) => a + u.bytes);

  /// Items of all accounts.
  int get totalItems => accounts.fold(0, (a, u) => a + u.items);

  /// The largest account's bytes (0 when empty): the 100% of the bars.
  int get maxBytes => accounts.isEmpty ? 0 : accounts.first.bytes;

  /// [bytes] relative to the largest account, from 0 to 1.
  double fractionOf(int bytes) => maxBytes <= 0 ? 0 : bytes / maxBytes;
}

/// Reads the saved bytes and item count per account, sorted.
///
/// Private profile pictures of the profile history are not counted: their
/// sizes are not stored.
final class ComputeAccountStorage {
  /// Creates the use case.
  ComputeAccountStorage(this._storage);

  final StorageRepo _storage;

  /// Builds the report.
  Future<AccountStorageReport> call() async {
    final rows = await _storage.usageByTarget();
    final sorted = rows.toList()
      ..sort((a, b) {
        final byBytes = b.bytes.compareTo(a.bytes);
        if (byBytes != 0) return byBytes;
        final byItems = b.items.compareTo(a.items);
        return byItems != 0 ? byItems : a.targetId.compareTo(b.targetId);
      });
    return AccountStorageReport(sorted);
  }
}
