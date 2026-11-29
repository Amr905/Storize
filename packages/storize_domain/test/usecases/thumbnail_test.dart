import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';
import 'package:test/test.dart';

import '../support.dart' as s;

String dn({
  required String username,
  required DateTime postedAt,
  required String remoteId,
  required String ext,
  int? slideIndex,
}) => '${username}_$remoteId${slideIndex == null ? '' : '_$slideIndex'}.$ext';

String relDir(String username) => 'Pictures/Storize/$username';

void main() {
  late FakeClock clock;
  late FakeGovernorLeaseRepo leases;
  late FakeTargetRepo targets;
  late FakeContentRepo content;
  late FakeActivityRepo activity;
  late FakeContentPlatform platform;
  late FakeMediaCache cache;
  late FakeGalleryStore gallery;
  late FakeThumbnailMaker maker;
  late FakeDiagnosticLog log;
  late Target alice;

  ThumbnailService service({int maxRemoteBytes = 2 * 1024 * 1024}) =>
      ThumbnailService(
        maker: maker,
        cache: cache,
        content: content,
        gallery: gallery,
        platform: platform,
        log: log,
        maxRemoteBytes: maxRemoteBytes,
      );

  DownloadPending build({
    String? Function(MediaFile, Content)? url,
    bool withService = true,
  }) => DownloadPending(
    content: content,
    targets: targets,
    activity: activity,
    platform: platform,
    cache: cache,
    gallery: gallery,
    storage: FakeStorageInfo(),
    clock: clock,
    leases: leases,
    displayName: dn,
    relativeDir: relDir,
    thumbnails: withService ? service() : null,
    thumbnailUrl: url,
  );

  setUp(() async {
    clock = FakeClock(s.t0);
    leases = FakeGovernorLeaseRepo(clock);
    targets = FakeTargetRepo();
    content = FakeContentRepo(targets: targets);
    activity = FakeActivityRepo(clock);
    platform = FakeContentPlatform();
    cache = FakeMediaCache();
    gallery = FakeGalleryStore(cache: cache);
    maker = FakeThumbnailMaker();
    log = FakeDiagnosticLog();
    alice = await targets.insert(s.target());
  });

  Future<int> seedPending({
    MediaType type = MediaType.photo,
    String remoteId = 's1',
  }) async {
    final r = await content.insertIfNew(
      s.content(targetId: alice.id, remoteId: remoteId),
      [s.media(type: type)],
    );
    return r.contentId;
  }

  Future<MediaFile> fileOf(int contentId) async =>
      (await content.getById(contentId))!.media.single;

  /// A DONE row with a file in the gallery and no thumbnail.
  Future<int> seedDone(
    String remoteId, {
    DateTime? at,
    bool file = true,
  }) async {
    final saved = file
        ? await gallery.save(
            sourcePath: 'none',
            relativeDir: 'Pictures/Storize/a',
            displayName: '$remoteId.jpg',
            mime: 'image/jpeg',
          )
        : null;
    final r = await content.insertIfNew(
      s.content(
        targetId: alice.id,
        remoteId: remoteId,
        status: ContentStatus.done,
      ),
      [
        s
            .media(status: MediaFileStatus.done)
            .copyWith(
              contentUri: saved?.uri ?? 'content://media/gone/$remoteId',
              downloadedAt: at,
            ),
      ],
    );
    return r.contentId;
  }

  group('DownloadPending makes the thumbnail', () {
    test('from the thumbnail URL when it is given', () async {
      final id = await seedPending();
      platform
        ..queueMedia([1, 2, 3]) // the media
        ..queueMedia([9, 9]); // the thumbnail
      await build(url: (_, _) => 'https://example.invalid/thumb').run();
      final f = await fileOf(id);
      expect(f.status, MediaFileStatus.done);
      expect(f.thumbPath, isNotNull);
      expect(
        cache.thumbnailBytes(f.id),
        [...FakeThumbnailMaker.bytesPrefix.codeUnits, 9, 9],
      );
      expect(maker.savedFileCalls, isEmpty);
      final urls = [for (final c in platform.callsTo('openMedia')) c.args[0]];
      expect(urls.last, 'https://example.invalid/thumb');
    });

    test('from the saved image when there is no URL', () async {
      final id = await seedPending();
      platform.queueMedia([1, 2, 3]);
      await build().run();
      final f = await fileOf(id);
      expect(f.thumbPath, isNotNull);
      expect(maker.savedFileCalls, [f.contentUri]);
      expect(platform.callsTo('openMedia'), hasLength(1));
    });

    test('from a video frame of the saved file for a video', () async {
      final id = await seedPending(type: MediaType.video);
      platform.queueMedia([1, 2, 3]);
      await build().run();
      final f = await fileOf(id);
      expect(f.thumbPath, isNotNull);
      expect(
        cache.thumbnailBytes(f.id),
        [...FakeThumbnailMaker.filePrefix.codeUnits, ...'video'.codeUnits],
      );
    });

    test('falls back to the saved file when the URL fetch fails', () async {
      final id = await seedPending();
      platform
        ..queueMedia([1, 2, 3])
        ..queueMediaError(const MediaStreamFailure(statusCode: 403));
      await build(url: (_, _) => 'https://example.invalid/thumb').run();
      final f = await fileOf(id);
      expect(f.thumbPath, isNotNull);
      expect(maker.savedFileCalls, [f.contentUri]);
    });

    test('a thumbnail failure does not fail the download', () async {
      final id = await seedPending();
      maker.throwAll = true;
      platform.queueMedia([1, 2, 3]);
      final r = await build().run();
      final f = await fileOf(id);
      expect(f.status, MediaFileStatus.done);
      expect(f.thumbPath, isNull);
      expect(r.failures, isEmpty);
      expect(r.totalFiles, 1);
    });

    test(
      'a maker that returns nothing leaves the row without a thumb',
      () async {
        final id = await seedPending();
        maker.failAll = true;
        platform.queueMedia([1, 2, 3]);
        await build().run();
        expect((await fileOf(id)).thumbPath, isNull);
        expect((await fileOf(id)).status, MediaFileStatus.done);
      },
    );

    test('without a service the download works as before', () async {
      final id = await seedPending();
      platform.queueMedia([1, 2, 3]);
      await build(withService: false).run();
      expect((await fileOf(id)).thumbPath, isNull);
    });

    test('logs carry no URL or path', () async {
      await seedPending();
      maker.throwAll = true;
      platform
        ..queueMedia([1, 2, 3])
        ..queueMediaError(const MediaStreamFailure(statusCode: 403));
      await build(url: (_, _) => 'https://secret.invalid/thumb?sig=abc').run();
      expect(log.entries, isNotEmpty);
      for (final e in log.entries) {
        expect(e.message, isNot(contains('http')));
        expect(e.message, isNot(contains('secret')));
        expect(e.message, isNot(contains('content://')));
        expect(e.message, isNot(contains('/')));
      }
    });

    test('an oversize thumbnail download is dropped', () async {
      final id = await seedPending();
      platform
        ..queueMedia([1, 2, 3])
        ..queueMedia(List<int>.filled(100, 1));
      final dl = DownloadPending(
        content: content,
        targets: targets,
        activity: activity,
        platform: platform,
        cache: cache,
        gallery: gallery,
        storage: FakeStorageInfo(),
        clock: clock,
        leases: leases,
        displayName: dn,
        relativeDir: relDir,
        thumbnails: service(maxRemoteBytes: 10),
        thumbnailUrl: (_, _) => 'https://example.invalid/t',
      );
      await dl.run();
      expect(maker.bytesCalls, 0);
      // The saved file was used instead.
      expect((await fileOf(id)).thumbPath, isNotNull);
    });
  });

  group('backfill', () {
    test('fills rows without a thumbnail from the saved file', () async {
      final a = await seedDone('a');
      final v = await seedDone('b');
      expect(await service().backfill(), 2);
      expect((await fileOf(a)).thumbPath, isNotNull);
      expect((await fileOf(v)).thumbPath, isNotNull);
      expect(await service().backfill(), 0);
    });

    test('works in batches, oldest first, and resumes', () async {
      final ids = <int>[];
      for (var i = 0; i < 5; i++) {
        ids.add(
          await seedDone('r$i', at: s.t0.add(Duration(minutes: 5 - i))),
        );
      }
      final svc = service();
      expect(await svc.backfill(limit: 2), 2);
      // Oldest first: the last seeded rows have the oldest downloadedAt.
      expect((await fileOf(ids[4])).thumbPath, isNotNull);
      expect((await fileOf(ids[3])).thumbPath, isNotNull);
      expect((await fileOf(ids[2])).thumbPath, isNull);
      expect(await svc.backfill(limit: 2), 2);
      expect(await svc.backfill(limit: 2), 1);
      for (final id in ids) {
        expect((await fileOf(id)).thumbPath, isNotNull);
      }
    });

    test('skips rows whose file is missing', () async {
      final gone = await seedDone('gone', file: false);
      final ok = await seedDone('ok');
      expect(await service().backfill(), 1);
      expect((await fileOf(gone)).thumbPath, isNull);
      expect((await fileOf(ok)).thumbPath, isNotNull);
      expect(maker.savedFileCalls, hasLength(1));
    });

    test('a failing row does not block the others', () async {
      await seedDone('a');
      final svc = service();
      maker.failAll = true;
      expect(await svc.backfill(limit: 1), 0);
      maker.failAll = false;
      final b = await seedDone('b');
      expect(await svc.backfill(limit: 1), 1);
      expect((await fileOf(b)).thumbPath, isNotNull);
    });

    test('ignores PENDING rows and rows that already have one', () async {
      await seedPending();
      final done = await seedDone('d');
      final f = await fileOf(done);
      await content.updateMediaFile(f.copyWith(thumbPath: 'x'));
      expect(await service().backfill(), 0);
      expect(maker.savedFileCalls, isEmpty);
    });

    test('a crashing decoder is logged by type only', () async {
      await seedDone('a');
      maker.throwAll = true;
      expect(await service().backfill(), 0);
      expect(log.entries.first.message, contains('StateError'));
      for (final e in log.entries) {
        expect(e.message, isNot(contains('content://')));
      }
    });
  });
}
