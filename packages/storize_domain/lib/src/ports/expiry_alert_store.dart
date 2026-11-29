import 'package:meta/meta.dart';

/// What was alerted for one target (FR-82): the story set and the time.
@immutable
final class ExpiryAlertRecord {
  /// Creates a record. [contentIds] is copied.
  ExpiryAlertRecord({required Set<int> contentIds, required this.alertedAt})
    : contentIds = Set<int>.unmodifiable(contentIds);

  /// The content ids the alert covered.
  final Set<int> contentIds;

  /// When the alert was sent (UTC).
  final DateTime alertedAt;

  @override
  bool operator ==(Object other) =>
      other is ExpiryAlertRecord &&
      other.alertedAt == alertedAt &&
      other.contentIds.length == contentIds.length &&
      other.contentIds.containsAll(contentIds);

  @override
  int get hashCode => Object.hash(alertedAt, contentIds.length);

  @override
  String toString() =>
      'ExpiryAlertRecord(count: ${contentIds.length}, at: $alertedAt)';
}

/// Remembers which story sets were already alerted, per target (FR-82), so a
/// set never alerts twice. Holds ids and times only. Never throws on a
/// missing or damaged value: that reads as "nothing alerted".
abstract interface class ExpiryAlertStore {
  /// The records, by target id.
  Future<Map<int, ExpiryAlertRecord>> load();

  /// Replaces all records with [records].
  Future<void> save(Map<int, ExpiryAlertRecord> records);
}
