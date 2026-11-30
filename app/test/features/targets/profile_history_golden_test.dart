import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/core/providers.dart';
import 'package:storize_domain/testing.dart';

import '../../ui/golden_helpers.dart';
import 'profile_history_test.dart' show pumpPage, snap, threeVersions;
import 'target_detail_rig.dart';

void main() {
  setUpAll(loadTestFonts);

  for (final b in Brightness.values) {
    testWidgets('profile_history golden (${b.name})', (t) async {
      await pumpPage(t, repo: await threeVersions(1), brightness: b);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/profile_history_${b.name}.png'),
      );
    });

    testWidgets('profile_history_empty golden (${b.name})', (t) async {
      await pumpPage(t, repo: FakeProfileHistoryRepo(), brightness: b);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/profile_history_empty_${b.name}.png'),
      );
    });

    testWidgets('profile_history_row golden (${b.name})', (t) async {
      final rig = DetailRig();
      await rig.addAccount();
      final target = await rig.addTarget('nour_k', displayName: 'Nour K.');
      final repo = await threeVersions(target.id);
      await repo.insert(snap(target.id, DateTime.utc(2026, 11, 21, 1)));
      await pumpDetail(
        t,
        rig: rig,
        targetId: target.id,
        brightness: b,
        size: const Size(400, 1400),
        extra: [profileHistoryRepoProvider.overrideWithValue(repo)],
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/profile_history_row_${b.name}.png'),
      );
    });
  }
}
