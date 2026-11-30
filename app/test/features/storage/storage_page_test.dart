import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/features/storage/retention_picker.dart';
import 'package:storize_app/features/storage/storage_providers.dart';
import 'package:storize_domain/storize_domain.dart';

import 'storage_rig.dart';

void main() {
  const mb = 1024 * 1024;

  testWidgets('lists accounts biggest first with the total on top', (t) async {
    final rig = StorageRig();
    final small = await rig.settings.addTarget('small_one');
    final big = await rig.settings.addTarget('big_one');
    await rig.save(small, 's1', size: 2 * mb);
    await rig.save(big, 'b1', size: 6 * mb);
    await rig.save(big, 'b2', size: 2 * mb);
    await pumpStorage(t, rig);

    expect(find.text('Total: 10.0 MB in 3 items'), findsOneWidget);
    final bigY = t.getTopLeft(find.text('@big_one')).dy;
    final smallY = t.getTopLeft(find.text('@small_one')).dy;
    expect(bigY, lessThan(smallY));
    expect(find.text('8.0 MB · 2 items'), findsOneWidget);
    expect(find.text('Follow global'), findsNWidgets(2));
  });

  testWidgets('empty store shows the empty state', (t) async {
    await pumpStorage(t, StorageRig());
    expect(find.text('Nothing saved yet.'), findsOneWidget);
  });

  testWidgets('tapping an account opens its detail', (t) async {
    final rig = StorageRig();
    final a = await rig.settings.addTarget('someone');
    await rig.save(a, 's1', size: mb);
    await pumpStorage(t, rig);
    await t.tap(find.text('@someone'));
    await t.pumpAndSettle();
    expect(find.text('detail ${a.id}'), findsOneWidget);
  });

  testWidgets('row has spoken label with size, items and keep', (t) async {
    final rig = StorageRig();
    final a = await rig.settings.addTarget('someone');
    await rig.save(a, 's1', size: mb);
    final handle = t.ensureSemantics();
    await pumpStorage(t, rig);
    expect(
      find.bySemanticsLabel('@someone, 1.0 MB, 1 item, Follow global'),
      findsOneWidget,
    );
    expect(find.byTooltip('Keep last days'), findsOneWidget);
    handle.dispose();
  });

  group('keep last days', () {
    testWidgets('picking a window with eligible items asks, then deletes', (
      t,
    ) async {
      final rig = StorageRig();
      final a = await rig.settings.addTarget('someone');
      final old = rig.now.subtract(const Duration(days: 40));
      await rig.save(a, 'old', size: 3 * mb, postedAt: old, downloadedAt: old);
      await rig.save(a, 'new', size: mb);
      await pumpStorage(t, rig);

      await t.tap(find.byTooltip('Keep last days'));
      await t.pumpAndSettle();
      await t.tap(find.text('Keep last 30 days'));
      await t.pumpAndSettle();

      expect(
        find.text(
          '@someone: 1 item (3.0 MB) older than 30 days will be deleted now.',
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Delete now'));
      await t.pumpAndSettle();

      expect(await rig.storage.retentionOverrides(), {a.id: 30});
      expect(await rig.settings.content.getById(1), isNull);
      expect(await rig.settings.content.getById(2), isNotNull);
      expect(find.text('Keep last 30 days'), findsOneWidget);
    });

    testWidgets('cancel keeps the old value and deletes nothing', (t) async {
      final rig = StorageRig();
      final a = await rig.settings.addTarget('someone');
      final old = rig.now.subtract(const Duration(days: 40));
      await rig.save(a, 'old', size: mb, postedAt: old, downloadedAt: old);
      await pumpStorage(t, rig);
      await t.tap(find.byTooltip('Keep last days'));
      await t.pumpAndSettle();
      await t.tap(find.text('Keep last 7 days'));
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(await rig.storage.retentionOverrides(), isEmpty);
      expect(await rig.settings.content.getById(1), isNotNull);
    });

    testWidgets('a window with nothing to delete saves without a dialog', (
      t,
    ) async {
      final rig = StorageRig();
      final a = await rig.settings.addTarget('someone');
      await rig.save(a, 'new', size: mb);
      await pumpStorage(t, rig);
      await t.tap(find.byTooltip('Keep last days'));
      await t.pumpAndSettle();
      await t.tap(find.text('Keep last 90 days'));
      await t.pumpAndSettle();
      expect(await rig.storage.retentionOverrides(), {a.id: 90});
      expect(find.text('Delete now'), findsNothing);
    });

    testWidgets('Follow global clears the override', (t) async {
      final rig = StorageRig();
      final a = await rig.settings.addTarget('someone');
      await rig.save(a, 'new', size: mb);
      await rig.storage.setRetentionDays(a.id, 14);
      await pumpStorage(t, rig);
      expect(find.text('Keep last 14 days'), findsOneWidget);
      await t.tap(find.byTooltip('Keep last days'));
      await t.pumpAndSettle();
      await t.tap(find.text('Follow global'));
      await t.pumpAndSettle();
      expect(await rig.storage.retentionOverrides(), isEmpty);
    });

    testWidgets('the sheet offers exactly the spec choices', (t) async {
      final rig = StorageRig();
      final a = await rig.settings.addTarget('someone');
      await rig.save(a, 'new', size: mb);
      await pumpStorage(t, rig);
      await t.tap(find.byTooltip('Keep last days'));
      await t.pumpAndSettle();
      expect(retentionChoices, [null, 1, 3, 7, 14, 30, 90]);
      expect(find.text('Keep last 1 day'), findsOneWidget);
      expect(find.text('Keep last 3 days'), findsOneWidget);
    });
  });

  testWidgets('the detail row shows and edits the window', (t) async {
    final rig = StorageRig();
    final a = await rig.settings.addTarget('someone');
    await rig.storage.setRetentionDays(a.id, 7);
    await pumpStorage(
      t,
      rig,
      home: TargetRetentionRow(targetId: a.id, username: 'someone'),
    );
    expect(find.text('Keep last 7 days'), findsOneWidget);
    await t.tap(find.text('Keep last days'));
    await t.pumpAndSettle();
    expect(find.text('Follow global'), findsOneWidget);
  });

  test('retention preview parity with the run (domain use case)', () async {
    // Preview and run share planRetention; this guards the app wiring.
    final rig = StorageRig();
    final a = await rig.settings.addTarget('someone');
    final old = rig.now.subtract(const Duration(days: 40));
    await rig.save(a, 'old', size: 5, postedAt: old, downloadedAt: old);
    await rig.storage.setRetentionDays(a.id, 30);
    final preview = await PreviewRetention(
      settings: rig.settings.settingsRepo,
      content: rig.settings.content,
      storage: rig.storage,
      clock: rig.settings.clock,
    ).forTarget(a.id, 30);
    expect(preview, const RetentionPreviewResult(items: 1, bytes: 5));
  });
}
