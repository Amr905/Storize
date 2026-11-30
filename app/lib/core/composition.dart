import 'dart:async';
import 'dart:typed_data';

import 'package:storize_app/background/move_notifier.dart';
import 'package:storize_app/core/composition_platform.dart';
import 'package:storize_app/core/discovery_refresher.dart';
import 'package:storize_app/core/governor_login_budgets.dart';
import 'package:storize_app/core/governor_spare_budget.dart';
import 'package:storize_app/features/backup/backup_file_gateway.dart';
import 'package:storize_app/features/library/library_services.dart';
import 'package:storize_app/features/lock/biometric_auth.dart';
import 'package:storize_app/features/onboarding/login_lease.dart';
import 'package:storize_app/features/onboarding/setup_ops.dart';
import 'package:storize_app/notifications/notification_service.dart';
import 'package:storize_data/db/storize_database.dart';
import 'package:storize_data/files/display_names.dart';
import 'package:storize_data/log/crash_marker.dart';
import 'package:storize_data/repo/repo.dart';
import 'package:storize_data/scheduler/scheduler.dart';
import 'package:storize_data/security/security.dart';
import 'package:storize_data/update/update.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_instagram/direct/direct.dart';
import 'package:storize_instagram/governor/governor.dart';
import 'package:storize_instagram/instagram_platform.dart';
import 'package:storize_instagram/media/media.dart';
import 'package:storize_instagram/page/page.dart';
import 'package:storize_instagram/platform/platform.dart';
import 'package:storize_model/storize_model.dart';

/// How long an interactive foreground op may wait for the request budget.
const Duration interactiveMaxWait = Duration(seconds: 8);

/// The parts of the app that touch the platform (database file, Keystore,
/// MediaStore, network, WebView). `AppComposition.assemble` wires everything
/// else from them, so the wiring is tested with fakes and an in-memory
/// database, and production builds the real parts in `composition_production`.
final class CompositionParts {
  /// Creates the parts.
  const CompositionParts({
    required this.db,
    required this.settings,
    required this.sessions,
    required this.gallery,
    required this.cache,
    required this.storage,
    required this.igHttp,
    required this.cdnHttp,
    required this.pageDriver,
    required this.hookSource,
    required this.seenStore,
    required this.log,
    required this.scheduler,
    required this.enqueuer,
    required this.updateChecker,
    required this.currentVersion,
    required this.pins,
    required this.biometric,
    this.discoveryStore,
    this.crashMarker,
    this.notifications,
    this.setupOps,
    this.findExisting,
    this.fullPhotoReader,
    this.thumbnailMaker,
    this.share,
    this.backupFiles,
    this.moveState,
    this.expiryAlerts,
    this.moveScheduler,
    this.moveNotifier,
    this.profilePictures,
    this.hasher,
    this.clock = const SystemClock(),
    this.governorConfig = const GovernorConfig(),
    this.allowUnmetered = false,
    this.inPageScript,
    this.inPageInBackground,
    this.closers = const [],
  });

  /// The open database.
  final StorizeDatabase db;

  /// Settings (shared preferences).
  final SettingsRepo settings;

  /// Where session cookies live. Built by the caller because it needs the
  /// account repo for the "unreadable session" callback.
  final SessionStore sessions;

  /// MediaStore access.
  final GalleryStore gallery;

  /// The private `.part` and thumbnail cache.
  final MediaCache cache;

  /// Makes thumbnails of saved files (T-062). Null: no thumbnails are made.
  final ThumbnailMaker? thumbnailMaker;

  /// Free space.
  final StorageInfo storage;

  /// Instagram JSON transport.
  final IgHttp igHttp;

  /// CDN transport.
  final CdnHttp cdnHttp;

  /// The WebView driver of page mode.
  final PageDriver pageDriver;

  /// Loads the page-mode hook script (an asset in production).
  final Future<String> Function() hookSource;

  /// The persisted "seen" breaker.
  final SeenBreakerStore seenStore;

  /// The diagnostic log.
  final DiagnosticLog log;

  /// Background registration.
  final Scheduler scheduler;

  /// Download roll-over.
  final DownloadEnqueuer enqueuer;

  /// The GitHub release check.
  final UpdateChecker updateChecker;

  /// The running app version, for [updateChecker].
  final String currentVersion;

  /// The PIN store.
  final PinStore pins;

  /// Biometric authentication.
  final BiometricAuth biometric;

  /// Device operations of onboarding S-03 (null in tests, which override
  /// `setupOpsProvider` themselves).
  final SetupOps? setupOps;

  /// Adopts a gallery file saved just before a kill (null in tests).
  final GalleryFileFinder? findExisting;

  /// Reads a gallery photo for the full-size viewers (null in tests: the
  /// viewers then keep the thumbnail).
  final Future<Uint8List?> Function(String contentUri)? fullPhotoReader;

  /// The system share sheet (null in tests: the library and viewers then use
  /// the no-op default).
  final ShareService? share;

  /// Save, pick and share of the backup file (FR-86). Null in tests.
  final BackupFileGateway? backupFiles;

  /// Where the progress of moving the saved files lives (FR-79). Null in
  /// tests that do not move files: the move use case is then absent.
  final MoveStateStore? moveState;

  /// Where the FR-82 expiry alerts are remembered. Null: no expiry watch.
  final ExpiryAlertStore? expiryAlerts;

  /// Starts and stops the background move task (FR-79). Null in tests.
  final MoveScheduler? moveScheduler;

  /// Shows the progress of the move in a notification (null in tests).
  final MoveNotifier? moveNotifier;

  /// Where profile pictures are kept privately (FR-84). Null in tests: the
  /// profile history then keeps the text only.
  final ProfilePictureStore? profilePictures;

  /// Hashes saved files for the duplicate finder (FR-85). Null in tests: new
  /// downloads then get no hash and the scan cannot backfill.
  final ContentHasher? hasher;

  /// Where page discovery (`doc_id`s, page tokens) is shared across isolates
  /// (secure storage in production). Null: memory only, and no foreground
  /// refresh (tests).
  final DiscoveryStore? discoveryStore;

  /// The crash marker, to report a pending crash after the database opens.
  final CrashMarker? crashMarker;

  /// The notification service (null in tests that do not check it).
  final NotificationService? notifications;

  /// The clock.
  final Clock clock;

  /// Governor tuning (tests make it fast).
  final GovernorConfig governorConfig;

  /// Dev builds only: lets `RequestGovernor.runUnmetered` skip the hourly
  /// budget (the debug "Check now, no limit"). Always false in production.
  final bool allowUnmetered;

  /// Loads `inpage_query.js` (an asset in production). Null turns in-page
  /// fetching off (direct HTTP and page mode as before).
  final Future<String> Function()? inPageScript;

  /// The in-page kill switch for background tasks (T-050). Null: allowed.
  final FutureOr<bool> Function()? inPageInBackground;

  /// Called by [AppComposition.dispose], in order (closing the database,
  /// the update checker's client).
  final List<Future<void> Function()> closers;
}

/// What [AppComposition.start] did, for tests and the log.
final class StartReport {
  /// Creates a report.
  const StartReport({
    this.crashReported = false,
    this.partsRemoved = 0,
    this.thumbnailsRemoved = 0,
    this.partSweepSkipped = false,
    this.gap,
  });

  /// A pending crash was turned into an `APP_CRASH` event.
  final bool crashReported;

  /// Orphan `.part` files removed.
  final int partsRemoved;

  /// Orphan thumbnails removed.
  final int thumbnailsRemoved;

  /// The `.part` sweep was skipped because a download holds the lease.
  final bool partSweepSkipped;

  /// The gap found at this start, if any.
  final Gap? gap;
}

/// The public `X-IG-App-ID` of instagram.com's own web client (the value the
/// site's JavaScript sends with every API call). Without it the web API
/// answers HTTP 400, seen on device on the first-login session check
/// (2026-11-22). Not a secret: it names the web app, not a user. Kept here,
/// not in `storize_instagram` (its guardrail forbids such literals there).
const instagramWebAppId = '936619743392459';

/// The composition root (TECH_SPEC section 2): every port, repo and use case,
/// wired once per isolate. The foreground isolate and the background isolate
/// each build their own (`background` differs). Each opens its own database
/// connection to the same file (see `StorizeDatabase.open`) and they share
/// the request budget through the lease table.
final class AppComposition {
  AppComposition._({
    required this.background,
    required this.holder,
    required this.parts,
    required this.governor,
    required this.platform,
    required this.loginPlatform,
    required this.loginLease,
    required this.runCheck,
    required this.backfillHistory,
    required this.syncHighlights,
    required this.resolvePendingTargets,
    required this.downloadPending,
    required this.previewProfile,
    required this.savePreviewItems,
    required this.saveFromLink,
    required this.applyRetention,
    required this.detectGaps,
    required this.deleteContent,
    required this.targets,
    required this.content,
    required this.accounts,
    required this.logins,
    required this.activity,
    required this.checkRuns,
    required this.leases,
    required this.profileHistory,
    required this.storageRepo,
    required this.recordProfileSnapshot,
    required this.profileHistoryPass,
    this.thumbnails,
    this.discoveryRefresher,
    this.moveLibrary,
    this.expiryWatch,
  });

  /// Wires everything from [parts].
  ///
  /// [background] is the isolate kind: `false` for the UI isolate (page mode
  /// allowed in the foreground), `true` for a WorkManager isolate (page mode
  /// only when the `pageModeInBackground` setting is on, read at each use).
  /// The governor holder is unique per call, so two isolates never act as one.
  factory AppComposition.assemble(
    CompositionParts parts, {
    required bool background,
    String? holder,
  }) {
    final clock = parts.clock;
    final log = parts.log;
    final db = parts.db;
    final holderId =
        holder ??
        '${background ? 'bg' : 'ui'}-${clock.now().microsecondsSinceEpoch}-'
            '${_seq++}-${Object().hashCode}';

    final targets = DriftTargetRepo(db);
    final content = DriftContentRepo(db);
    final accounts = DriftAccountRepo(db);
    final activity = DriftActivityRepo(db, clock);
    final checkRuns = DriftCheckRunRepo(db);
    final leases = DriftGovernorLeaseRepo(db, clock);

    final governor = RequestGovernor(
      leases: leases,
      clock: clock,
      holder: holderId,
      // The request pace (T-063): Fast until the stored setting is read.
      config: GovernorConfig.forPace(
        RequestPace.defaultPace,
        base: parts.governorConfig,
      ),
      allowUnmetered: parts.allowUnmetered,
      log: (message) => log.log(
        message.startsWith('unmetered') ? LogLevel.info : LogLevel.debug,
        'governor',
        message,
      ),
    );
    final webViewLease = GovernorWebViewLease(
      repo: leases,
      clock: clock,
      instanceId: holderId,
      log: log,
    );
    final seenGuard = SeenGuard(store: parts.seenStore, log: log);

    Future<String>? hook;
    Future<String>? inPage;
    Future<InstagramPlatform> build(int accountId) async {
      final source = await (hook ??= parts.hookSource());
      final loadScript = parts.inPageScript;
      final script = loadScript == null
          ? null
          : await (inPage ??= loadScript());
      return InstagramPlatform.assemble(
        accountId: accountId,
        governor: governor,
        sessions: parts.sessions,
        http: parts.igHttp,
        cdnHttp: parts.cdnHttp,
        pageDriver: parts.pageDriver,
        hookSource: source,
        targets: targets,
        appId: instagramWebAppId,
        log: log,
        discoveryStore: parts.discoveryStore,
        // No `activity`: RunCheck writes PAGE_MODE_USED from the signals.
        clock: clock,
        seenGuard: seenGuard,
        webViewLease: webViewLease,
        runsInBackground: background,
        inPageScript: script,
        inPageInBackground: parts.inPageInBackground,
        pageModeInBackground: () async =>
            (await parts.settings.get()).pageModeInBackground,
      );
    }

    // Foreground ops the user waits for must not spin while the budget
    // refills (TECH_SPEC 17.3). Background jobs keep waiting.
    final interactiveWait = background ? null : interactiveMaxWait;
    final platform = ActiveAccountPlatform(
      accounts: accounts,
      factory: build,
      interactiveMaxWait: interactiveWait,
      priority: background ? RequestPriority.background : null,
    );
    // S-02 verifies a new session under the staging id before it belongs to
    // any account (never the active account's session).
    final loginPlatform = ActiveAccountPlatform.fixed(
      accounts: accounts,
      factory: build,
      accountId: LoginAccount.unsavedId,
      interactiveMaxWait: interactiveWait,
      priority: background ? RequestPriority.background : null,
    );
    final loginLease = GovernorLoginLease(webViewLease);

    // Foreground only (T-045): a background isolate never loads pages, so the
    // foreground fills the persisted discovery that both isolates read.
    final discoveryStore = parts.discoveryStore;
    final refresherPlatforms = <int, Future<InstagramPlatform>>{};
    final refresherBuilt = <int, InstagramPlatform>{};
    final discoveryRefresher = background || discoveryStore == null
        ? null
        : DiscoveryRefresher(
            accounts: accounts,
            targets: targets,
            store: discoveryStore,
            governor: governor,
            clock: clock,
            log: log,
            load: (accountId, username) async {
              final p = await refresherPlatforms.putIfAbsent(
                accountId,
                () => build(accountId),
              );
              refresherBuilt[accountId] = p;
              return p.loadDiscovery(username);
            },
            // What the profile just loaded showed (no request), then one
            // governed page-mode stories load through the platform's
            // fetchStories (SeenGuard and the seen block apply).
            profileStoryTime: (accountId, userId) =>
                refresherBuilt[accountId]?.profileStoryTime(userId),
            loadStories: (accountId, target) async {
              final p = await refresherPlatforms.putIfAbsent(
                accountId,
                () => build(accountId),
              );
              return p.fetchStories([
                target.remoteUserId,
              ], policy: ExtractionPolicy.directThenPage);
            },
          );

    // Which login makes the next batch of checks (FR-88): most tokens, soft
    // affinity, least recently used. Background runs only: what the user
    // starts (Check now) goes to the primary login first.
    final logins = BudgetLoginSelector(
      accounts: accounts,
      budgets: GovernorLoginBudgets(governor),
      clock: clock,
    );

    final deleteContent = DeleteContent(
      content: content,
      gallery: parts.gallery,
      cache: parts.cache,
    );
    final backfillHistory = BackfillHistory(
      platform: platform,
      targets: targets,
      content: content,
      accounts: accounts,
      settings: parts.settings,
      clock: clock,
    );
    final maker = parts.thumbnailMaker;
    final thumbnails = maker == null
        ? null
        : ThumbnailService(
            maker: maker,
            cache: parts.cache,
            content: content,
            gallery: parts.gallery,
            // Plain CDN GET like the media; not an Instagram API call.
            platform: platform,
            log: log,
          );
    final downloadPending = DownloadPending(
      content: content,
      targets: targets,
      activity: activity,
      platform: platform,
      cache: parts.cache,
      gallery: parts.gallery,
      storage: parts.storage,
      clock: clock,
      leases: leases,
      thumbnails: thumbnails,
      hasher: parts.hasher,
      holder: '$holderId-dl',
      displayName: displayNameFor,
      relativeDir: relativeDirFor,
      findExisting: parts.findExisting,
      // FR-79: read per file, so the switch applies to the next download.
      storageTarget: () async => (await parts.settings.get()).hideFromGallery
          ? StorageTarget.private
          : StorageTarget.gallery,
    );
    final profileHistory = DriftProfileHistoryRepo(db);
    final storageRepo = DriftStorageRepo(db);
    final recordProfileSnapshot = RecordProfileSnapshot(
      history: profileHistory,
      platform: platform,
      clock: clock,
      pictures: parts.profilePictures,
      log: log,
    );
    final moveState = parts.moveState;
    final expiryAlerts = parts.expiryAlerts;
    final savePreviewItems = SavePreviewItems(
      targets: targets,
      content: content,
      downloads: downloadPending,
      platform: platform,
      clock: clock,
      log: log,
    );
    return AppComposition._(
      background: background,
      holder: holderId,
      parts: parts,
      governor: governor,
      platform: platform,
      loginPlatform: loginPlatform,
      loginLease: loginLease,
      targets: targets,
      content: content,
      accounts: accounts,
      logins: logins,
      activity: activity,
      checkRuns: checkRuns,
      leases: leases,
      profileHistory: profileHistory,
      storageRepo: storageRepo,
      recordProfileSnapshot: recordProfileSnapshot,
      profileHistoryPass: ProfileHistoryPass(
        platform: platform,
        targets: targets,
        accounts: accounts,
        history: profileHistory,
        record: recordProfileSnapshot,
        budget: GovernorSpareBudget(governor: governor, accounts: accounts),
        clock: clock,
        log: log,
      ),
      thumbnails: thumbnails,
      discoveryRefresher: discoveryRefresher,
      expiryWatch: expiryAlerts == null
          ? null
          : ExpiryWatch(
              content: content,
              targets: targets,
              settings: parts.settings,
              store: expiryAlerts,
              clock: clock,
              log: log,
            ),
      moveLibrary: moveState == null
          ? null
          : MoveLibrary(
              content: content,
              gallery: parts.gallery,
              state: moveState,
              clock: clock,
              leases: leases,
              log: log,
            ),
      deleteContent: deleteContent,
      runCheck: RunCheck(
        platform: platform,
        signals: platform,
        targets: targets,
        content: content,
        accounts: accounts,
        checkRuns: checkRuns,
        activity: activity,
        settings: parts.settings,
        clock: clock,
        storyActivity: content,
        logins: background ? logins : null,
      ),
      backfillHistory: backfillHistory,
      resolvePendingTargets: ResolvePendingTargets(
        platform: platform,
        targets: targets,
        accounts: accounts,
        history: backfillHistory,
        clock: clock,
        profileSnapshot: recordProfileSnapshot,
      ),
      syncHighlights: SyncHighlights(
        platform: platform,
        targets: targets,
        content: content,
        accounts: accounts,
        settings: parts.settings,
        clock: clock,
      ),
      downloadPending: downloadPending,
      previewProfile: PreviewProfile(
        platform: platform,
        log: log,
        // One in-page session for the three calls; closed at the end (T-052).
        onFinished: platform.closeInPage,
      ),
      savePreviewItems: savePreviewItems,
      saveFromLink: SaveFromLink(
        platform: platform,
        source: platform,
        targets: targets,
        content: content,
        save: savePreviewItems,
        log: log,
        // One in-page session for the lookup; closed at the end (T-060).
        onFinished: platform.closeInPage,
      ),
      applyRetention: ApplyRetention(
        settings: parts.settings,
        content: content,
        checkRuns: checkRuns,
        deleteContent: deleteContent,
        clock: clock,
        storage: storageRepo,
      ),
      detectGaps: DetectGaps(
        checkRuns: checkRuns,
        settings: parts.settings,
        activity: activity,
      ),
    );
  }

  static int _seq = 0;

  /// True for a WorkManager isolate.
  final bool background;

  /// This isolate's unique holder id (governor and WebView lease).
  final String holder;

  /// The parts this composition was built from.
  final CompositionParts parts;

  /// This isolate's request governor.
  final RequestGovernor governor;

  /// The platform of the active account (also the `ContentSignals`).
  final ActiveAccountPlatform platform;

  /// The platform the login flow verifies a new session with: always the
  /// staging account id (`LoginAccount.unsavedId`), never the active account.
  final ContentPlatform loginPlatform;

  /// The WebView lease S-02 holds (key -1), shared with page mode.
  final LoginLease loginLease;

  /// Checks stories or posts.
  final RunCheck runCheck;

  /// Fetches the post history of a target, one page per step.
  final BackfillHistory backfillHistory;

  /// Saves the highlights of targets that have them on.
  final SyncHighlights syncHighlights;

  /// Looks up the targets added while Instagram was limited (FR-73).
  final ResolvePendingTargets resolvePendingTargets;

  /// The saved profile versions (FR-84).
  final ProfileHistoryRepo profileHistory;

  /// Space per account, per-account retention and hashes (FR-85).
  final StorageRepo storageRepo;

  /// Keeps a copy of a profile when it changes (FR-84).
  final RecordProfileSnapshot recordProfileSnapshot;

  /// The daily profile look of the background posts check (FR-84).
  final ProfileHistoryPass profileHistoryPass;

  /// Moves the saved files between the gallery and private storage (FR-79).
  /// Null when [CompositionParts.moveState] is null.
  final MoveLibrary? moveLibrary;

  /// The FR-82 expiry watch. Null when [CompositionParts.expiryAlerts] is
  /// null.
  final ExpiryWatch? expiryWatch;

  /// Downloads pending media.
  final DownloadPending downloadPending;

  /// Makes and backfills thumbnails; null when no maker is wired.
  final ThumbnailService? thumbnails;

  /// Loads the profile preview (FR-74).
  final PreviewProfile previewProfile;

  /// Saves items picked in the preview (FR-74).
  final SavePreviewItems savePreviewItems;

  /// Looks a pasted or shared Instagram link up and saves it (FR-80).
  final SaveFromLink saveFromLink;

  /// Deletes content older than the retention window.
  final ApplyRetention applyRetention;

  /// Finds gaps in story checks.
  final DetectGaps detectGaps;

  /// Deletes content.
  final DeleteContent deleteContent;

  /// Targets.
  final TargetRepo targets;

  /// Content.
  final ContentRepo content;

  /// Accounts.
  final AccountRepo accounts;

  /// Chooses the login of each background batch (FR-88).
  final LoginSelector logins;

  /// Activity.
  final ActivityRepo activity;

  /// Check runs.
  final CheckRunRepo checkRuns;

  /// Governor leases.
  final GovernorLeaseRepo leases;

  /// Refills the persisted page discovery from the foreground; null in a
  /// background isolate and when no discovery store is wired.
  final DiscoveryRefresher? discoveryRefresher;

  /// Settings.
  SettingsRepo get settings => parts.settings;

  /// The scheduler.
  Scheduler get scheduler => parts.scheduler;

  /// The clock.
  Clock get clock => parts.clock;

  /// The log.
  DiagnosticLog get log => parts.log;

  /// Work that runs at every start of an isolate, after the database opens
  /// (foreground start and each background task). Each step is independent:
  /// a failing step is logged (type only) and the others still run.
  ///
  /// 1. Reports a pending crash (`APP_CRASH`).
  /// 2. Removes orphan `.part` files, unless a download holds the downloads
  ///    lease (its `.part` of a DOWNLOADING row is not an orphan; the running
  ///    download cleans up on its own).
  /// 3. Removes thumbnails that belong to no media file. Skipped when the
  ///    library cannot be read, so a failed read never deletes thumbnails.
  /// 4. Gap detection (EC-10, EC-11).
  /// 5. Thumbnail backfill (T-062): about [thumbnailBatch] rows without a
  ///    thumbnail per start, oldest first, from the saved file. In the
  ///    foreground it waits [thumbnailDelay] first, so it never competes with
  ///    the first frames.
  Future<StartReport> start({
    Duration thumbnailDelay = const Duration(seconds: 2),
    int thumbnailBatch = 30,
  }) async {
    var crash = false;
    var parts0 = 0;
    var thumbs = 0;
    var skipped = false;
    Gap? gap;

    final marker = parts.crashMarker;
    if (marker != null) {
      crash = await _step(
        'crash_report',
        () => reportPendingCrash(activity, clock, marker: marker),
        false,
      );
    }

    final lease = await _step<GovernorLease?>(
      'part_sweep_lease',
      () => leases.acquire(
        accountId: DownloadPending.leaseKey,
        holder: '$holder-sweep',
        // At least the downloads' own ttl: the lease table treats a lease
        // that ends further away than the asked ttl as a clock jump and
        // takes it over.
        ttl: DownloadPending.leaseTtl,
        initialBucket: GovernorBucket(
          tokens: 0,
          lastRefillAt: clock.now().toUtc(),
        ),
      ),
      null,
    );
    if (lease == null) {
      skipped = true;
    } else {
      try {
        parts0 = await _step('part_sweep', () async {
          final pending = await content.pendingMedia();
          return parts.cache.cleanupOrphans({
            for (final p in pending) p.file.id,
          });
        }, 0);
      } finally {
        await _step(
          'part_sweep_release',
          () => leases.release(
            accountId: DownloadPending.leaseKey,
            holder: '$holder-sweep',
          ),
          null,
        );
      }
    }

    thumbs = await _step('thumbnail_sweep', () async {
      final all = await content.watchLibrary(ContentFilter()).first;
      final live = {
        for (final c in all)
          for (final m in c.media) m.id,
      };
      return parts.cache.cleanupOrphanThumbnails(live);
    }, 0);

    gap = await _step('gap_detection', () => detectGaps(clock.now()), null);

    final service = thumbnails;
    if (service != null) {
      await _step('thumbnail_backfill', () async {
        if (!background && thumbnailDelay > Duration.zero) {
          await Future<void>.delayed(thumbnailDelay);
        }
        return service.backfill(limit: thumbnailBatch);
      }, 0);
    }

    return StartReport(
      crashReported: crash,
      partsRemoved: parts0,
      thumbnailsRemoved: thumbs,
      partSweepSkipped: skipped,
      gap: gap,
    );
  }

  /// Removes a staging session left under [LoginAccount.unsavedId] by a login
  /// that was killed before it finished (S-02 verifies under that id).
  ///
  /// Call it only in the foreground isolate, at start: a background task
  /// could otherwise wipe the session of a login that is running. A failure
  /// is ignored and not logged with values.
  Future<void> clearStagingSession() async {
    try {
      await parts.sessions.clear(LoginAccount.unsavedId);
    } on Object catch (error) {
      log.log(
        LogLevel.warn,
        'start',
        'staging_clear_failed type=${error.runtimeType}',
      );
    }
  }

  Future<T> _step<T>(String name, Future<T> Function() body, T fallback) async {
    try {
      return await body();
    } on Object catch (error) {
      log.log(
        LogLevel.warn,
        'start',
        'step_failed step=$name type=${error.runtimeType}',
      );
      return fallback;
    }
  }

  /// Registers the periodic tasks from the current settings now, and again
  /// whenever the interval or Wi-Fi-only setting changes. Call it at every
  /// foreground start: a force-stop removes WorkManager work, and this puts
  /// it back (a reboot keeps it, WorkManager restores it itself).
  ///
  /// Returns the subscription; cancel it in [dispose].
  StreamSubscription<void> keepScheduleApplied() {
    final sub = settings
        .watch()
        .map((s) => (s.storyIntervalMin, s.postIntervalMin, s.wifiOnly))
        .distinct()
        // A settings change always applies: the settings screen also applies
        // the plain interval itself, and this call (later) must win.
        .asyncMap((_) => _applySchedule(force: true))
        .listen((_) {});
    // FR-83: the story task runs every 15 minutes while some account needs
    // it, so a change of a target (cadence, new stories, a new account)
    // re-evaluates it. Equal values are not applied twice.
    _subscriptions.add(
      targets
          .watchAll()
          .asyncMap((_) => _applySchedule())
          .listen((_) {}, onError: (Object _) {}),
    );
    _subscriptions.add(sub);
    // T-063: the foreground governor follows the request pace live.
    _subscriptions.add(
      settings
          .watch()
          .map((s) => s.requestPace)
          .distinct()
          .listen(_setPace, onError: (Object _) {}),
    );
    // FR-78: keep the daily summary run registered, also after a force-stop
    // or an app update (the first value is applied at start-up).
    _subscriptions.add(
      settings
          .watch()
          .map((s) => (s.notificationMode, s.summaryTime))
          .distinct()
          .asyncMap((v) async {
            final s = scheduler;
            if (s is! DailySummaryScheduler) return;
            try {
              await (s as DailySummaryScheduler).schedule(
                mode: v.$1,
                time: v.$2,
                nowUtc: clock.now(),
                localOffset: DateTime.now().timeZoneOffset,
              );
            } on Object catch (error) {
              log.log(
                LogLevel.warn,
                'scheduler',
                'summary_schedule_failed type=${error.runtimeType}',
              );
            }
          })
          .listen((_) {}),
    );
    return sub;
  }

  /// Registers the periodic tasks now, with the adaptive story frequency
  /// (FR-83). The Settings screen and login call it instead of the
  /// scheduler, so the period is right at once. Never throws.
  Future<void> reapplySchedule() => _applySchedule(force: true);

  (int, int, bool)? _appliedSchedule;
  Future<void> _applyChain = Future<void>.value();

  /// Registers the periodic tasks for the current settings and targets, unless
  /// they are registered like this already (unless [force]). Calls are
  /// serialized.
  Future<void> _applySchedule({bool force = false}) {
    final next = _applyChain.then((_) async {
      try {
        final s = await settings.get();
        final storyMin = await _effectiveStoryMin(s.storyIntervalMin);
        final wanted = (storyMin, s.postIntervalMin, s.wifiOnly);
        if (!force && wanted == _appliedSchedule) return;
        await scheduler.apply(
          storyMin: storyMin,
          postMin: s.postIntervalMin,
          wifiOnly: s.wifiOnly,
        );
        _appliedSchedule = wanted;
      } on Object catch (error) {
        log.log(
          LogLevel.warn,
          'scheduler',
          'apply_failed type=${error.runtimeType}',
        );
      }
    });
    _applyChain = next;
    return next;
  }

  /// The period of the story task (FR-83): 15 minutes while any account is
  /// checked more often than the global interval [globalMin], else
  /// [globalMin]. A run with nothing due ends after one local read.
  Future<int> _effectiveStoryMin(int globalMin) async {
    const fast = 15;
    if (globalMin <= fast) return globalMin;
    final StoryActivityRepo source;
    switch (content) {
      case final StoryActivityRepo repo:
        source = repo;
      default:
        return globalMin;
    }
    try {
      final now = clock.now();
      final activity = await source.storyActivity(now);
      final normal = Duration(minutes: globalMin);
      final intervals = [
        for (final t in await targets.listActive(CheckScope.stories))
          if (t.platform == platform.id)
            StoryCadence.intervalFor(
              t,
              now,
              normal: normal,
              activity: activity[t.id],
            ),
      ];
      return StoryCadence.needsFastTask(intervals, normal) ? fast : globalMin;
    } on Object catch (_) {
      return globalMin;
    }
  }

  final List<StreamSubscription<void>> _subscriptions = [];

  /// Reads the request pace and gives the governor the matching numbers
  /// (T-063). A background task calls it once at its start; a failed read
  /// keeps the config in use.
  Future<void> applyRequestPace() async {
    try {
      _setPace((await settings.get()).requestPace);
    } on Object catch (error) {
      log.log(
        LogLevel.warn,
        'governor',
        'pace_read_failed type=${error.runtimeType}',
      );
    }
  }

  void _setPace(RequestPace pace) {
    governor.updateConfig(
      GovernorConfig.forPace(pace, base: parts.governorConfig),
    );
    log.log(LogLevel.info, 'governor', 'pace=${pace.name}');
  }

  /// Stops the schedule subscription and closes the parts (database, HTTP
  /// client). Safe to call twice.
  Future<void> dispose() async {
    for (final s in _subscriptions) {
      await s.cancel();
    }
    _subscriptions.clear();
    // The in-page session of this run (T-050).
    await platform.closeInPage();
    for (final close in parts.closers) {
      try {
        await close();
      } on Object catch (error) {
        log.log(
          LogLevel.warn,
          'start',
          'close_failed type=${error.runtimeType}',
        );
      }
    }
  }
}
