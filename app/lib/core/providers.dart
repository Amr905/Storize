/// Overridable providers for every domain port.
///
/// None of them has an implementation yet: reading one throws
/// [UnimplementedError] until `main` (real wiring, later tasks) or a test
/// overrides it, for example with the fakes from
/// `package:storize_domain/testing.dart`.
///
/// ```dart
/// ProviderScope(overrides: [
///   accountRepoProvider.overrideWithValue(FakeAccountRepo()),
/// ], child: ...)
/// ```
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:storize_app/features/library/library_services.dart';
import 'package:storize_domain/storize_domain.dart';

Never _unwired(String name) => throw UnimplementedError(
  '$name is not wired yet. Override it in main() or in the test.',
);

/// [TargetRepo].
final targetRepoProvider = Provider<TargetRepo>(
  (ref) => _unwired('targetRepoProvider'),
);

/// [ContentRepo].
final contentRepoProvider = Provider<ContentRepo>(
  (ref) => _unwired('contentRepoProvider'),
);

/// [StorageRepo]: space per account, per-account retention, hashes (FR-85).
final storageRepoProvider = Provider<StorageRepo>(
  (ref) => _unwired('storageRepoProvider'),
);

/// [ContentHasher] for the duplicate scan. Null in tests that do not hash.
final contentHasherProvider = Provider<ContentHasher?>((ref) => null);

/// [AccountRepo].
final accountRepoProvider = Provider<AccountRepo>(
  (ref) => _unwired('accountRepoProvider'),
);

/// [ActivityRepo].
final activityRepoProvider = Provider<ActivityRepo>(
  (ref) => _unwired('activityRepoProvider'),
);

/// [CheckRunRepo].
final checkRunRepoProvider = Provider<CheckRunRepo>(
  (ref) => _unwired('checkRunRepoProvider'),
);

/// [SettingsRepo].
final settingsRepoProvider = Provider<SettingsRepo>(
  (ref) => _unwired('settingsRepoProvider'),
);

/// [GovernorLeaseRepo].
final governorLeaseRepoProvider = Provider<GovernorLeaseRepo>(
  (ref) => _unwired('governorLeaseRepoProvider'),
);

/// [ContentPlatform] (Instagram in the MVP).
final contentPlatformProvider = Provider<ContentPlatform>(
  (ref) => _unwired('contentPlatformProvider'),
);

/// [Scheduler] (background work).
final schedulerProvider = Provider<Scheduler>(
  (ref) => _unwired('schedulerProvider'),
);

/// Re-registers the periodic tasks from the current settings and targets
/// (FR-83). Production overrides it with `AppComposition.reapplySchedule`,
/// which uses the adaptive story frequency. The default applies the plain
/// settings, for tests without a composition.
final scheduleReapplyProvider = Provider<Future<void> Function()>(
  (ref) => () async {
    final s = await ref.read(settingsRepoProvider).get();
    await ref
        .read(schedulerProvider)
        .apply(
          storyMin: s.storyIntervalMin,
          postMin: s.postIntervalMin,
          wifiOnly: s.wifiOnly,
        );
  },
);

/// Whether the dev-only "Check now (debug, no limit)" may be offered. False
/// unless the composition overrides it for the dev flavor (T-050).
final allowUnmeteredProvider = Provider<bool>((ref) => false);

/// [Clock].
final clockProvider = Provider<Clock>((ref) => _unwired('clockProvider'));

/// [GalleryStore].
final galleryStoreProvider = Provider<GalleryStore>(
  (ref) => _unwired('galleryStoreProvider'),
);

/// The move of the saved files between the gallery and private storage
/// (FR-79). Null until the composition wires it (tests that do not move files).
final moveLibraryProvider = Provider<MoveLibrary?>((ref) => null);

/// Where the progress of that move lives (FR-79). Null until wired.
final moveStateStoreProvider = Provider<MoveStateStore?>((ref) => null);

/// Starts the background move task (FR-79). Null until wired.
final moveSchedulerProvider = Provider<MoveScheduler?>((ref) => null);

/// The saved profile versions (FR-84). Null until the composition wires it
/// (tests that do not use profile history): the S-09 row is then hidden.
final profileHistoryRepoProvider = Provider<ProfileHistoryRepo?>((ref) => null);

/// Where profile pictures live privately (FR-84). Null until wired.
final profilePictureStoreProvider = Provider<ProfilePictureStore?>(
  (ref) => null,
);

/// Keeps a copy of a profile when it changes (FR-84). Null until wired.
final recordProfileSnapshotProvider = Provider<RecordProfileSnapshot?>(
  (ref) => null,
);

/// [MediaCache].
final mediaCacheProvider = Provider<MediaCache>(
  (ref) => _unwired('mediaCacheProvider'),
);

/// [StorageInfo].
final storageInfoProvider = Provider<StorageInfo>(
  (ref) => _unwired('storageInfoProvider'),
);

/// [SessionStore].
final sessionStoreProvider = Provider<SessionStore>(
  (ref) => _unwired('sessionStoreProvider'),
);

/// [ShareService] (library, viewers). Does nothing until a share package is
/// wired in `main`.
final shareServiceProvider = Provider<ShareService>(
  (ref) => const NoOpShareService(),
);

/// [CheckNowAction]: pull-to-refresh and "Check now". A stub until T-017/T-021
/// wire `RunCheck`.
final checkNowActionProvider = Provider<CheckNowAction>(
  (ref) => const StubCheckNowAction(),
);

/// The dev-only "Check now (debug, no limit)": the same foreground run under
/// `runUnmetered`. A stub unless the composition wires it (dev flavor).
final checkNowUnmeteredActionProvider = Provider<CheckNowAction>(
  (ref) => const StubCheckNowAction(),
);

/// The [DeleteContent] use case, built from the repo and the ports.
final deleteContentProvider = Provider<DeleteContent>(
  (ref) => DeleteContent(
    content: ref.watch(contentRepoProvider),
    gallery: ref.watch(galleryStoreProvider),
    cache: ref.watch(mediaCacheProvider),
  ),
);
