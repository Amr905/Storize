import 'package:flutter_test/flutter_test.dart';
import 'package:storize_domain/storize_domain.dart';

import 'composition_rig.dart';

void main() {
  late CompositionRig rig;

  tearDown(() => rig.dispose());

  group('T-063 request pace in the compositions', () {
    test('a new composition starts at Fast', () {
      rig = CompositionRig();
      final config = rig.composition.governor.config;
      expect((config.callsPerHour, config.burst), (300, 15));
    });

    test('foreground: the governor follows the setting live', () async {
      rig = CompositionRig();
      rig.composition.keepScheduleApplied();
      await pumpEventQueue();
      expect(rig.composition.governor.config.burst, 15);

      await rig.settings.update(
        (s) => s.copyWith(requestPace: RequestPace.gentle),
      );
      await pumpEventQueue();
      var config = rig.composition.governor.config;
      expect((config.callsPerHour, config.burst), (60, 6));
      expect(config.interactiveReserve, 3);

      await rig.settings.update(
        (s) => s.copyWith(requestPace: RequestPace.normal),
      );
      await pumpEventQueue();
      config = rig.composition.governor.config;
      expect((config.callsPerHour, config.burst), (150, 10));
    });

    test('foreground: an unrelated setting leaves the config alone', () async {
      rig = CompositionRig();
      rig.composition.keepScheduleApplied();
      await pumpEventQueue();
      final before = rig.composition.governor.config;
      await rig.settings.update((s) => s.copyWith(notifyPosts: false));
      await pumpEventQueue();
      expect(identical(rig.composition.governor.config, before), isTrue);
    });

    test('background: the pace is read once, at the task start', () async {
      rig = CompositionRig(background: true);
      await rig.settings.update(
        (s) => s.copyWith(requestPace: RequestPace.gentle),
      );
      // Built with the default; nothing watches the setting.
      expect(rig.composition.governor.config.burst, 15);

      await rig.composition.applyRequestPace();
      expect(rig.composition.governor.config.burst, 6);

      await rig.settings.update(
        (s) => s.copyWith(requestPace: RequestPace.normal),
      );
      await pumpEventQueue();
      expect(
        rig.composition.governor.config.burst,
        6,
        reason: 'a running task keeps the pace it started with',
      );
    });
  });
}
