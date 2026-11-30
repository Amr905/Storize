import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';
import 'package:test/test.dart';

import '../support.dart' as s;
import 'harness.dart';

String _dn({
  required String username,
  required DateTime postedAt,
  required String remoteId,
  required String ext,
  int? slideIndex,
}) => '${username}_$remoteId.$ext';

void main() {
  late Harness h;
  late FakeStorageRepo storage;
  late FakeContentHasher hasher;
  late FakeDiagnosticLog log;
  late DateTime now;
  late Target a;
  late Target b;

  ApplyRetention retention() => ApplyRetention(
    settings: h.settings,
    content: h.content,
    checkRuns: h.checkRuns,
    deleteContent: h.deleteContent,
    clock: h.clock,
    storage: storage,
  );

  PreviewRetention preview() => PreviewRetention(
    settings: h.settings,
    content: h.content,
    storage: storage,
    clock: h.clock,
  );

  setUp(() async {
    h = Harness();
    storage = FakeStorageRepo(h.content);
    hasher = FakeContentHasher();
    log = FakeDiagnosticLog();
    now = h.clock.now();
    a = await h.addTarget(remoteUserId: '1');
    b = await h.addTarget(remoteUserId: '2', name: 'b');
  });

  Future<void> sized(int contentId, int bytes) async {
    final item = (await h.content.getById(contentId))!;
    for (final m in item.media) {
      await h.content.updateMediaFile(m.copyWith(sizeBytes: bytes));
    }
  }

  Future<bool> exists(int id) async => await h.content.getById(id) != null;

  DateTime ago(int days, {int extraMs = 0}) =>
      now.subtract(Duration(days: days, milliseconds: extraMs));

  group('space per account', () {
    test(
      'sums bytes and items per account, biggest first, with a total',
      () async {
        final a1 = await h.addContent(a, remoteId: 'a1');
        final a2 = await h.addContent(a, remoteId: 'a2');
        final b1 = await h.addContent(b, remoteId: 'b1');
        await sized(a1, 100);
        await sized(a2, 50);
        await sized(b1, 400);

        final report = await ComputeAccountStorage(storage).call();

        expect([for (final u in report.accounts) u.targetId], [b.id, a.id]);
        expect(report.accounts.last.bytes, 150);
        expect(report.accounts.last.items, 2);
        expect(report.totalBytes, 550);
        expect(report.totalItems, 3);
        expect(report.fractionOf(400), 1);
        expect(report.fractionOf(150), closeTo(0.375, 1e-9));
      },
    );

    test('empty store gives an empty report and no division by zero', () async {
      final report = await ComputeAccountStorage(storage).call();
      expect(report.accounts, isEmpty);
      expect(report.fractionOf(0), 0);
    });

    test('ties sort by items, then id', () async {
      await sized(await h.addContent(b, remoteId: 'b1'), 10);
      await sized(await h.addContent(a, remoteId: 'a1'), 10);
      final report = await ComputeAccountStorage(storage).call();
      expect([for (final u in report.accounts) u.targetId], [a.id, b.id]);
    });
  });

  group('effective retention', () {
    test('an override beats the global value', () async {
      await h.settings.update((x) => x.copyWith(retentionDays: 30));
      await storage.setRetentionDays(a.id, 3);
      final inA = await h.addContent(a, remoteId: 'a', postedAt: ago(5));
      final inB = await h.addContent(b, remoteId: 'b', postedAt: ago(5));

      await retention()();

      expect(await exists(inA), isFalse);
      expect(await exists(inB), isTrue);
    });

    test('null follows the global value', () async {
      await h.settings.update((x) => x.copyWith(retentionDays: 3));
      await storage.setRetentionDays(a.id, 90);
      await storage.setRetentionDays(a.id, null);
      final inA = await h.addContent(a, remoteId: 'a', postedAt: ago(5));

      await retention()();

      expect(await exists(inA), isFalse);
    });

    test('an override works when the global setting is off', () async {
      await storage.setRetentionDays(a.id, 7);
      final old = await h.addContent(a, remoteId: 'a', postedAt: ago(10));
      final other = await h.addContent(b, remoteId: 'b', postedAt: ago(1000));

      final result = await retention()();

      expect(result.skipped, isNull);
      expect(await exists(old), isFalse);
      expect(await exists(other), isTrue);
    });

    test(
      'a longer override keeps what the global value would delete',
      () async {
        await h.settings.update((x) => x.copyWith(retentionDays: 3));
        await storage.setRetentionDays(a.id, 90);
        final keep = await h.addContent(a, remoteId: 'a', postedAt: ago(10));
        final gone = await h.addContent(b, remoteId: 'b', postedAt: ago(10));

        await retention()();

        expect(await exists(keep), isTrue);
        expect(await exists(gone), isFalse);
      },
    );

    test('no global value and no override is disabled', () async {
      final result = await retention()();
      expect(result.skipped, RetentionSkip.disabled);
    });

    test(
      'boundary: exactly N days is kept, N days and 1 ms is deleted',
      () async {
        await storage.setRetentionDays(a.id, 7);
        final exact = await h.addContent(a, remoteId: 'e', postedAt: ago(7));
        final older = await h.addContent(
          a,
          remoteId: 'o',
          postedAt: ago(7, extraMs: 1),
        );

        await retention()();

        expect(await exists(exact), isTrue);
        expect(await exists(older), isFalse);
      },
    );

    test('guard: downloaded recently is kept (isRetentionEligible)', () async {
      await storage.setRetentionDays(a.id, 7);
      final fresh = await h.addContent(
        a,
        remoteId: 'f',
        postedAt: ago(30),
        detectedAt: ago(1),
      );
      await retention()();
      expect(await exists(fresh), isTrue);
    });

    test(
      'guard: future-dated is skipped and counted, rest is deleted',
      () async {
        await storage.setRetentionDays(a.id, 7);
        final future = await h.addContent(
          a,
          remoteId: 'f',
          postedAt: ago(30),
          detectedAt: now.add(const Duration(days: 2)),
        );
        final old = await h.addContent(a, remoteId: 'o', postedAt: ago(30));

        final result = await retention()();

        expect(result.skippedFutureDated, 1);
        expect(await exists(future), isTrue);
        expect(await exists(old), isFalse);
      },
    );

    test(
      'guard: clock skew skips the whole run, also with overrides',
      () async {
        await storage.setRetentionDays(a.id, 7);
        final old = await h.addContent(a, remoteId: 'o', postedAt: ago(30));
        final run = await h.checkRuns.start(
          scope: CheckScope.stories,
          trigger: CheckTrigger.periodic,
          startedAt: now,
        );
        await h.checkRuns.finish(
          run.id,
          finishedAt: now.add(const Duration(hours: 2)),
          result: CheckResult.ok,
        );

        final result = await retention()();

        expect(result.skipped, RetentionSkip.clockSkew);
        expect(await exists(old), isTrue);
      },
    );

    test('files are deleted before rows', () async {
      await storage.setRetentionDays(a.id, 7);
      await h.addContent(a, remoteId: 'o', slides: 2, postedAt: ago(30));
      await retention()();
      expect(h.spy.deletes, hasLength(2));
      expect(h.spy.deletes.every((d) => d.rowStillThere), isTrue);
    });

    test('rejects an override below one day', () async {
      expect(() => storage.setRetentionDays(a.id, 0), throwsArgumentError);
    });

    test(
      'without a storage repo every account follows the global value',
      () async {
        await h.settings.update((x) => x.copyWith(retentionDays: 3));
        final old = await h.addContent(a, remoteId: 'o', postedAt: ago(10));
        await h.retention();
        expect(await exists(old), isFalse);
      },
    );
  });

  group('retention preview parity', () {
    test(
      'preview equals what the run deletes (global, overrides, guards)',
      () async {
        await h.settings.update((x) => x.copyWith(retentionDays: 30));
        await storage.setRetentionDays(b.id, 5);
        final ids = <int>[
          await h.addContent(a, remoteId: 'a1', postedAt: ago(40)),
          await h.addContent(a, remoteId: 'a2', postedAt: ago(10)),
          await h.addContent(b, remoteId: 'b1', postedAt: ago(10)),
          await h.addContent(b, remoteId: 'b2', postedAt: ago(2)),
          await h.addContent(
            b,
            remoteId: 'b3',
            postedAt: ago(20),
            detectedAt: ago(1),
          ),
          await h.addContent(
            b,
            remoteId: 'b4',
            postedAt: ago(20),
            detectedAt: now.add(const Duration(days: 1)),
          ),
        ];
        for (final id in ids) {
          await sized(id, 10);
        }

        final p = await preview().forGlobal(30);
        final before = ids.length;
        await retention()();
        final deleted =
            before -
            [
              for (final id in ids)
                if (await exists(id)) id,
            ].length;

        expect(p.items, deleted);
        expect(p.bytes, deleted * 10);
        expect(deleted, 2);
      },
    );

    test(
      'per-account preview counts only that account and changes nothing',
      () async {
        await h.settings.update((x) => x.copyWith(retentionDays: 30));
        final a1 = await h.addContent(a, remoteId: 'a1', postedAt: ago(10));
        await h.addContent(b, remoteId: 'b1', postedAt: ago(10));
        await sized(a1, 7);

        final p = await preview().forTarget(a.id, 3);

        expect(p, const RetentionPreviewResult(items: 1, bytes: 7));
        expect(await storage.retentionOverrides(), isEmpty);
        expect(await exists(a1), isTrue);
        // Null follows the global 30 days: nothing is that old.
        expect(
          await preview().forTarget(a.id, null),
          const RetentionPreviewResult(items: 0, bytes: 0),
        );
      },
    );

    test('global preview ignores accounts with their own window', () async {
      await storage.setRetentionDays(a.id, 90);
      await h.addContent(a, remoteId: 'a1', postedAt: ago(10));
      final p = await preview().forGlobal(3);
      expect(p.items, 0);
    });
  });

  group('hash on save', () {
    test('the finished part is hashed and the hash stored', () async {
      final clock = h.clock;
      final platform = FakeContentPlatform()..queueMedia([1, 2, 3]);
      final cache = FakeMediaCache();
      final gallery = FakeGalleryStore(cache: cache);
      final targets = FakeTargetRepo();
      final content = FakeContentRepo(targets: targets);
      final alice = await targets.insert(s.target());
      final r = await content.insertIfNew(
        s.content(targetId: alice.id),
        [s.media()],
      );
      DownloadPending build({bool withHasher = true}) => DownloadPending(
        content: content,
        targets: targets,
        activity: FakeActivityRepo(clock),
        platform: platform,
        cache: cache,
        gallery: gallery,
        storage: FakeStorageInfo(),
        clock: clock,
        leases: FakeGovernorLeaseRepo(clock),
        displayName: _dn,
        relativeDir: (u) => 'Pictures/Storize/$u',
        hasher: withHasher ? hasher : null,
      );
      final id = (await content.getById(r.contentId))!.media.single.id;
      hasher.byPath['fake-cache/part/$id.part'] = 'abc123';

      await build().run();

      final file = (await content.getById(r.contentId))!.media.single;
      expect(file.status, MediaFileStatus.done);
      expect(file.contentHash, 'abc123');
      expect(hasher.pathCalls, 1);
    });

    test('a hashing failure does not fail the download', () async {
      final clock = h.clock;
      final cache = FakeMediaCache();
      final targets = FakeTargetRepo();
      final content = FakeContentRepo(targets: targets);
      final alice = await targets.insert(s.target());
      final r = await content.insertIfNew(
        s.content(targetId: alice.id),
        [s.media()],
      );
      hasher.failPath = true;
      await DownloadPending(
        content: content,
        targets: targets,
        activity: FakeActivityRepo(clock),
        platform: FakeContentPlatform()..queueMedia([1, 2, 3]),
        cache: cache,
        gallery: FakeGalleryStore(cache: cache),
        storage: FakeStorageInfo(),
        clock: clock,
        leases: FakeGovernorLeaseRepo(clock),
        displayName: _dn,
        relativeDir: (u) => 'Pictures/Storize/$u',
        hasher: hasher,
      ).run();

      final file = (await content.getById(r.contentId))!.media.single;
      expect(file.status, MediaFileStatus.done);
      expect(file.contentHash, isNull);
    });
  });

  group('duplicates', () {
    FindDuplicates finder() => FindDuplicates(
      storage: storage,
      content: h.content,
      hasher: hasher,
      log: log,
    );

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

    /// Stories whose files all hash to [hash]. Returns the media file ids.
    Future<List<int>> twin(
      Target t,
      String remoteId,
      String hash, {
      DateTime? downloadedAt,
      int size = 10,
      int slides = 1,
      List<String>? hashes,
    }) async {
      final id = await h.addContent(
        t,
        remoteId: remoteId,
        slides: slides,
        downloadedAt: downloadedAt ?? now,
        postedAt: ago(1),
      );
      final item = (await h.content.getById(id))!;
      final ids = <int>[];
      for (final m in item.media) {
        final hh = hashes == null ? hash : hashes[m.slideIndex];
        await h.content.updateMediaFile(
          m.copyWith(sizeBytes: size, contentHash: hh),
        );
        hasher.byReference[m.contentUri!] = hh;
        ids.add(m.id);
      }
      return ids;
    }

    test(
      'groups files with the same hash, oldest copy is the default keep',
      () async {
        final newer = await twin(b, 'n', 'h1', downloadedAt: ago(1));
        final oldest = await twin(a, 'o', 'h1', downloadedAt: ago(9));
        await twin(a, 'x', 'h2');
        await twin(b, 'y', 'h3');

        final r = await finder()();

        expect(r.groups, hasLength(1));
        final g = r.groups.single;
        expect(g.hash, 'h1');
        expect(g.copies.map((c) => c.media.id), [oldest.single, newer.single]);
        expect(g.defaultKeep.media.id, oldest.single);
        expect(g.extraBytes, 10);
      },
    );

    test('a single file is not a group', () async {
      await twin(a, 'o', 'h1');
      expect((await finder()()).groups, isEmpty);
    });

    test(
      'backfill hashes old rows, skips missing files and reports progress',
      () async {
        final id1 = await h.addContent(a, remoteId: 'o1', postedAt: ago(5));
        final id2 = await h.addContent(a, remoteId: 'o2', postedAt: ago(5));
        final id3 = await h.addContent(b, remoteId: 'o3', postedAt: ago(5));
        for (final id in [id1, id2, id3]) {
          final m = (await h.content.getById(id))!.media.single;
          // id2 has no hash entry: its file is missing.
          if (id != id2) hasher.byReference[m.contentUri!] = 'same';
        }
        final seen = <(int, int)>[];

        final r = await finder()(onProgress: (d, t) => seen.add((d, t)));

        expect(r.hashed, 2);
        expect(r.skipped, 1);
        expect(r.cancelled, isFalse);
        expect(seen.first, (0, 3));
        expect(seen.last, (3, 3));
        expect(r.groups, hasLength(1));
        expect(
          (await h.content.getById(id2))!.media.single.contentHash,
          isNull,
        );
      },
    );

    test('a hasher that throws counts as skipped', () async {
      await h.addContent(a, remoteId: 'o1', postedAt: ago(5));
      hasher.onReference = (_) => throw StateError('boom');
      final r = await finder()();
      expect(r.skipped, 1);
      expect(r.hashed, 0);
    });

    test('cancel stops the scan, keeps what was hashed', () async {
      for (var i = 0; i < 4; i++) {
        final id = await h.addContent(a, remoteId: 'c$i', postedAt: ago(5));
        final m = (await h.content.getById(id))!.media.single;
        hasher.byReference[m.contentUri!] = 'same';
      }
      final cancel = ScanCancel();
      hasher.onReference = (_) {
        if (hasher.referenceCalls == 2) cancel.cancel();
      };

      final r = await finder()(cancel: cancel);

      expect(r.cancelled, isTrue);
      expect(r.hashed, 2);
      expect(hasher.referenceCalls, 2);
      expect(r.groups, hasLength(1));
    });

    test('a second scan only hashes files that still have no hash', () async {
      final id = await h.addContent(a, remoteId: 'o1', postedAt: ago(5));
      final m = (await h.content.getById(id))!.media.single;
      hasher.byReference[m.contentUri!] = 'x';
      await finder()();
      await finder()();
      expect(hasher.referenceCalls, 1);
    });

    test(
      'deletes the chosen extras, keeps the other copy, reports bytes',
      () async {
        final keep = await twin(a, 'k', 'h1', downloadedAt: ago(9), size: 25);
        final extra = await twin(b, 'e', 'h1', size: 25);
        final extraContent = (await h.content.getById(
          (await h.content.listByTarget(b.id)).single.content.id,
        ))!;

        final r = await deleter()([DuplicateDeletion('h1', extra)]);

        expect(r.deletedFiles, 1);
        expect(r.freedBytes, 25);
        expect(r.skipped, isEmpty);
        expect(await exists(extraContent.content.id), isFalse);
        expect(
          (await h.content.getById(
            (await h.content.listByTarget(a.id)).single.content.id,
          ))!.media.single.id,
          keep.single,
        );
        expect(h.gallery.files, hasLength(1));
      },
    );

    test(
      'INVARIANT: selecting every copy is rejected by the use case',
      () async {
        final one = await twin(a, 'k', 'h1');
        final two = await twin(b, 'e', 'h1');
        final three = await twin(b, 'f', 'h1');

        final r = await deleter()([
          DuplicateDeletion('h1', [...one, ...two, ...three]),
        ]);

        expect(r.deletedFiles, 0);
        expect(r.skipped.values.toSet(), {DuplicateSkip.lastCopy});
        expect(r.skipped.keys, containsAll([...one, ...two, ...three]));
        expect(h.gallery.files, hasLength(3));
        expect(await h.content.listByTarget(a.id), hasLength(1));
      },
    );

    test(
      'INVARIANT: the choice is merged across entries of one group',
      () async {
        final one = await twin(a, 'k', 'h1');
        final two = await twin(b, 'e', 'h1');

        final r = await deleter()([
          DuplicateDeletion('h1', one),
          DuplicateDeletion('h1', two),
        ]);

        expect(r.deletedFiles, 0);
        expect(h.gallery.files, hasLength(2));
      },
    );

    test(
      'INVARIANT: no verified keeper (its file is gone) deletes nothing',
      () async {
        final keep = await twin(a, 'k', 'h1');
        final extra = await twin(b, 'e', 'h1');
        final keepUri = (await h.content.getById(
          (await h.content.listByTarget(a.id)).single.content.id,
        ))!.media.single.contentUri!;
        hasher.byReference.remove(keepUri);

        final r = await deleter()([DuplicateDeletion('h1', extra)]);

        expect(r.deletedFiles, 0);
        expect(r.skipped[extra.single], DuplicateSkip.lastCopy);
        expect(keep, isNotEmpty);
        expect(h.gallery.files, hasLength(2));
      },
    );

    test('re-verify: an extra whose hash changed is kept', () async {
      await twin(a, 'k', 'h1');
      final extra = await twin(b, 'e', 'h1');
      final uri = (await h.content.listByTarget(b.id))
          .single
          .media
          .single
          .contentUri!;
      hasher.byReference[uri] = 'changed';

      final r = await deleter()([DuplicateDeletion('h1', extra)]);

      expect(r.deletedFiles, 0);
      expect(r.skipped[extra.single], DuplicateSkip.changed);
    });

    test('re-verify: a missing extra is kept and reported', () async {
      await twin(a, 'k', 'h1');
      final extra = await twin(b, 'e', 'h1');
      final uri = (await h.content.listByTarget(b.id))
          .single
          .media
          .single
          .contentUri!;
      hasher.byReference.remove(uri);

      final r = await deleter()([DuplicateDeletion('h1', extra)]);

      expect(r.skipped[extra.single], DuplicateSkip.changed);
      expect(hasher.referenceCalls, greaterThan(0));
    });

    test('an id that is not in the group is skipped', () async {
      await twin(a, 'k', 'h1');
      await twin(b, 'e', 'h1');
      final other = await twin(b, 'o', 'h9');

      final r = await deleter()([DuplicateDeletion('h1', other)]);

      expect(r.deletedFiles, 0);
      expect(r.skipped[other.single], DuplicateSkip.notInGroup);
    });

    test(
      'the hashes are checked again at delete time, not trusted from the scan',
      () async {
        await twin(a, 'k', 'h1');
        final extra = await twin(b, 'e', 'h1');
        hasher.referenceCalls = 0;

        await deleter()([DuplicateDeletion('h1', extra)]);

        // One keeper check and one check of the extra.
        expect(hasher.referenceCalls, 2);
      },
    );

    test('a carousel slide is removed as a slide, other slides stay', () async {
      final keep = await twin(a, 'k', 'dup');
      final slides = await twin(
        b,
        'c',
        'unused',
        slides: 3,
        hashes: ['dup', 'u1', 'u2'],
      );

      final r = await deleter()([
        DuplicateDeletion('dup', [slides.first]),
      ]);

      expect(r.deletedFiles, 1);
      final item = (await h.content.listByTarget(b.id)).single;
      expect(item.media, hasLength(2));
      expect(item.media.map((m) => m.contentHash), ['u1', 'u2']);
      expect(keep, isNotEmpty);
      expect(h.gallery.files, hasLength(3));
    });

    test('a gallery failure keeps the row and reports it', () async {
      await twin(a, 'k', 'h1');
      final extra = await twin(b, 'e', 'h1');
      h.gallery.failNextDelete(const GalleryPermissionDenied());

      final r = await deleter()([DuplicateDeletion('h1', extra)]);

      expect(r.deletedFiles, 0);
      expect(r.skipped[extra.single], DuplicateSkip.failed);
      expect(await h.content.listByTarget(b.id), hasLength(1));
    });

    test('logs carry counts only, never names, paths or uris', () async {
      await twin(a, 'secretname', 'h1');
      final extra = await twin(b, 'secretname2', 'h1');
      await finder()();
      await deleter()([DuplicateDeletion('h1', extra)]);

      expect(log.entries, isNotEmpty);
      for (final e in log.entries) {
        expect(e.message, isNot(contains('secretname')));
        expect(e.message, isNot(contains('content://')));
        expect(e.message, isNot(contains('http')));
        expect(e.message, isNot(contains('Pictures')));
        expect(e.message, isNot(contains(a.username + b.username)));
      }
    });
  });
}
