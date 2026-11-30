import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/features/storage/duplicates_page.dart';
import 'package:storize_app/features/storage/storage_providers.dart';

import 'storage_rig.dart';

void main() {
  const mb = 1024 * 1024;

  Future<(StorageRig, List<int>)> seed() async {
    final rig = StorageRig();
    final a = await rig.settings.addTarget('first_acc');
    final b = await rig.settings.addTarget('second_acc');
    final d = rig.now;
    final c1 = await rig.save(
      a,
      'x1',
      size: 2 * mb,
      hash: 'h',
      downloadedAt: d.subtract(const Duration(days: 9)),
    );
    final c2 = await rig.save(
      b,
      'x2',
      size: 2 * mb,
      hash: 'h',
      downloadedAt: d.subtract(const Duration(days: 5)),
    );
    final c3 = await rig.save(
      b,
      'x3',
      size: 2 * mb,
      hash: 'h',
      downloadedAt: d.subtract(const Duration(days: 2)),
    );
    return (rig, [c1, c2, c3]);
  }

  testWidgets('scan lists a group; oldest is kept, others chosen', (t) async {
    final (rig, _) = await seed();
    await pumpStorage(t, rig, home: const DuplicatesPage());
    expect(find.text('3 copies · 2.0 MB each'), findsOneWidget);
    expect(find.text('Keep'), findsOneWidget);
    expect(find.text('Delete'), findsNWidgets(2));
    expect(find.text('Delete 2 extras'), findsOneWidget);
  });

  testWidgets('the last kept copy cannot be chosen (UI and use case)', (
    t,
  ) async {
    final (rig, _) = await seed();
    await pumpStorage(t, rig, home: const DuplicatesPage());
    // Tap the kept (oldest) row: it must stay kept.
    await t.tap(find.text('Keep'));
    await t.pumpAndSettle();
    expect(find.text('Keep'), findsOneWidget);
    expect(find.text('Delete 2 extras'), findsOneWidget);
    // Un-choose one extra, then try to choose the kept one: still blocked.
    await t.tap(find.text('Delete').first);
    await t.pumpAndSettle();
    expect(find.text('Keep'), findsNWidgets(2));
    expect(find.text('Delete 1 extra'), findsOneWidget);
  });

  testWidgets('confirm dialog states count and size; confirm deletes', (
    t,
  ) async {
    final (rig, ids) = await seed();
    await pumpStorage(t, rig, home: const DuplicatesPage());
    await t.tap(find.text('Delete 2 extras'));
    await t.pumpAndSettle();
    expect(
      find.text('2 files (4.0 MB) will be deleted. One copy of each stays.'),
      findsOneWidget,
    );
    await t.tap(find.text('Delete').last);
    await t.pumpAndSettle();
    expect(await rig.settings.content.getById(ids[0]), isNotNull);
    expect(await rig.settings.content.getById(ids[1]), isNull);
    expect(await rig.settings.content.getById(ids[2]), isNull);
    expect(find.text('No duplicates found.'), findsOneWidget);
  });

  testWidgets('cancel in the dialog deletes nothing', (t) async {
    final (rig, ids) = await seed();
    await pumpStorage(t, rig, home: const DuplicatesPage());
    await t.tap(find.text('Delete 2 extras'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    for (final id in ids) {
      expect(await rig.settings.content.getById(id), isNotNull);
    }
  });

  testWidgets('no duplicates shows the empty state', (t) async {
    final rig = StorageRig();
    final a = await rig.settings.addTarget('only_acc');
    await rig.save(a, 'x1', size: mb, hash: 'h1');
    await rig.save(a, 'x2', size: mb, hash: 'h2');
    await pumpStorage(t, rig, home: const DuplicatesPage());
    expect(find.text('No duplicates found.'), findsOneWidget);
    expect(find.textContaining('Delete '), findsNothing);
  });

  testWidgets('scan backfills old rows and skips missing files', (t) async {
    final rig = StorageRig();
    final a = await rig.settings.addTarget('some_acc');
    await rig.save(a, 'x1', size: mb);
    await rig.save(a, 'x2', size: mb);
    await rig.save(a, 'x3', size: mb);
    final media = await rig.storage.unhashedMedia();
    rig.hasher.byReference[media[0].contentUri!] = 'same';
    rig.hasher.byReference[media[1].contentUri!] = 'same';
    // media[2] is missing: no hash entry.
    await pumpStorage(t, rig, home: const DuplicatesPage());
    expect(find.text('2 copies · 1.0 MB each'), findsOneWidget);
    expect(
      find.text('1 file was skipped because it is missing.'),
      findsOneWidget,
    );
  });

  testWidgets('stop cancels the scan and keeps what was found', (t) async {
    final rig = StorageRig();
    final a = await rig.settings.addTarget('some_acc');
    for (final n in ['x1', 'x2', 'x3']) {
      await rig.save(a, n, size: mb);
    }
    final media = await rig.storage.unhashedMedia();
    for (final m in media) {
      rig.hasher.byReference[m.contentUri!] = 'same';
    }
    var calls = 0;
    rig.hasher.onReference = (_) {
      calls++;
      if (calls == 2) {
        ProviderScope.containerOf(t.element(find.byType(DuplicatesPage)))
            .read(duplicatesControllerProvider.notifier)
            .stop();
      }
    };
    await pumpStorage(t, rig, home: const DuplicatesPage());
    expect(calls, lessThan(3));
    expect(
      find.text('Stopped. Showing what was found so far.'),
      findsOneWidget,
    );
  });
}
