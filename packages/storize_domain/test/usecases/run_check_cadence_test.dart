import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';
import 'package:test/test.dart';

import '../support.dart' as s;

final DateTime now = DateTime.utc(2026, 12, 20, 12);

RemoteContent remoteStory(String id) => RemoteContent(
  remoteId: id,
  kind: ContentKind.story,
  postedAt: now,
  expiresAt: now.add(const Duration(hours: 24)),
  slides: const [
    RemoteMedia(
      index: 0,
      type: MediaType.photo,
      url: 'https://example.invalid/s',
      width: 10,
      height: 10,
    ),
  ],
);

final class Rig {
  Rig({bool cadence = true}) {
    content = FakeContentRepo(targets: targets);
    run = RunCheck(
      platform: platform,
      signals: FakeContentSignals(),
      targets: targets,
      content: content,
      accounts: accounts,
      checkRuns: checkRuns,
      activity: FakeActivityRepo(clock),
      settings: settings,
      clock: clock,
      storyActivity: cadence ? content : null,
    );
  }

  final platform = FakeContentPlatform();
  final targets = FakeTargetRepo();
  final accounts = FakeAccountRepo();
  final checkRuns = FakeCheckRunRepo();
  final settings = FakeSettingsRepo();
  final clock = FakeClock(now);
  late final FakeContentRepo content;
  late final RunCheck run;

  Future<void> login() => accounts
      .upsert(
        LoginAccount(
          id: LoginAccount.unsavedId,
          platform: PlatformId.instagram,
          remoteUserId: 'me',
          username: 'me',
          status: AccountStatus.active,
          connectedAt: s.t0,
        ),
      )
      .then((_) {});

  /// A target last checked [ago] ago (null: never), with optional override.
  Future<Target> add(
    String id, {
    Duration? ago,
    CheckCadence cadence = CheckCadence.auto,
  }) => targets.insert(
    s
        .target(
          remoteUserId: id,
          username: 'u$id',
          lastStoriesCheckAt: ago == null ? null : now.subtract(ago),
        )
        .copyWith(
          checkCadence: cadence,
          addedAt: now.subtract(const Duration(days: 90)),
        ),
  );

  Future<CheckRunResult> go({
    CheckTrigger trigger = CheckTrigger.periodic,
    int? targetId,
  }) => run(scope: CheckScope.stories, trigger: trigger, targetId: targetId);

  int _mark = 0;

  /// Forgets the calls made so far.
  void mark() => _mark = platform.callsTo('fetchStories').length;

  List<String> get asked => [
    for (final c in platform.callsTo('fetchStories').skip(_mark))
      ...(c.args.first! as List<String>),
  ];
}

void main() {
  late Rig r;
  setUp(() async {
    r = Rig();
    await r.login();
    r.platform.fetchStoriesResults.fallback = const Ok({});
    r.platform.refreshUserResults.fallback = const Ok(
      RemoteUser(
        remoteUserId: '1',
        username: 'u1',
        followedByViewer: true,
        blockedByViewer: false,
      ),
    );
  });

  test('only due targets are checked; quiet ones are not stamped', () async {
    final quiet = await r.add('1', ago: const Duration(hours: 2)); // auto 6 h
    final due = await r.add('2', ago: const Duration(hours: 7));
    final never = await r.add('3');
    final res = await r.go();
    expect(r.asked, unorderedEquals(['3', '2']));
    expect(res.run.targetsChecked, 2);
    expect(
      (await r.targets.getById(quiet.id))!.lastStoriesCheckAt,
      quiet.lastStoriesCheckAt,
    );
    expect((await r.targets.getById(due.id))!.lastStoriesCheckAt, now);
    expect((await r.targets.getById(never.id))!.lastStoriesCheckAt, now);
  });

  test('an active account is due sooner than a quiet one', () async {
    final a = await r.add('1', ago: const Duration(minutes: 20));
    await r.add('2', ago: const Duration(minutes: 20));
    for (var i = 0; i < 25; i++) {
      for (final d in [1, 2, 3, 4]) {
        await r.content.insertIfNew(
          s.content(
            targetId: a.id,
            remoteId: 'x$i-$d',
            postedAt: now.subtract(Duration(days: d, hours: i % 3)),
          ),
          [s.media()],
        );
      }
    }
    await r.go();
    expect(r.asked, ['1']); // 15 min; the other is auto 6 h (none in 30 d)
  });

  test('overrides win: often is due, rarely is not', () async {
    await r.add(
      '1',
      ago: const Duration(minutes: 16),
      cadence: CheckCadence.often,
    );
    await r.add(
      '2',
      ago: const Duration(hours: 5),
      cadence: CheckCadence.rarely,
    );
    await r.add(
      '3',
      ago: const Duration(minutes: 31),
      cadence: CheckCadence.normal,
    );
    await r.go();
    expect(r.asked, unorderedEquals(['1', '3']));
  });

  test('round-robin: least recently checked first among the due', () async {
    await r.add('1', ago: const Duration(hours: 8));
    await r.add('2', ago: const Duration(hours: 20));
    await r.add('3', ago: const Duration(hours: 12));
    await r.add('4', ago: const Duration(hours: 1));
    await r.go();
    expect(r.asked, ['2', '3', '1']);
  });

  test(
    'carry-over: unchecked due targets stay due after a rate limit',
    () async {
      final a = await r.add('1', ago: const Duration(hours: 20));
      final b = await r.add('2', ago: const Duration(hours: 10));
      r.platform.fetchStoriesResults
        ..fallback = null
        ..addFailure(const RateLimited(Duration(minutes: 15)));
      final first = await r.go();
      expect(first.result, CheckResult.rateLimited);
      expect(
        (await r.targets.getById(a.id))!.lastStoriesCheckAt,
        a.lastStoriesCheckAt,
      );
      r.platform.fetchStoriesResults.fallback = const Ok({});
      r.mark();
      await r.go();
      expect(r.asked, ['1', '2']);
      expect((await r.targets.getById(b.id))!.lastStoriesCheckAt, now);
    },
  );

  test('manual check all and one ignore the cadence', () async {
    final a = await r.add('1', ago: const Duration(minutes: 1));
    await r.add('2', ago: const Duration(minutes: 1));
    await r.go(trigger: CheckTrigger.manualAll);
    expect(r.asked, unorderedEquals(['1', '2']));
    r.mark();
    await r.go(trigger: CheckTrigger.manualOne, targetId: a.id);
    expect(r.asked, ['1']);
  });

  test('nothing due: no traffic, no check_run row, no stamps', () async {
    final a = await r.add('1', ago: const Duration(minutes: 5));
    final res = await r.go();
    expect(r.platform.calls, isEmpty);
    expect(await r.checkRuns.lastFinished(CheckScope.stories), isNull);
    expect(res.result, CheckResult.ok);
    expect(res.run.targetsChecked, 0);
    expect(res.newContentIds, isEmpty);
    expect(
      (await r.targets.getById(a.id))!.lastStoriesCheckAt,
      a.lastStoriesCheckAt,
    );
    expect(await r.run.dueStoryCount(), 0);
  });

  test('posts scope is unchanged by the cadence', () async {
    await r.add('1', ago: const Duration(minutes: 1));
    r.platform.fetchNewPostsResults.fallback = const Ok([]);
    await r.run(scope: CheckScope.posts, trigger: CheckTrigger.periodic);
    expect(r.platform.callsTo('fetchNewPosts'), hasLength(1));
  });

  test('without the activity port every target is checked', () async {
    r = Rig(cadence: false);
    await r.login();
    r.platform.fetchStoriesResults.fallback = const Ok({});
    r.platform.refreshUserResults.fallback = const Ok(
      RemoteUser(
        remoteUserId: '1',
        username: 'u1',
        followedByViewer: true,
        blockedByViewer: false,
      ),
    );
    await r.add('1', ago: const Duration(minutes: 1));
    await r.go();
    expect(r.asked, ['1']);
    expect(await r.run.dueStoryCount(), isNull);
  });
}
