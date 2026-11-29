import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_domain/storize_domain.dart';

import 'settings_rig.dart';

const _hint =
    'Faster checks send more requests. If Instagram asks to slow down, '
    'Storize pauses automatically. Fast is safest on a dedicated account.';

Finder _option(String label) => find.descendant(
  of: find.byType(RadioListTile<RequestPace>),
  matching: find.text(label),
);

void main() {
  group('T-063 request pace row', () {
    testWidgets('shows Fast by default with the helper text', (t) async {
      final rig = SettingsRig();
      await pumpSettings(t, rig);
      expect(find.text('Request pace'), findsOneWidget);
      expect(find.text(_hint), findsOneWidget);
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'Request pace'),
          matching: find.text('Fast'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the sheet offers Gentle, Normal and Fast and saves one', (
      t,
    ) async {
      final rig = SettingsRig();
      await pumpSettings(t, rig);
      await t.tap(find.widgetWithText(ListTile, 'Request pace'));
      await t.pumpAndSettle();

      final values = t
          .widgetList<RadioListTile<RequestPace>>(
            find.byType(RadioListTile<RequestPace>),
          )
          .map((w) => w.value)
          .toList();
      expect(values, RequestPace.values);
      expect(find.text(_hint), findsNWidgets(2)); // row and sheet

      await t.tap(_option('Gentle'));
      await t.pumpAndSettle();
      expect((await rig.settingsRepo.get()).requestPace, RequestPace.gentle);
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'Request pace'),
          matching: find.text('Gentle'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('dismissing the sheet changes nothing', (t) async {
      final rig = SettingsRig(
        settings: const AppSettings(requestPace: RequestPace.normal),
      );
      await pumpSettings(t, rig);
      await t.tap(find.widgetWithText(ListTile, 'Request pace'));
      await t.pumpAndSettle();
      await t.tapAt(const Offset(10, 10));
      await t.pumpAndSettle();
      expect((await rig.settingsRepo.get()).requestPace, RequestPace.normal);
    });
  });
}
