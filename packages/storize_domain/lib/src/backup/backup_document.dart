import 'package:meta/meta.dart';
import 'package:storize_domain/src/entities/app_settings.dart';
import 'package:storize_model/storize_model.dart';

/// The settings a backup carries, by explicit allowlist (FR-86).
///
/// Only the keys in [allowedKeys] ever reach the file. Everything else in
/// [AppSettings] (app lock, onboarding, risk notice time, update-check time,
/// gallery location, background page mode) stays on the phone.
@immutable
final class BackupSettings {
  const BackupSettings._(this._values);

  /// Reads the allowlisted values of [s].
  factory BackupSettings.fromAppSettings(AppSettings s) => BackupSettings._(
    Map.unmodifiable(<String, Object?>{
      'storyIntervalMin': s.storyIntervalMin,
      'postIntervalMin': s.postIntervalMin,
      'wifiOnly': s.wifiOnly,
      'notifyStories': s.notifyStories,
      'notifyPosts': s.notifyPosts,
      'notifyLogin': s.notifyLogin,
      'notifyExpiring': s.notifyExpiring,
      'retentionDays': s.retentionDays,
      'themeMode': s.themeMode.name,
      'notificationMode': s.notificationMode.name,
      'summaryMinuteOfDay': s.summaryTime.minuteOfDay,
      'requestPace': s.requestPace.name,
    }),
  );

  /// Keeps the allowlisted keys of [raw] whose value has the right type and
  /// range. Unknown keys and bad values are dropped, never fatal.
  factory BackupSettings.parse(Map<String, Object?> raw) {
    final out = <String, Object?>{};
    for (final entry in raw.entries) {
      final check = _validators[entry.key];
      if (check != null && check(entry.value)) out[entry.key] = entry.value;
    }
    return BackupSettings._(Map.unmodifiable(out));
  }

  /// The keys a backup may contain, in file order.
  static const List<String> allowedKeys = [
    'storyIntervalMin',
    'postIntervalMin',
    'wifiOnly',
    'notifyStories',
    'notifyPosts',
    'notifyLogin',
    'notifyExpiring',
    'retentionDays',
    'themeMode',
    'notificationMode',
    'summaryMinuteOfDay',
    'requestPace',
  ];

  static bool _isBool(Object? v) => v is bool;

  static final Map<String, bool Function(Object?)> _validators = {
    'storyIntervalMin': (v) =>
        v is int && AppSettings.storyIntervalOptions.contains(v),
    'postIntervalMin': (v) =>
        v is int && AppSettings.postIntervalOptions.contains(v),
    'wifiOnly': _isBool,
    'notifyStories': _isBool,
    'notifyPosts': _isBool,
    'notifyLogin': _isBool,
    'notifyExpiring': _isBool,
    'retentionDays': (v) => v == null || (v is int && v > 0 && v <= 36500),
    'themeMode': (v) => AppThemeMode.values.any((e) => e.name == v),
    'notificationMode': (v) => NotificationMode.values.any((e) => e.name == v),
    'summaryMinuteOfDay': (v) => v is int && v >= 0 && v <= 1439,
    'requestPace': (v) => RequestPace.values.any((e) => e.name == v),
  };

  final Map<String, Object?> _values;

  /// The JSON form.
  Map<String, Object?> toJson() => _values;

  /// Whether the backup holds no settings.
  bool get isEmpty => _values.isEmpty;

  /// The keys whose backup value differs from [current].
  List<String> changedKeys(AppSettings current) {
    final now = BackupSettings.fromAppSettings(current)._values;
    return [
      for (final key in allowedKeys)
        if (_values.containsKey(key) && _values[key] != now[key]) key,
    ];
  }

  /// [current] with every value of this backup applied.
  AppSettings applyTo(AppSettings current) {
    var s = current;
    for (final MapEntry(:key, :value) in _values.entries) {
      s = switch (key) {
        'storyIntervalMin' => s.copyWith(storyIntervalMin: value! as int),
        'postIntervalMin' => s.copyWith(postIntervalMin: value! as int),
        'wifiOnly' => s.copyWith(wifiOnly: value! as bool),
        'notifyStories' => s.copyWith(notifyStories: value! as bool),
        'notifyPosts' => s.copyWith(notifyPosts: value! as bool),
        'notifyLogin' => s.copyWith(notifyLogin: value! as bool),
        'notifyExpiring' => s.copyWith(notifyExpiring: value! as bool),
        'retentionDays' => s.copyWith(retentionDays: value as int?),
        'themeMode' => s.copyWith(
          themeMode: AppThemeMode.values.byName(value! as String),
        ),
        'notificationMode' => s.copyWith(
          notificationMode: NotificationMode.values.byName(value! as String),
        ),
        'summaryMinuteOfDay' => s.copyWith(
          summaryTime: SummaryTime.fromMinuteOfDay(value! as int),
        ),
        'requestPace' => s.copyWith(
          requestPace: RequestPace.values.byName(value! as String),
        ),
        _ => s,
      };
    }
    return s;
  }
}

/// One tracked account in a backup. Username and options only: no remote
/// user ID, note, picture, history or check state.
@immutable
final class BackupTarget {
  /// Creates an entry. [username] must already be canonical.
  const BackupTarget({
    required this.username,
    required this.category,
    this.paused = false,
    this.trackStories = true,
    this.trackPosts = true,
    this.trackReels = true,
    this.highlights = false,
    this.historyRange = HistoryRange.none,
    this.historySince,
    this.cadence = CheckCadence.auto,
    this.retentionDays,
  });

  /// The keys of one entry in the file, in file order.
  static const List<String> allowedKeys = [
    'username',
    'category',
    'paused',
    'trackStories',
    'trackPosts',
    'trackReels',
    'highlights',
    'historyRange',
    'historySince',
    'cadence',
    'retentionDays',
  ];

  /// Canonical lower-case username.
  final String username;

  /// The consent category.
  final TargetCategory category;

  /// Whether checks were paused.
  final bool paused;

  /// Track stories.
  final bool trackStories;

  /// Track posts.
  final bool trackPosts;

  /// Track reels.
  final bool trackReels;

  /// Track highlights.
  final bool highlights;

  /// How far back post history reaches.
  final HistoryRange historyRange;

  /// Start of history when [historyRange] is `since` (UTC).
  final DateTime? historySince;

  /// Per-account check frequency.
  final CheckCadence cadence;

  /// Per-account "keep last N days", or null for the global setting.
  final int? retentionDays;

  /// The JSON form.
  Map<String, Object?> toJson() => {
    'username': username,
    'category': category.dbValue,
    'paused': paused,
    'trackStories': trackStories,
    'trackPosts': trackPosts,
    'trackReels': trackReels,
    'highlights': highlights,
    'historyRange': historyRange.dbValue,
    'historySince': historySince?.toUtc().toIso8601String(),
    'cadence': cadence.dbValue,
    'retentionDays': retentionDays,
  };
}

/// A whole backup file (FR-86).
@immutable
final class BackupDocument {
  /// Creates a document.
  const BackupDocument({
    required this.exportedAt,
    required this.appVersion,
    required this.targets,
    required this.settings,
  });

  /// The `format` marker of the file.
  static const String format = 'storize-backup';

  /// The newest version this build reads and writes.
  static const int currentVersion = 1;

  /// The top-level keys of the file.
  static const List<String> allowedKeys = [
    'format',
    'version',
    'exportedAt',
    'appVersion',
    'targets',
    'settings',
  ];

  /// When the file was made (UTC).
  final DateTime exportedAt;

  /// The app version that made it.
  final String appVersion;

  /// The accounts.
  final List<BackupTarget> targets;

  /// The allowlisted settings.
  final BackupSettings settings;
}
