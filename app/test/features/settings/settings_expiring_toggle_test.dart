import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_domain/storize_domain.dart';

import 'settings_rig.dart';

Finder _toggle() => find.widgetWithText(SwitchListTile, 'Expiring stories');

void main() {
  group('FR-82 Expiring stories toggle', () {
    testWidgets('is on by default, with a hint, and turns off and on', (
      t,
    ) async {
      final rig = SettingsRig();
      await pumpSettings(t, rig);
      await t.ensureVisible(_toggle());
      expect(t.widget<SwitchListTile>(_toggle()).value, isTrue);
      expect(
        find.text(
          "Alert when a story expires within 2 hours and isn't saved yet.",
        ),
        findsOneWidget,
      );

      await t.tap(_toggle());
      await t.pumpAndSettle();
      expect((await rig.settingsRepo.get()).notifyExpiring, isFalse);
      expect(t.widget<SwitchListTile>(_toggle()).value, isFalse);

      await t.tap(_toggle());
      await t.pumpAndSettle();
      expect((await rig.settingsRepo.get()).notifyExpiring, isTrue);
    });

    testWidgets('shows in every notification mode', (t) async {
      for (final mode in NotificationMode.values) {
        final rig = SettingsRig(settings: AppSettings(notificationMode: mode));
        await pumpSettings(t, rig);
        expect(_toggle(), findsOneWidget, reason: mode.name);
      }
    });

    testWidgets('shows the stored off state', (t) async {
      final rig = SettingsRig(
        settings: const AppSettings(notifyExpiring: false),
      );
      await pumpSettings(t, rig);
      await t.ensureVisible(_toggle());
      expect(t.widget<SwitchListTile>(_toggle()).value, isFalse);
    });
  });
}
