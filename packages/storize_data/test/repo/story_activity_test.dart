// T-066 (FR-83): story activity per target over a real drift database, and
// the interval the Health read model reports from it.
import 'package:flutter_test/flutter_test.dart';
import 'package:storize_data/repo/repo.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';

import 'support/builders.dart';
import 'support/harness.dart';

void main() {
  late DriftHarness h;
  final now = DateTime.utc(2026, 12, 20, 12);
  var n = 0;

  setUp(() => h = DriftHarness());
  tearDown(() => h.dispose());

  Future<void> add(
    int targetId,
    DateTime postedAt, {
    ContentKind kind = ContentKind.story,
  }) => h.content
      .insertIfNew(
        aContent(targetId, remoteId: 'r${n++}', kind: kind, postedAt: postedAt),
        [aMedia()],
      )
      .then((_) {});

  test('counts stories in 7 and 30 days and distinct UTC days', () async {
    final t = await h.targets.insert(aTarget());
    await add(t.id, DateTime.utc(2026, 12, 18, 23, 30));
    await add(t.id, DateTime.utc(2026, 12, 19, 0, 30));
    await add(t.id, DateTime.utc(2026, 12, 19, 8));
    await add(t.id, now.subtract(const Duration(days: 8)));
    await add(t.id, now.subtract(const Duration(days: 31)));
    await add(
      t.id,
      now.subtract(const Duration(days: 1)),
      kind: ContentKind.post,
    );
    final a = (await h.content.storyActivity(now))[t.id]!;
    expect(a, const StoryActivity(stories7d: 3, days7d: 2, stories30d: 4));
  });

  test('a target with only old stories is absent; each target apart', () async {
    final old = await h.targets.insert(aTarget());
    final live = await h.targets.insert(aTarget(remoteUserId: 'u-2'));
    await add(old.id, now.subtract(const Duration(days: 40)));
    await add(live.id, now.subtract(const Duration(hours: 3)));
    final m = await h.content.storyActivity(now);
    expect(m.keys, [live.id]);
    expect(m[live.id]!.stories7d, 1);
  });

  test('matches the in-memory fake on the same data', () async {
    final fakeTargets = FakeTargetRepo();
    final fake = FakeContentRepo(targets: fakeTargets);
    final real = await h.targets.insert(aTarget());
    final twin = await fakeTargets.insert(aTarget());
    final times = [
      for (var i = 0; i < 40; i++)
        now.subtract(Duration(hours: i * 19 + 1, minutes: i)),
    ];
    for (final at in times) {
      await add(real.id, at);
      await fake.insertIfNew(
        aContent(twin.id, remoteId: 'f${n++}', postedAt: at),
        [
          aMedia(),
        ],
      );
    }
    expect(
      (await h.content.storyActivity(now))[real.id],
      (await fake.storyActivity(now))[twin.id],
    );
  });

  test(
    'Health reports the interval: auto from activity, override wins',
    () async {
      h.clock.set(now);
      final model = DriftHealthReadModel(
        h.db,
        clock: h.clock,
        settingsRepo: FakeSettingsRepo(),
      );
      final busy = await h.targets.insert(aTarget(remoteUserId: 'b'));
      final quiet = await h.targets.insert(
        aTarget(remoteUserId: 'q')
            .copyWith(addedAt: now.subtract(const Duration(days: 90))),
      );
      final often = await h.targets.insert(
        aTarget(remoteUserId: 'o').copyWith(
          checkCadence: CheckCadence.often,
          addedAt: now.subtract(const Duration(days: 90)),
        ),
      );
      final posts = await h.targets.insert(
        aTarget(remoteUserId: 'p', trackStories: false),
      );
      for (var i = 0; i < 30; i++) {
        await add(
          busy.id,
          now.subtract(Duration(days: i % 5, hours: i % 4 + 1)),
        );
      }
      final s = await model.read();
      final byId = {for (final t in s.targets) t.id: t};
      expect(byId[busy.id]!.storyInterval, StoryCadence.busy);
      expect(byId[quiet.id]!.storyInterval, StoryCadence.idle);
      expect(byId[often.id]!.storyInterval, StoryCadence.busy);
      expect(byId[often.id]!.cadence, CheckCadence.often);
      expect(byId[posts.id]!.storyInterval, isNull);
    },
  );
}
