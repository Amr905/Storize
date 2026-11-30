// T-066 (FR-83): the story task period follows the targets' intervals.
import 'package:flutter_test/flutter_test.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

import 'composition_rig.dart';

void main() {
  late CompositionRig rig;
  var n = 0;

  tearDown(() => rig.dispose());

  Future<Target> add({
    CheckCadence cadence = CheckCadence.auto,
    String? id,
  }) => rig.composition.targets.insert(
    Target(
      id: Target.unsavedId,
      platform: PlatformId.instagram,
      remoteUserId: id ?? 'u${n++}',
      username: 'user${n++}',
      category: TargetCategory.public,
      postsWatermarkAt: t0,
      addedAt: t0.subtract(const Duration(days: 90)),
      checkCadence: cadence,
    ),
  );

  int lastStoryMin() => rig.scheduler.applyCalls.last.storyMin;

  test('quiet accounts only: the task uses the global interval', () async {
    rig = CompositionRig();
    await rig.settings.update((s) => s.copyWith(storyIntervalMin: 60));
    await add();
    rig.composition.keepScheduleApplied();
    await pumpEventQueue();
    expect(lastStoryMin(), 60);
  });

  test('an Often account switches the task to 15 min, and back', () async {
    rig = CompositionRig();
    await rig.settings.update((s) => s.copyWith(storyIntervalMin: 60));
    final quiet = await add();
    rig.composition.keepScheduleApplied();
    await pumpEventQueue();
    expect(lastStoryMin(), 60);

    final often = await add(cadence: CheckCadence.often);
    await pumpEventQueue();
    expect(lastStoryMin(), 15);

    await rig.composition.targets.update(
      often.copyWith(checkCadence: CheckCadence.rarely),
    );
    await pumpEventQueue();
    expect(lastStoryMin(), 60);
    expect(quiet.checkCadence, CheckCadence.auto);
  });

  test('an active account (auto) switches the task to 15 min', () async {
    rig = CompositionRig();
    await rig.settings.update((s) => s.copyWith(storyIntervalMin: 60));
    final busy = await add();
    for (var i = 0; i < 25; i++) {
      await rig.composition.content.insertIfNew(
        Content(
          id: Content.unsavedId,
          targetId: busy.id,
          kind: ContentKind.story,
          remoteId: 's$i',
          postedAt: rig.clock.now().subtract(Duration(days: i % 5, hours: 1)),
          slideCount: 1,
          detectedAt: rig.clock.now(),
          status: ContentStatus.done,
        ),
        [
          MediaFile(
            id: MediaFile.unsavedId,
            contentId: MediaFile.unsavedContentId,
            slideIndex: 0,
            mediaType: MediaType.photo,
            sourceUrl: 'https://example.invalid/$i',
            status: MediaFileStatus.done,
          ),
        ],
      );
    }
    rig.composition.keepScheduleApplied();
    await pumpEventQueue();
    expect(lastStoryMin(), 15);
  });

  test(
    'a global interval of 15 min stays 15 and is not applied twice',
    () async {
      rig = CompositionRig();
      await rig.settings.update((s) => s.copyWith(storyIntervalMin: 15));
      rig.composition.keepScheduleApplied();
      await pumpEventQueue();
      await add(cadence: CheckCadence.often);
      await pumpEventQueue();
      expect(lastStoryMin(), 15);
      expect(rig.scheduler.applyCalls, hasLength(1));
    },
  );

  test('target changes that keep the period do not re-register', () async {
    rig = CompositionRig();
    await rig.settings.update((s) => s.copyWith(storyIntervalMin: 60));
    final t = await add(cadence: CheckCadence.often);
    rig.composition.keepScheduleApplied();
    await pumpEventQueue();
    expect(rig.scheduler.applyCalls, hasLength(1));
    await rig.composition.targets.update(t.copyWith(note: 'x'));
    await rig.composition.targets.update(
      t.copyWith(lastStoriesCheckAt: rig.clock.now()),
    );
    await pumpEventQueue();
    expect(rig.scheduler.applyCalls, hasLength(1));
  });

  test('a settings change applies even when the period is the same', () async {
    rig = CompositionRig();
    await rig.settings.update((s) => s.copyWith(storyIntervalMin: 60));
    await add(cadence: CheckCadence.often);
    rig.composition.keepScheduleApplied();
    await pumpEventQueue();
    await rig.settings.update((s) => s.copyWith(storyIntervalMin: 120));
    await pumpEventQueue();
    // The settings screen applies the plain interval itself; this call
    // follows it and puts the 15 min period back.
    expect(rig.scheduler.applyCalls, hasLength(2));
    expect(lastStoryMin(), 15);
  });
}
