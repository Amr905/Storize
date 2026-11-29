import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/core/providers.dart';
import 'package:storize_model/storize_model.dart';

import '../../ui/golden_helpers.dart';
import 'expiring_badge_test.dart' show FakeContentRepoFor;
import 'targets_rig.dart';

void main() {
  setUpAll(loadTestFonts);

  for (final b in Brightness.values) {
    testWidgets('targets_list_expiring golden (${b.name})', (t) async {
      final rig = TargetsRig();
      await rig.addAccount();
      final content = FakeContentRepoFor(rig);
      final nour = await rig.addTarget(
        'nour_k',
        category: TargetCategory.consented,
        lastStoriesCheckAt: DateTime(2026, 11, 21, 10, 42),
      );
      await rig.addTarget('brandx', category: TargetCategory.public);
      await content.add(
        nour.id,
        rig.clock.now().add(const Duration(minutes: 70)),
        media: MediaFileStatus.failed,
      );
      await content.add(
        nour.id,
        rig.clock.now().add(const Duration(minutes: 95)),
      );
      await pumpTargets(
        t,
        rig: rig,
        brightness: b,
        extra: [contentRepoProvider.overrideWithValue(content.repo)],
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/targets_list_expiring_${b.name}.png'),
      );
    });
  }
}
