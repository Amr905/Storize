import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/storage/duplicates_page.dart';

import '../../ui/golden_helpers.dart';
import 'storage_rig.dart';

Future<StorageRig> _seed() async {
  const mb = 1024 * 1024;
  final rig = StorageRig();
  final a = await rig.settings.addTarget('nour_k');
  final b = await rig.settings.addTarget('client_co');
  final c = await rig.settings.addTarget('studio_x');
  final d = rig.now;
  await rig.save(
    a,
    'a1',
    size: 480 * mb,
    hash: 'h',
    downloadedAt: d.subtract(const Duration(days: 9)),
  );
  await rig.save(
    a,
    'a2',
    size: 480 * mb,
    hash: 'h',
    downloadedAt: d.subtract(const Duration(days: 3)),
  );
  await rig.save(b, 'b1', size: 120 * mb);
  await rig.save(c, 'c1', size: 8 * mb);
  await rig.storage.setRetentionDays(b.id, 30);
  return rig;
}

void main() {
  setUpAll(loadTestFonts);

  for (final b in Brightness.values) {
    testWidgets('storage page golden (${b.name})', (t) async {
      final rig = await _seed();
      await pumpStorage(t, rig, brightness: b);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/storage_page_${b.name}.png'),
      );
    });

    testWidgets('duplicates review golden (${b.name})', (t) async {
      final rig = await _seed();
      await pumpStorage(
        t,
        rig,
        home: const DuplicatesPage(),
        brightness: b,
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/duplicates_page_${b.name}.png'),
      );
    });
  }
}
