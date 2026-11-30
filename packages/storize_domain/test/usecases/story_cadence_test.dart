import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';
import 'package:test/test.dart';

import '../support.dart' as s;

final DateTime now = DateTime.utc(2026, 12, 20, 12);
const Duration normal = Duration(minutes: 30);

Target tgt({
  CheckCadence cadence = CheckCadence.auto,
  DateTime? added,
  DateTime? last,
}) => s
    .target(lastStoriesCheckAt: last)
    .copyWith(
      checkCadence: cadence,
      addedAt: added ?? now.subtract(const Duration(days: 90)),
    );

Duration iv(Target t, [StoryActivity? a]) =>
    StoryCadence.intervalFor(t, now, normal: normal, activity: a);

void main() {
  group('intervalFor (auto)', () {
    test('21+ stories on 3+ days in 7 days: 15 min', () {
      expect(
        iv(tgt(), const StoryActivity(stories7d: 21, days7d: 5)),
        StoryCadence.busy,
      );
    });
    test('7..20 stories: 30 min', () {
      expect(
        iv(tgt(), const StoryActivity(stories7d: 20, days7d: 5)),
        const Duration(minutes: 30),
      );
      expect(
        iv(tgt(), const StoryActivity(stories7d: 7, days7d: 3)),
        const Duration(minutes: 30),
      );
    });
    test('some stories: 60 min', () {
      expect(
        iv(tgt(), const StoryActivity(stories7d: 6, days7d: 6)),
        const Duration(hours: 1),
      );
      expect(
        iv(tgt(), const StoryActivity(stories7d: 1, days7d: 1)),
        const Duration(hours: 1),
      );
    });
    test('a burst on one or two days does not make it busy', () {
      expect(
        iv(tgt(), const StoryActivity(stories7d: 40, days7d: 2)),
        const Duration(hours: 1),
      );
    });
    test('none in 7 days: 3 h; none in 30 days: 6 h', () {
      expect(
        iv(tgt(), const StoryActivity(stories30d: 4)),
        const Duration(hours: 3),
      );
      expect(iv(tgt()), const Duration(hours: 6));
      expect(iv(tgt(), StoryActivity.none), const Duration(hours: 6));
    });
    test('a target added in the last 30 days is never idle', () {
      final fresh = tgt(added: now.subtract(const Duration(days: 5)));
      expect(iv(fresh), const Duration(hours: 3));
    });
  });

  group('intervalFor (override)', () {
    const busy = StoryActivity(stories7d: 50, days7d: 7);
    test('often is 15 min even for a quiet account', () {
      expect(iv(tgt(cadence: CheckCadence.often)), StoryCadence.busy);
    });
    test('rarely is 6 h even for a busy account', () {
      expect(iv(tgt(cadence: CheckCadence.rarely), busy), StoryCadence.idle);
    });
    test('normal is the global interval', () {
      expect(iv(tgt(cadence: CheckCadence.normal), busy), normal);
      expect(
        StoryCadence.intervalFor(
          tgt(cadence: CheckCadence.normal),
          now,
          normal: const Duration(hours: 2),
        ),
        const Duration(hours: 2),
      );
    });
  });

  group('isDue', () {
    test('never checked is due', () {
      expect(StoryCadence.isDue(tgt(), now, StoryCadence.idle), isTrue);
    });
    test('due at the interval minus the slack, not before', () {
      const interval = Duration(minutes: 60);
      final at = now.subtract(interval - StoryCadence.slack);
      expect(StoryCadence.isDue(tgt(last: at), now, interval), isTrue);
      expect(
        StoryCadence.isDue(
          tgt(last: at.add(const Duration(seconds: 1))),
          now,
          interval,
        ),
        isFalse,
      );
    });
  });

  group('needsFastTask', () {
    test('true when any interval is under the global one', () {
      expect(
        StoryCadence.needsFastTask(const [
          Duration(hours: 3),
          Duration(minutes: 15),
        ], normal),
        isTrue,
      );
    });
    test('false when all are at or over it, or the global is 15 min', () {
      expect(StoryCadence.needsFastTask(const [normal], normal), isFalse);
      expect(StoryCadence.needsFastTask(const [], normal), isFalse);
      expect(
        StoryCadence.needsFastTask(const [
          StoryCadence.busy,
        ], StoryCadence.busy),
        isFalse,
      );
    });
  });

  group('FakeContentRepo.storyActivity windows (UTC)', () {
    late FakeTargetRepo targets;
    late FakeContentRepo content;
    late Target t;
    var n = 0;

    setUp(() async {
      targets = FakeTargetRepo();
      content = FakeContentRepo(targets: targets);
      t = await targets.insert(s.target());
    });

    Future<void> story(DateTime at, {ContentKind kind = ContentKind.story}) =>
        content
            .insertIfNew(
              s.content(
                targetId: t.id,
                remoteId: 'r${n++}',
                kind: kind,
                postedAt: at,
              ),
              [s.media()],
            )
            .then((_) {});

    test('counts 7 and 30 day windows and ignores posts', () async {
      await story(now.subtract(const Duration(days: 1)));
      await story(now.subtract(const Duration(days: 8)));
      await story(now.subtract(const Duration(days: 29)));
      await story(now.subtract(const Duration(days: 31)));
      await story(
        now.subtract(const Duration(days: 1)),
        kind: ContentKind.post,
      );
      final a = (await content.storyActivity(now))[t.id]!;
      expect(a, const StoryActivity(stories7d: 1, days7d: 1, stories30d: 3));
    });

    test('days are UTC days', () async {
      await story(DateTime.utc(2026, 12, 18, 23, 30));
      await story(DateTime.utc(2026, 12, 19, 0, 30));
      await story(DateTime.utc(2026, 12, 19, 8));
      // The same instants written in a far zone are the same UTC days.
      await story(DateTime.parse('2026-12-19T20:00:00+14:00'));
      final a = (await content.storyActivity(now))[t.id]!;
      expect(a.days7d, 2);
      expect(a.stories7d, 4);
    });

    test('a target without stories is absent', () async {
      expect(await content.storyActivity(now), isEmpty);
    });
  });
}
