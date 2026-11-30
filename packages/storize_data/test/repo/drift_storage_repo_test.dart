import 'package:flutter_test/flutter_test.dart';
import 'package:storize_data/repo/repo.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

import '../db/db_test_helpers.dart';

void main() {
  Future<void> addSaved(
    DriftContentRepo content,
    int targetId,
    String remoteId, {
    required int size,
    String? uri,
    String? hash,
    MediaFileStatus status = MediaFileStatus.done,
  }) async {
    final r = await content.insertIfNew(
      Content(
        id: Content.unsavedId,
        targetId: targetId,
        kind: ContentKind.story,
        remoteId: remoteId,
        postedAt: t0,
        slideCount: 1,
        detectedAt: t0,
      ),
      [
        MediaFile(
          id: MediaFile.unsavedId,
          contentId: MediaFile.unsavedContentId,
          slideIndex: 0,
          mediaType: MediaType.photo,
          sourceUrl: 'https://example.invalid/$remoteId',
          status: status,
          contentUri: uri ?? 'content://x/$remoteId',
          sizeBytes: size,
          contentHash: hash,
        ),
      ],
    );
    expect(r.isNew, isTrue);
  }

  test('usage sums saved bytes per account and counts items', () async {
    final db = newDb();
    addTearDown(db.close);
    final content = DriftContentRepo(db);
    final storage = DriftStorageRepo(db);
    final a = await addTarget(db, remoteUserId: 'a', username: 'a');
    final b = await addTarget(db, remoteUserId: 'b', username: 'b');
    await addSaved(content, a, '1', size: 100);
    await addSaved(content, a, '2', size: 50);
    await addSaved(content, b, '3', size: 400);
    await addSaved(
      content,
      b,
      '4',
      size: 999,
      status: MediaFileStatus.pending,
    );
    final usage = await storage.usageByTarget();
    expect(usage.toSet(), {
      TargetStorageUsage(targetId: a, bytes: 150, items: 2),
      TargetStorageUsage(targetId: b, bytes: 400, items: 1),
    });
    final report = await ComputeAccountStorage(storage).call();
    expect(report.accounts.first.targetId, b);
    expect(report.totalBytes, 550);
  });

  test('retention override set, listed, cleared; rejects below 1', () async {
    final db = newDb();
    addTearDown(db.close);
    final storage = DriftStorageRepo(db);
    final a = await addTarget(db, remoteUserId: 'a', username: 'a');
    await addTarget(db, remoteUserId: 'b', username: 'b');
    expect(await storage.retentionOverrides(), isEmpty);
    await storage.setRetentionDays(a, 7);
    expect(await storage.retentionOverrides(), {a: 7});
    await storage.setRetentionDays(a, null);
    expect(await storage.retentionOverrides(), isEmpty);
    await storage.setRetentionDays(9999, 3);
    await expectLater(storage.setRetentionDays(a, 0), throwsArgumentError);
  });

  test('hash backfill list, groups of two or more, by hash', () async {
    final db = newDb();
    addTearDown(db.close);
    final content = DriftContentRepo(db);
    final storage = DriftStorageRepo(db);
    final a = await addTarget(db, remoteUserId: 'a', username: 'a');
    await addSaved(content, a, '1', size: 1);
    await addSaved(content, a, '2', size: 1);
    await addSaved(content, a, '3', size: 1, hash: 'h3');
    expect((await storage.unhashedMedia()).length, 2);
    final ids = (await storage.unhashedMedia()).map((m) => m.id).toList();
    await storage.setContentHash(ids[0], 'h1');
    expect(await storage.duplicateGroups(), isEmpty);
    await storage.setContentHash(ids[1], 'h1');
    final groups = await storage.duplicateGroups();
    expect(groups.keys, ['h1']);
    expect(groups['h1']!.map((m) => m.id), ids);
    expect((await storage.mediaByHash('h3')).length, 1);
    expect(await storage.unhashedMedia(), isEmpty);
  });
}
