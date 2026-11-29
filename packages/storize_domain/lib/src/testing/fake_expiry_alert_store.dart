import 'package:storize_domain/src/ports/expiry_alert_store.dart';

/// An in-memory [ExpiryAlertStore].
final class FakeExpiryAlertStore implements ExpiryAlertStore {
  /// The stored records, by target id. Tests may read and fill it.
  final Map<int, ExpiryAlertRecord> records = {};

  @override
  Future<Map<int, ExpiryAlertRecord>> load() async => Map.of(records);

  @override
  Future<void> save(Map<int, ExpiryAlertRecord> next) async {
    records
      ..clear()
      ..addAll(next);
  }
}
