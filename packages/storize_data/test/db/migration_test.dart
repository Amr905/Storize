import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storize_data/db/db.dart';
import 'package:storize_data/repo/repo.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

import 'generated/schema.dart';

void main() {
  late SchemaVerifier verifier;

  setUpAll(() => verifier = SchemaVerifier(GeneratedHelper()));

  test('v1 to v2 keeps targets and adds the history defaults', () async {
    final schema = await verifier.schemaAt(1);
    schema.rawDatabase.execute(
      'INSERT INTO target (platform, remote_user_id, username, category, '
      'status, posts_watermark_at, added_at) '
      "VALUES ('INSTAGRAM', 'u-1', 'old_user', 'PUBLIC', 'ACTIVE', 1000, 2000)",
    );
    final db = StorizeDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 5);

    final repo = DriftTargetRepo(db);
    final t = (await repo.getByRemoteUserId(PlatformId.instagram, 'u-1'))!;
    expect(t.username, 'old_user');
    expect(t.historyRange, HistoryRange.none);
    expect(t.historySince, isNull);
    expect(t.historyProgress, isNull);
    expect(t.highlightsEnabled, isFalse);
  });

  test('history fields and highlight kind round-trip on v2', () async {
    final db = StorizeDatabase.forTesting(await verifier.startAt(2));
    addTearDown(db.close);
    final repo = DriftTargetRepo(db);
    final at = DateTime.utc(2026, 11, 24, 9);
    final stored = await repo.insert(
      Target(
        id: Target.unsavedId,
        platform: PlatformId.instagram,
        remoteUserId: 'u-2',
        username: 'new_user',
        category: TargetCategory.public,
        postsWatermarkAt: at,
        addedAt: at,
        historyRange: HistoryRange.since,
        historySince: DateTime.utc(2026),
        highlightsEnabled: true,
        historyProgress: HistoryProgress(
          state: HistoryState.running,
          cursor: 'c1',
          fetched: 12,
          oldestSeenAt: DateTime.utc(2026, 5),
          updatedAt: at,
        ),
      ),
    );
    final back = (await repo.getById(stored.id))!;
    expect(back, stored);
    expect(back.historyProgress?.cursor, 'c1');
    expect(back.historyProgress?.fetched, 12);

    await repo.update(back.copyWith(historyProgress: null));
    expect((await repo.getById(stored.id))!.historyProgress, isNull);
    expect(ContentKind.fromDb('HIGHLIGHT'), ContentKind.highlight);
  });

  test('v2 to v3 keeps content and adds the detail columns', () async {
    final schema = await verifier.schemaAt(2);
    schema.rawDatabase
      ..execute(
        'INSERT INTO target (id, platform, remote_user_id, username, '
        'category, status, posts_watermark_at, added_at) VALUES (1, '
        "'INSTAGRAM', 'u-1', 'old_user', 'PUBLIC', 'ACTIVE', 1000, 2000)",
      )
      ..execute(
        'INSERT INTO content (target_id, kind, remote_id, posted_at, '
        "caption, detected_at, status) VALUES (1, 'POST', 'ZZFAKE_old', 3000, "
        "'ZZFAKE_cap', 4000, 'PENDING')",
      );
    final db = StorizeDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 3);

    final repo = DriftContentRepo(db);
    final old = (await repo.listByTarget(1)).single.content;
    expect(old.caption, 'ZZFAKE_cap');
    expect(old.locationName, isNull);
    expect(old.taggedUsernames, isEmpty);
  });

  test('v3 to v4 keeps targets and adds the check-result columns', () async {
    final schema = await verifier.schemaAt(3);
    schema.rawDatabase.execute(
      'INSERT INTO target (id, platform, remote_user_id, username, '
      'category, status, posts_watermark_at, added_at) VALUES (1, '
      "'INSTAGRAM', 'u-1', 'old_user', 'PUBLIC', 'ACTIVE', 1000, 2000)",
    );
    final db = StorizeDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 5);

    final repo = DriftTargetRepo(db);
    final old = (await repo.getById(1))!;
    expect(old.username, 'old_user');
    expect(old.lastSuccessAt, isNull);
    expect(old.lastCheckOutcome, isNull);
    expect(old.lastCheckCode, isNull);

    final at = DateTime.utc(2026, 11, 27, 8);
    await repo.update(
      old.copyWith(
        lastSuccessAt: at,
        lastCheckOutcome: TargetCheckOutcome.failed,
        lastCheckCode: 'network',
      ),
    );
    final back = (await repo.getById(1))!;
    expect(back.lastSuccessAt, at);
    expect(back.lastCheckOutcome, TargetCheckOutcome.failed);
    expect(back.lastCheckCode, 'network');
  });

  test(
    'v4 to v5 keeps targets and defaults the check frequency to auto',
    () async {
      final schema = await verifier.schemaAt(4);
      schema.rawDatabase.execute(
        'INSERT INTO target (id, platform, remote_user_id, username, '
        'category, status, posts_watermark_at, added_at) VALUES (1, '
        "'INSTAGRAM', 'u-1', 'old_user', 'PUBLIC', 'ACTIVE', 1000, 2000)",
      );
      final db = StorizeDatabase(schema.newConnection());
      addTearDown(db.close);
      await verifier.migrateAndValidate(db, 5);

      final repo = DriftTargetRepo(db);
      final old = (await repo.getById(1))!;
      expect(old.username, 'old_user');
      expect(old.checkCadence, CheckCadence.auto);

      await repo.update(old.copyWith(checkCadence: CheckCadence.rarely));
      expect((await repo.getById(1))!.checkCadence, CheckCadence.rarely);
    },
  );

  test('v5 to v6 keeps targets and adds profile history', () async {
    final schema = await verifier.schemaAt(5);
    schema.rawDatabase.execute(
      'INSERT INTO target (id, platform, remote_user_id, username, category, '
      'status, posts_watermark_at, added_at) VALUES (1, '
      "'INSTAGRAM', 'u-1', 'old_user', 'PUBLIC', 'ACTIVE', 1000, 2000)",
    );
    final db = StorizeDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 6);

    final repo = DriftProfileHistoryRepo(db);
    expect(await repo.latest(1), isNull);
    final at = DateTime.utc(2026, 11, 30, 8);
    await repo.insert(
      ProfileSnapshot(
        id: ProfileSnapshot.unsavedId,
        targetId: 1,
        takenAt: at,
        biography: 'fake bio',
      ),
    );
    expect((await repo.latest(1))!.biography, 'fake bio');
    await repo.setNextDue(1, at);
    expect(await repo.nextDue(1), at);
  });

  test('v6 to v7 keeps data and adds retention and hash columns', () async {
    final schema = await verifier.schemaAt(6);
    schema.rawDatabase.execute(
      'INSERT INTO target (id, platform, remote_user_id, username, category, '
      'status, posts_watermark_at, added_at) VALUES (1, '
      "'INSTAGRAM', 'u-1', 'old_user', 'PUBLIC', 'ACTIVE', 1000, 2000)",
    );
    schema.rawDatabase.execute(
      'INSERT INTO content (id, target_id, kind, remote_id, posted_at, '
      "detected_at, status) VALUES (1, 1, 'STORY', 'r1', 1000, 2000, 'NEW')",
    );
    schema.rawDatabase.execute(
      'INSERT INTO media_file (id, content_id, slide_index, media_type, '
      "source_url, status, attempts, size_bytes) VALUES (1, 1, 0, 'PHOTO', "
      "'https://example.invalid/a', 'DONE', 0, 500)",
    );
    final db = StorizeDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 7);

    final storage = DriftStorageRepo(db);
    expect((await DriftTargetRepo(db).getById(1))!.username, 'old_user');
    expect(await storage.retentionOverrides(), isEmpty);
    expect(await storage.usageByTarget(), [
      const TargetStorageUsage(targetId: 1, bytes: 500, items: 1),
    ]);
    expect(
      (await db.select(db.mediaFiles).get()).single.sizeBytes,
      500,
    );
    expect((await db.select(db.mediaFiles).get()).single.contentHash, isNull);
  });

  test('v7 to v8: the single login becomes primary, state stays', () async {
    final schema = await verifier.schemaAt(7);
    schema.rawDatabase.execute(
      'INSERT INTO login_account (id, platform, remote_user_id, username, '
      'status, connected_at) VALUES (4, '
      "'INSTAGRAM', 'rid-1', 'fake_login', 'ACTIVE', 1000)",
    );
    schema.rawDatabase.execute(
      'INSERT INTO governor_lease (login_account_id, holder, expires_at, '
      'tokens, last_refill_at, backoff_multiplier, backoff_until) '
      "VALUES (4, 'h', 0, 2.5, 1000, 2, 5000)",
    );
    final db = StorizeDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 8);

    final repo = DriftAccountRepo(db);
    final primary = (await repo.getPrimary())!;
    expect(primary.id, 4);
    expect(primary.isPrimary, isTrue);
    expect((await repo.list()).single.id, 4);
    // The governor state is keyed by the same ID: still there.
    final lease = await DriftGovernorLeaseRepo(db, const SystemClock()).read(4);
    expect(lease!.bucket.tokens, 2.5);
    expect(lease.bucket.backoffMultiplier, 2);
  });

  test('v7 to v8 with several rows flags only the newest one', () async {
    final schema = await verifier.schemaAt(7);
    for (final (id, at) in [(1, 1000), (2, 3000), (3, 2000)]) {
      schema.rawDatabase.execute(
        'INSERT INTO login_account (id, platform, remote_user_id, username, '
        "status, connected_at) VALUES ($id, 'INSTAGRAM', 'rid-$id', 'u$id', "
        "'ACTIVE', $at)",
      );
    }
    final db = StorizeDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 8);
    final rows = await DriftAccountRepo(db).list();
    expect([for (final r in rows) r.id], [2, 1, 3]);
    expect([for (final r in rows) r.isPrimary], [true, false, false]);
  });

  test('v7 to v8 with no login adds the column and flags nothing', () async {
    final schema = await verifier.schemaAt(7);
    final db = StorizeDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 8);
    expect(await DriftAccountRepo(db).getPrimary(), isNull);
  });

  test('a fresh install is v7 and has the new columns', () async {
    final db = StorizeDatabase.forTesting(await verifier.startAt(7));
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 7);
    expect(await DriftStorageRepo(db).retentionOverrides(), isEmpty);
  });

  test('a fresh install has the profile history tables', () async {
    final db = StorizeDatabase.forTesting(await verifier.startAt(6));
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 6);
    expect(await DriftProfileHistoryRepo(db).list(1), isEmpty);
  });

  test('a database from a newer build is refused (v99)', () async {
    final db = StorizeDatabase.forTesting(
      NativeDatabase.memory(
        setup: (raw) => raw.execute('PRAGMA user_version = 99'),
      ),
    );
    addTearDown(db.close);
    await expectLater(
      db.customSelect('SELECT 1').get(),
      throwsA(
        isA<DatabaseTooNew>()
            .having((e) => e.found, 'found', 99)
            .having((e) => e.supported, 'supported', db.schemaVersion),
      ),
    );
  });
}
