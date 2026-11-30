import 'dart:async';

import 'package:flutter/services.dart' show appFlavor;
import 'package:flutter_riverpod/misc.dart';
import 'package:storize_app/background/background_router.dart'
    show checkLeaseFor;
import 'package:storize_app/background/move_notifier.dart';
import 'package:storize_app/core/check_lease.dart';
import 'package:storize_app/core/composition.dart';
import 'package:storize_app/core/discovery_secure_store.dart';
import 'package:storize_app/core/foreground_check_now.dart';
import 'package:storize_app/core/foreground_db_refresher.dart';
import 'package:storize_app/core/gates.dart';
import 'package:storize_app/core/providers.dart';
import 'package:storize_app/core/thumbnail_maker.dart';
import 'package:storize_app/features/backup/backup_file_gateway.dart';
import 'package:storize_app/features/health/health_providers.dart';
import 'package:storize_app/features/library/library_services.dart';
import 'package:storize_app/features/link/link_providers.dart';
import 'package:storize_app/features/lock/biometric_auth.dart';
import 'package:storize_app/features/lock/lock_controller.dart';
import 'package:storize_app/features/onboarding/onboarding_providers.dart';
import 'package:storize_app/features/onboarding/setup_ops.dart';
import 'package:storize_app/features/preview/preview_providers.dart';
import 'package:storize_app/features/settings/settings_providers.dart';
import 'package:storize_app/features/targets/targets_providers.dart';
import 'package:storize_app/features/viewer/story_providers.dart';
import 'package:storize_app/notifications/flutter_local_notifications_port.dart';
import 'package:storize_app/notifications/notification_lookups.dart';
import 'package:storize_app/notifications/notification_service.dart';
import 'package:storize_data/db/storize_database.dart';
import 'package:storize_data/files/files.dart';
import 'package:storize_data/log/log.dart';
import 'package:storize_data/repo/repo.dart';
import 'package:storize_data/scheduler/scheduler.dart';
import 'package:storize_data/security/security.dart';
import 'package:storize_data/settings/settings.dart';
import 'package:storize_data/update/update.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_instagram/direct/direct.dart';
import 'package:storize_instagram/media/media.dart';
import 'package:storize_instagram/page/webview.dart';
import 'package:storize_instagram/platform/platform.dart';
import 'package:storize_platform_android/storize_platform_android.dart';

/// The running app version, for the update check. Set with
/// `--dart-define=STORIZE_VERSION=x.y.z` in release builds; the default
/// matches `app/pubspec.yaml` (no package-info dependency is added).
const String appVersion = String.fromEnvironment(
  'STORIZE_VERSION',
  defaultValue: '0.1.0',
);

/// The [SeenBreakerStore] in shared preferences, so the foreground and the
/// background isolate (and later processes) see one breaker. The value is a
/// bool only: no id, URL or name.
final class SharedPrefsSeenBreakerStore implements SeenBreakerStore {
  /// Creates the store over [flag].
  SharedPrefsSeenBreakerStore([SharedPrefsFlag? flag])
    : _flag = flag ?? SharedPrefsFlag(key);

  /// The preference key.
  static const String key = 'storize.seenBreakerTripped';

  final SharedPrefsFlag _flag;

  @override
  Future<bool> isTripped() => _flag.get();

  @override
  Future<void> markTripped() => _flag.set();

  @override
  Future<void> clear() => _flag.clear();
}

/// Builds the real parts and the composition of one isolate.
///
/// Call it after the Flutter binding is initialised and, in a background
/// isolate, after `DartPluginRegistrant.ensureInitialized()`.
Future<AppComposition> composeProduction({
  required bool background,
  required StorizeDiagnostics diagnostics,
}) async {
  final db = StorizeDatabase.open();
  // Open it now, so a failed open or migration (e.g. `DatabaseTooNew`, a
  // database from a newer build) reaches the start-up error screen instead of
  // failing later inside an unawaited step.
  try {
    await db.customSelect('SELECT 1').get();
  } on Object {
    await db.close();
    rethrow;
  }
  final plugin = StorizePlatformAndroid();
  final updateChecker = UpdateChecker();
  final scheduler = WorkmanagerScheduler(
    PluginWorkmanagerClient(),
    log: diagnostics.log,
  );
  final accounts = DriftAccountRepo(db);
  final privateFiles = PrivateFiles.pathProvider();
  final gallery = PluginGalleryStore(plugin, private: privateFiles);
  final settings = SharedPrefsSettingsRepo();
  final notificationPort = FlutterLocalNotificationsPort();
  final notifications = NotificationService(
    port: notificationPort,
    settings: settings,
    lookups: RepoNotificationLookups(
      targets: DriftTargetRepo(db),
      content: DriftContentRepo(db),
    ),
    log: diagnostics.log,
  );
  // Never throws; channels exist before the first notification.
  await notifications.initialize();
  // Page discovery lives in secure storage like the cookies, and goes with
  // the session on logout (T-045).
  final discoveryStore = SecureStorageDiscoveryStore(
    SecureStorageSessionStore.defaultStorage(),
  );
  final parts = CompositionParts(
    db: db,
    settings: settings,
    discoveryStore: discoveryStore,
    sessions: DiscoveryClearingSessionStore(
      SecureStorageSessionStore(
        SecureStorageSessionStore.defaultStorage(),
        onUnreadable: markLoggedOutOnUnreadable(accounts),
      ),
      discoveryStore,
    ),
    gallery: gallery,
    findExisting: gallery.findExisting,
    // Both kinds of reference: a gallery URI or a private `file://` path.
    fullPhotoReader: gallery.readBytes,
    thumbnailMaker: FlutterThumbnailMaker(
      imageThumbnail: (uri, maxSize) => uri.startsWith('file:')
          ? plugin.imageThumbnail(
              path: Uri.parse(uri).toFilePath(),
              maxSize: maxSize,
            )
          : plugin.imageThumbnail(uri: uri, maxSize: maxSize),
      readBytes: gallery.readBytes,
      videoFrame: (uri, maxSize) => uri.startsWith('file:')
          ? plugin.videoThumbnail(
              path: Uri.parse(uri).toFilePath(),
              maxSize: maxSize,
            )
          : plugin.videoThumbnail(uri: uri, maxSize: maxSize),
    ),
    share: PlatformShareService(plugin),
    backupFiles: PlatformBackupFileGateway(plugin),
    moveState: SharedPrefsMoveStateStore(),
    expiryAlerts: SharedPrefsExpiryAlertStore(),
    profilePictures: PrivateProfilePictures(privateFiles),
    hasher: PluginContentHasher(plugin, privateFiles),
    moveScheduler: scheduler,
    moveNotifier: NotificationMoveNotifier(
      port: notificationPort,
      clock: const SystemClock(),
      log: diagnostics.log,
    ),
    cache: FileMediaCache.pathProvider(),
    storage: PluginStorageInfo(plugin),
    igHttp: DartIoHttp(),
    cdnHttp: DartIoCdnHttp(),
    pageDriver: const InAppPageDriver(),
    inPageScript: loadInPageSource,
    inPageInBackground: InPageBackgroundSetting().get,
    // Only the dev flavor may use the debug "no limit" check.
    // ignore: avoid_redundant_argument_values, flavor is a build-time value.
    allowUnmetered: appFlavor == 'dev',
    hookSource: loadHookSource,
    seenStore: SharedPrefsSeenBreakerStore(),
    log: diagnostics.log,
    crashMarker: diagnostics.marker,
    notifications: notifications,
    setupOps: productionSetupOps(plugin),
    scheduler: scheduler,
    enqueuer: scheduler,
    updateChecker: updateChecker,
    currentVersion: appVersion,
    pins: PinVault(SecureStorageSessionStore.defaultStorage()),
    biometric: LocalAuthBiometric(),
    closers: [db.close, () async => updateChecker.close()],
  );
  return AppComposition.assemble(parts, background: background);
}

/// Maps the plugin's answer to the onboarding outcome.
PermissionOutcome _outcome(PermissionStatus status) => switch (status) {
  PermissionStatus.granted => PermissionOutcome.granted,
  PermissionStatus.denied => PermissionOutcome.denied,
  PermissionStatus.permanentlyDenied => PermissionOutcome.permanentlyDenied,
};

/// The onboarding device operations over [plugin]. Only the two permissions
/// the plugin allowlists are ever asked about.
SetupOps productionSetupOps(StorizePlatformAndroid plugin) => PlatformSetupOps(
  platform: plugin,
  notificationsAllowed: () => plugin.checkPermission('POST_NOTIFICATIONS'),
  requestNotifications: () async =>
      _outcome(await plugin.requestPermission('POST_NOTIFICATIONS')),
  sdkInt: plugin.sdkInt,
  storageGranted: () => plugin.checkPermission('WRITE_EXTERNAL_STORAGE'),
  requestStorage: () async =>
      _outcome(await plugin.requestPermission('WRITE_EXTERNAL_STORAGE')),
  openAppSettings: () async {
    await plugin.openAppSettings();
  },
);

/// The foreground "Check now" of [c] (T-061): the real `RunCheck` and the
/// downloads, in this isolate, instead of only queueing a background task.
/// The unmetered variant is the dev-only "no limit" check. Both share one
/// lease holder, so they never run at the same time.
ForegroundCheckNowAction foregroundCheckNowFor(
  AppComposition c, {
  bool unmetered = false,
}) => ForegroundCheckNowAction(
  runCheck: c.runCheck.call,
  download: ({required policy, required onlyContentIds}) =>
      c.downloadPending.run(policy: policy, onlyContentIds: onlyContentIds),
  lease: _foregroundLeases[c] ??= checkLeaseFor(c),
  scheduler: c.scheduler,
  closeInPage: c.platform.closeInPage,
  log: c.log,
  unmetered: unmetered,
);

/// The FR-82 expiry watch on app open and resume: reads the database only and
/// shows the new alerts. Best effort: it never throws.
Future<void> _watchExpiry(AppComposition c) async {
  try {
    final result = await c.expiryWatch?.run();
    if (result == null || result.alerts.isEmpty) return;
    await c.parts.notifications?.expiringStories(result.alerts);
  } on Object {
    // The next task or resume tries again.
  }
}

final Expando<CheckLease> _foregroundLeases = Expando<CheckLease>();

/// The provider overrides that connect the app to [c].
///
/// The app-lock test bypass is deliberately not overridden: it stays at its
/// default (`false`), so the lock gate always applies.
List<Override> appOverrides(AppComposition c) => [
  dbRefreshProvider.overrideWithValue(c.parts.db.refreshFromDisk),
  // The foreground hook runs at app open and on every resume: it also looks
  // up the targets added while Instagram was limited (FR-73). Best effort.
  discoveryRefreshProvider.overrideWithValue(() async {
    try {
      await c.resolvePendingTargets.run();
    } on Object {
      // The next resume or check task tries again.
    }
    return c.discoveryRefresher?.refresh();
  }),
  expiryCheckProvider.overrideWithValue(() => _watchExpiry(c)),
  targetRepoProvider.overrideWithValue(c.targets),
  contentRepoProvider.overrideWithValue(c.content),
  accountRepoProvider.overrideWithValue(c.accounts),
  activityRepoProvider.overrideWithValue(c.activity),
  checkRunRepoProvider.overrideWithValue(c.checkRuns),
  settingsRepoProvider.overrideWithValue(c.settings),
  governorLeaseRepoProvider.overrideWithValue(c.leases),
  healthReadModelProvider.overrideWithValue(
    DriftHealthReadModel(c.parts.db, clock: c.clock, settingsRepo: c.settings),
  ),
  contentPlatformProvider.overrideWithValue(c.platform),
  schedulerProvider.overrideWithValue(c.scheduler),
  scheduleReapplyProvider.overrideWithValue(c.reapplySchedule),
  allowUnmeteredProvider.overrideWithValue(c.parts.allowUnmetered),
  backfillHistoryProvider.overrideWithValue(c.backfillHistory),
  syncHighlightsProvider.overrideWithValue(c.syncHighlights),
  previewProfileProvider.overrideWithValue(c.previewProfile),
  savePreviewItemsProvider.overrideWithValue(c.savePreviewItems),
  saveFromLinkProvider.overrideWithValue(c.saveFromLink),
  clockProvider.overrideWithValue(c.clock),
  galleryStoreProvider.overrideWithValue(c.parts.gallery),
  moveLibraryProvider.overrideWithValue(c.moveLibrary),
  moveStateStoreProvider.overrideWithValue(c.parts.moveState),
  moveSchedulerProvider.overrideWithValue(c.parts.moveScheduler),
  profileHistoryRepoProvider.overrideWithValue(c.profileHistory),
  storageRepoProvider.overrideWithValue(c.storageRepo),
  contentHasherProvider.overrideWithValue(c.parts.hasher),
  profilePictureStoreProvider.overrideWithValue(c.parts.profilePictures),
  recordProfileSnapshotProvider.overrideWithValue(c.recordProfileSnapshot),
  mediaCacheProvider.overrideWithValue(c.parts.cache),
  storageInfoProvider.overrideWithValue(c.parts.storage),
  sessionStoreProvider.overrideWithValue(c.parts.sessions),
  pinStoreProvider.overrideWithValue(c.parts.pins),
  biometricAuthProvider.overrideWithValue(c.parts.biometric),
  if (c.parts.backupFiles case final files?)
    backupFileGatewayProvider.overrideWithValue(files),
  if (c.parts.share case final share?)
    shareServiceProvider.overrideWithValue(share),
  checkNowActionProvider.overrideWithValue(foregroundCheckNowFor(c)),
  if (c.parts.allowUnmetered)
    checkNowUnmeteredActionProvider.overrideWithValue(
      foregroundCheckNowFor(c, unmetered: true),
    ),
  if (c.parts.fullPhotoReader case final read?)
    fullPhotoReaderProvider.overrideWithValue(read),
  appVersionProvider.overrideWithValue(c.parts.currentVersion),
  loginLeaseProvider.overrideWithValue(c.loginLease),
  loginPlatformProvider.overrideWithValue(c.loginPlatform),
  if (c.parts.setupOps case final ops?) setupOpsProvider.overrideWithValue(ops),
  // Until the setting is read the gate stays open: a returning user never
  // sees S-01, and a first-run user is redirected as soon as it loads.
  onboardingCompleteProvider.overrideWith(
    (ref) =>
        ref.watch(setupFinishedProvider) ||
        (ref.watch(onboardingDoneProvider).value ?? true),
  ),
];
