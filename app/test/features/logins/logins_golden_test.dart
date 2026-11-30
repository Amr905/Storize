// T-071 (FR-88): goldens of the logins screen and of the Health per-login
// rows, light and dark.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/health/health_logins.dart';

import '../../ui/golden_helpers.dart';
import '../health/health_rig.dart';
import '../settings/settings_rig.dart';
import 'logins_rig.dart';

void main() {
  setUpAll(loadTestFonts);

  for (final b in Brightness.values) {
    testWidgets('logins_three golden (${b.name})', (t) async {
      final rig = SettingsRig();
      final logins = await threeLogins(rig);
      await pumpLogins(
        t,
        rig,
        snapshot: loginsSnapshot(await rig.accounts.list()),
        brightness: b,
        size: const Size(400, 1100),
      );
      expect(logins, hasLength(3));
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/logins_three_${b.name}.png'),
      );
    });

    testWidgets('logins_one golden (${b.name})', (t) async {
      final rig = SettingsRig();
      await rig.addAccount(username: 'main_login');
      await pumpLogins(t, rig, brightness: b, size: const Size(400, 500));
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/logins_one_${b.name}.png'),
      );
    });

    testWidgets('health_logins golden (${b.name})', (t) async {
      final rig = SettingsRig();
      await threeLogins(rig);
      final snap = loginsSnapshot(await rig.accounts.list());
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(400, 760);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        healthApp(
          brightness: b,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: HealthLoginRows(logins: snap.logins, now: snap.at),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/health_logins_${b.name}.png'),
      );
    });
  }
}
