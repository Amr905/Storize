import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/background/task_router.dart';
import 'package:storize_data/scheduler/scheduler.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';

final DateTime _t0 = DateTime.utc(2026, 11, 30, 12);

final class _Notifier implements TaskNotifier {
  final List<List<ExpiryAlert>> expiring = [];
  final List<String> calls = [];
  bool throws = false;

  @override
  Future<void> expiringStories(List<ExpiryAlert> alerts) async {
    calls.add('expiring');
    expiring.add(alerts);
    if (throws) throw StateError('notifier');
  }

  @override
  Future<void> newItemsSaved(
    DownloadPendingResult downloads, {
    CheckRunResult? check,
  }) async => calls.add('items');

  @override
  Future<void> dailySummary(SavedCounts counts) async {}

  @override
  Future<void> sessionChanged(AccountStatus status) async {}

  @override
  Future<void> storageFull() async {}

  @override
  Future<void> checkingStarted(int accounts) async {}

  @override
  Future<void> checkingDone() async {}
}

final class _NoEnqueue implements DownloadEnqueuer {
  @override
  Future<void> enqueueDownload({required bool wifiOnly}) async {}

  @override
  Future<void> enqueueHistory({
    required bool wifiOnly,
    required Duration delay,
    bool fromHistoryTask = false,
  }) async {}
}

final class _Rig {
  _Rig() {
    watch = ExpiryWatch(
      content: content,
      targets: targets,
      settings: settings,
      store: FakeExpiryAlertStore(),
      clock: clock,
    );
  }

  final targets = FakeTargetRepo();
  late final content = FakeContentRepo(targets: targets);
  final settings = FakeSettingsRepo();
  final clock = FakeClock(_t0);
  final notifier = _Notifier();
  final order = <String>[];
  late final ExpiryWatch watch;
  Future<ExpiryWatchResult> Function()? expiryOverride;
  Exception? downloadThrows;

  Future<void> seedExpiring() async {
    final t = await targets.insert(
      Target(
        id: 0,
        platform: PlatformId.instagram,
        remoteUserId: 'r1',
        username: 'user',
        category: TargetCategory.public,
        postsWatermarkAt: _t0,
        addedAt: _t0,
      ),
    );
    await content.insertIfNew(
      Content(
        id: 0,
        targetId: t.id,
        kind: ContentKind.story,
        remoteId: 's1',
        postedAt: _t0.subtract(const Duration(hours: 23)),
        slideCount: 1,
        detectedAt: _t0,
      ),
      [
        const MediaFile(
          id: 0,
          contentId: 0,
          slideIndex: 0,
          mediaType: MediaType.photo,
          sourceUrl: 'https://example.invalid/x',
          status: MediaFileStatus.failed,
        ),
      ],
    );
  }

  late final TaskRouter router = TaskRouter(
    runCheck: ({required scope, required trigger, targetId, deadline}) async {
      order.add('check');
      return CheckRunResult(
        run: CheckRun(
          id: 1,
          scope: scope,
          trigger: trigger,
          startedAt: _t0,
          result: CheckResult.ok,
        ),
        newContentIds: const [],
      );
    },
    download: ({deadline, policy = ExtractionPolicy.directOnly}) async {
      order.add('download');
      final e = downloadThrows;
      if (e != null) throw e;
      return DownloadPendingResult(
        stopReason: DownloadStopReason.completed,
        remaining: 0,
        counts: const [],
        failures: const [],
      );
    },
    retention: () async => null,
    updateCheck: () async => null,
    settings: settings,
    clock: clock,
    enqueuer: _NoEnqueue(),
    notifier: notifier,
    expiry: () async {
      order.add('expiry');
      return (expiryOverride ?? watch.run)();
    },
  );
}

void main() {
  test('a story check ends with the expiry watch and notifies', () async {
    final r = _Rig();
    await r.seedExpiring();
    expect(await r.router.route(TaskNames.checkStories), isTrue);
    expect(r.order, ['check', 'download', 'expiry']);
    expect(r.notifier.expiring.single.single.count, 1);
  });

  test('a posts check runs it too', () async {
    final r = _Rig();
    await r.seedExpiring();
    await r.router.route(TaskNames.checkPosts);
    expect(r.order.last, 'expiry');
    expect(r.notifier.expiring, hasLength(1));
  });

  test('a download task runs it', () async {
    final r = _Rig();
    await r.seedExpiring();
    expect(await r.router.route(TaskNames.download), isTrue);
    expect(r.order, ['download', 'expiry']);
    expect(r.notifier.expiring, hasLength(1));
  });

  test('the same set is alerted once across tasks', () async {
    final r = _Rig();
    await r.seedExpiring();
    await r.router.route(TaskNames.checkStories);
    await r.router.route(TaskNames.download);
    await r.router.route(TaskNames.checkStories);
    expect(r.notifier.expiring, hasLength(1));
  });

  test('nothing expiring: no notifier call', () async {
    final r = _Rig();
    await r.router.route(TaskNames.checkStories);
    expect(r.order.last, 'expiry');
    expect(r.notifier.calls, isNot(contains('expiring')));
  });

  test('a failing watch or notifier never fails the task', () async {
    final r = _Rig();
    await r.seedExpiring();
    r.expiryOverride = () async => throw StateError('db');
    expect(await r.router.route(TaskNames.download), isTrue);
    r.expiryOverride = null;
    r.notifier.throws = true;
    expect(await r.router.route(TaskNames.checkStories), isTrue);
  });

  test('no expiry runner wired: tasks work as before', () async {
    final r = _Rig();
    final bare = TaskRouter(
      runCheck: ({
        required scope,
        required trigger,
        targetId,
        deadline,
      }) async => throw StateError('unused'),
      download: ({deadline, policy = ExtractionPolicy.directOnly}) async =>
          DownloadPendingResult(
            stopReason: DownloadStopReason.completed,
            remaining: 0,
            counts: const [],
            failures: const [],
          ),
      retention: () async => null,
      updateCheck: () async => null,
      settings: r.settings,
      clock: r.clock,
      enqueuer: _NoEnqueue(),
      notifier: r.notifier,
    );
    expect(await bare.route(TaskNames.download), isTrue);
    expect(r.notifier.calls, isNot(contains('expiring')));
  });
}
