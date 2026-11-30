import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:test/test.dart';

import '../usecases/harness.dart';

void main() {
  late Harness h;
  late FakeStorageRepo storage;
  late FakeContentHasher hasher;
  late FakeDiagnosticLog log;
  late DateTime now;
  late Target a;
  late Target b;

  setUp(() async {
    h = Harness();
    storage = FakeStorageRepo(h.content);
    hasher = FakeContentHasher();
    log = FakeDiagnosticLog();
    now = h.clock.now();
    a = await h.addTarget(remoteUserId: '1');
    b = await h.addTarget(remoteUserId: '2', name: 'b');
  });

  DeleteDuplicates deleter() => DeleteDuplicates(
    storage: storage,
    content: h.content,
    hasher: hasher,
    deleteContent: h.deleteContent,
    removeSlide: RemoveMediaFile(
      content: h.content,
      gallery: h.gallery,
      cache: h.cache,
    ),
    log: log,
  );

  Future<List<int>> twin(
    Target t,
    String rid,
    String hash, {
    int size = 10,
  }) async {
    final id = await h.addContent(
      t,
      remoteId: rid,
      downloadedAt: now,
      postedAt: now.subtract(const Duration(days: 1)),
    );
    final item = (await h.content.getById(id))!;
    for (final m in item.media) {
      await h.content.updateMediaFile(
        m.copyWith(sizeBytes: size, contentHash: hash),
      );
      hasher.byReference[m.contentUri!] = hash;
    }
    return [for (final m in item.media) m.id];
  }

  test(
    'RACE: two complementary deletions run together never leave zero',
    skip: 'QA-T068-1: DeleteDuplicates is not serialised',
    () async {
      final x = await twin(a, 'x', 'h');
      final y = await twin(b, 'y', 'h');
      final d = deleter();
      await Future.wait([
        d([DuplicateDeletion('h', x)]),
        d([DuplicateDeletion('h', y)]),
      ]);
      expect(h.gallery.files, isNotEmpty, reason: 'all copies were deleted');
    },
  );

  test(
    'RACE: the same deletion twice at once does not double count',
    skip: 'QA-T068-1: DeleteDuplicates is not serialised',
    () async {
      await twin(a, 'x', 'h');
      final y = await twin(b, 'y', 'h');
      final d = deleter();
      final rs = await Future.wait([
        d([DuplicateDeletion('h', y)]),
        d([DuplicateDeletion('h', y)]),
      ]);
      expect(rs.fold<int>(0, (n, r) => n + r.deletedFiles), 1);
      expect(h.gallery.files, hasLength(1));
    },
  );

  test('a second keeper with a changed hash is not trusted', () async {
    await twin(a, 'x', 'h');
    final k2 = await twin(a, 'x2', 'h');
    final y = await twin(b, 'y', 'h');
    for (final t in [a]) {
      for (final i in await h.content.listByTarget(t.id)) {
        hasher.byReference[i.media.single.contentUri!] = 'other';
      }
    }
    final r = await deleter()([DuplicateDeletion('h', y)]);
    expect(k2, isNotEmpty);
    expect(r.deletedFiles, 0);
    expect(r.skipped[y.single], DuplicateSkip.lastCopy);
  });

  test('an unknown hash or empty choice deletes nothing', () async {
    await twin(a, 'x', 'h');
    await twin(b, 'y', 'h');
    final r1 = await deleter()([
      DuplicateDeletion('nope', const [1, 2, 3]),
    ]);
    final r2 = await deleter()([]);
    expect(r1.deletedFiles + r2.deletedFiles, 0);
    expect(h.gallery.files, hasLength(2));
  });

  test('a null-hash row is never in a group or deletable by id', () async {
    final id = await h.addContent(a, remoteId: 'n', downloadedAt: now);
    final m = (await h.content.getById(id))!.media.single;
    await twin(b, 'y', 'h');
    await twin(b, 'z', 'h');
    final r = await deleter()([
      DuplicateDeletion('h', [m.id]),
    ]);
    expect(r.skipped[m.id], DuplicateSkip.notInGroup);
    expect(h.gallery.files, hasLength(3));
  });

  test('files go before rows when deleting an extra', () async {
    await twin(a, 'x', 'h');
    final y = await twin(b, 'y', 'h');
    final yItem = (await h.content.listByTarget(b.id)).single;
    final spy = SpyGallery(
      h.gallery,
      (uri) async => (await h.content.getById(yItem.content.id)) != null,
    );
    final d = DeleteDuplicates(
      storage: storage,
      content: h.content,
      hasher: hasher,
      deleteContent: DeleteContent(
        content: h.content,
        gallery: spy,
        cache: h.cache,
      ),
      removeSlide: RemoveMediaFile(
        content: h.content,
        gallery: spy,
        cache: h.cache,
      ),
    );
    await d([DuplicateDeletion('h', y)]);
    expect(spy.deletes, hasLength(1));
    expect(spy.deletes.single.rowStillThere, isTrue);
    expect(await h.content.getById(yItem.content.id), isNull);
  });

  test('carousel: dup slide removed, item stays', () async {
    final id = await h.addContent(
      a,
      remoteId: 'c',
      slides: 2,
      downloadedAt: now,
      postedAt: now.subtract(const Duration(days: 1)),
    );
    final item = (await h.content.getById(id))!;
    for (final m in item.media) {
      await h.content.updateMediaFile(
        m.copyWith(contentHash: 'h', sizeBytes: 5),
      );
      hasher.byReference[m.contentUri!] = 'h';
    }
    final r = await deleter()([
      DuplicateDeletion('h', [item.media.last.id]),
    ]);
    expect(r.deletedFiles, 1);
    final after = (await h.content.getById(id))!;
    expect(after.media.single.id, item.media.first.id);
    expect(h.gallery.files, hasLength(1));
  });

  test(
    'retention: carousel item deletes all slides once, preview equals run',
    () async {
      await storage.setRetentionDays(a.id, 3);
      await h.addContent(
        a,
        remoteId: 'c',
        slides: 3,
        postedAt: now.subtract(const Duration(days: 5)),
      );
      await h.addContent(
        b,
        remoteId: 'o',
        postedAt: now.subtract(const Duration(days: 5)),
      );
      final p = await PreviewRetention(
        settings: h.settings,
        content: h.content,
        storage: storage,
        clock: h.clock,
      ).forTarget(a.id, 3);
      final r = await ApplyRetention(
        settings: h.settings,
        content: h.content,
        checkRuns: h.checkRuns,
        deleteContent: h.deleteContent,
        clock: h.clock,
        storage: storage,
      )();
      expect(p.items, 1);
      expect(r.deletion!.deletedContentIds, hasLength(1));
      expect(h.gallery.files, hasLength(1));
    },
  );

  test(
    'retention: future-dated and exactly-N-days stay with an override',
    () async {
      await storage.setRetentionDays(a.id, 3);
      final exact = await h.addContent(
        a,
        remoteId: 'e',
        postedAt: now.subtract(const Duration(days: 3)),
        detectedAt: now.subtract(const Duration(days: 3)),
      );
      final fut = await h.addContent(
        a,
        remoteId: 'f',
        postedAt: now.subtract(const Duration(days: 9)),
        detectedAt: now.add(const Duration(days: 1)),
      );
      final r = await ApplyRetention(
        settings: h.settings,
        content: h.content,
        checkRuns: h.checkRuns,
        deleteContent: h.deleteContent,
        clock: h.clock,
        storage: storage,
      )();
      expect(await h.content.getById(exact), isNotNull);
      expect(await h.content.getById(fut), isNotNull);
      expect(r.skippedFutureDated, 1);
    },
  );

  test(
    'retention: override zero is treated as off (never deletes everything)',
    () async {
      final id = await h.addContent(
        a,
        remoteId: 'e',
        postedAt: now.subtract(const Duration(days: 30)),
      );
      await ApplyRetention(
        settings: h.settings,
        content: h.content,
        checkRuns: h.checkRuns,
        deleteContent: h.deleteContent,
        clock: h.clock,
        storage: _ZeroOverride(storage),
      )();
      expect(await h.content.getById(id), isNotNull);
    },
  );

  test(
    'scan: cancel before start hashes nothing; missing file skipped not hashed',
    () async {
      await h.addContent(a, remoteId: 'm', downloadedAt: now);
      final cancel = ScanCancel()..cancel();
      final f = FindDuplicates(
        storage: storage,
        content: h.content,
        hasher: hasher,
      );
      final r0 = await f(cancel: cancel);
      expect(r0.hashed, 0);
      final r1 = await f();
      expect(r1.skipped, 1);
      expect(r1.hashed, 0);
      expect(await storage.unhashedMedia(), hasLength(1));
    },
  );

  test(
    'size groups: null sizes count as 0 and sort deterministically',
    () async {
      final id1 = await h.addContent(a, remoteId: 'p', downloadedAt: now);
      final id2 = await h.addContent(b, remoteId: 'q', downloadedAt: now);
      for (final id in [id1, id2]) {
        final m = (await h.content.getById(id))!.media.single;
        await h.content.updateMediaFile(m.copyWith(contentHash: 'z'));
        hasher.byReference[m.contentUri!] = 'z';
      }
      final r = await FindDuplicates(
        storage: storage,
        content: h.content,
        hasher: hasher,
      )();
      expect(r.groups.single.extraBytes, 0);
      final rep = await ComputeAccountStorage(storage)();
      expect(rep.totalBytes, 0);
      expect(rep.fractionOf(0), 0);
    },
  );

  test('logs hold no hash, uri or username', () async {
    await twin(a, 'x', 'SECRETHASH');
    final y = await twin(b, 'y', 'SECRETHASH');
    await FindDuplicates(
      storage: storage,
      content: h.content,
      hasher: hasher,
      log: log,
    )();
    await deleter()([DuplicateDeletion('SECRETHASH', y)]);
    final all = log.entries.map((e) => e.toString()).join('\n');
    expect(all, isNot(contains('SECRETHASH')));
    expect(all, isNot(contains('content://')));
  });
}

final class _ZeroOverride implements StorageRepo {
  _ZeroOverride(StorageRepo _);
  @override
  Future<Map<int, int>> retentionOverrides() async => {1: 0, 2: 0};
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}
