import 'dart:convert';

import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';
import 'package:test/test.dart';

const _secretCookie = 'SECRET-COOKIE-VALUE-9f3a';
const _secretToken = 'SECRET-TOKEN-b71c';
const _pinHash = 'PIN-HASH-5d2e';
const _loginName = 'login_owner_zz';
const _note = 'PRIVATE-NOTE-text';

void main() {
  late FakeTargetRepo targets;
  late FakeSettingsRepo settings;
  late FakeStorageRepo storage;
  late FakeScheduler scheduler;
  late FakeClock clock;
  late FakeDiagnosticLog log;
  late FakeContentPlatform platform;
  late int reapplied;

  setUp(() {
    targets = FakeTargetRepo();
    settings = FakeSettingsRepo();
    storage = FakeStorageRepo(FakeContentRepo(targets: targets));
    scheduler = FakeScheduler();
    clock = FakeClock(DateTime.utc(2026, 11, 30, 10));
    log = FakeDiagnosticLog();
    platform = FakeContentPlatform();
    reapplied = 0;
  });

  ExportBackup export0() => ExportBackup(
    targets: targets,
    settings: settings,
    storage: storage,
    clock: clock,
    appVersion: '1.2.3',
  );

  RestoreBackup restore0({int limit = RestoreBackup.defaultTargetLimit}) =>
      RestoreBackup(
        targets: targets,
        settings: settings,
        storage: storage,
        scheduler: scheduler,
        clock: clock,
        reapplySchedule: () async => reapplied++,
        log: log,
        targetLimit: limit,
      );

  Future<Target> add(
    String name, {
    TargetStatus status = TargetStatus.active,
    TargetCategory category = TargetCategory.public,
    CheckCadence cadence = CheckCadence.auto,
    bool highlights = false,
    HistoryRange range = HistoryRange.none,
  }) => targets.insert(
    Target(
      id: Target.unsavedId,
      platform: PlatformId.instagram,
      remoteUserId: 'RID-$name',
      username: name,
      displayName: 'Display $name',
      avatarPath: '/data/user/0/app/avatar_$name.jpg',
      note: _note,
      category: category,
      status: status,
      checkCadence: cadence,
      highlightsEnabled: highlights,
      historyRange: range,
      postsWatermarkAt: DateTime.utc(2026),
      addedAt: DateTime.utc(2026),
    ),
  );

  String json(BackupDocument d) => BackupCodec.encode(d);

  Map<String, Object?> file({
    Object? version = 1,
    List<Object?> targets = const [],
    Map<String, Object?>? settings,
    Map<String, Object?> extra = const {},
  }) => {
    'format': 'storize-backup',
    'version': ?version,
    'targets': targets,
    'settings': ?settings,
    ...extra,
  };

  Map<String, Object?> entry(String name, {Map<String, Object?>? more}) => {
    'username': name,
    'category': 'PUBLIC',
    ...?more,
  };

  group('export and round trip', () {
    test(
      'exports accounts, options and settings; restore recreates them',
      () async {
        final a = await add(
          'nour_k',
          category: TargetCategory.ownClient,
          cadence: CheckCadence.often,
          highlights: true,
          range: HistoryRange.days7,
        );
        await add('paused.one', status: TargetStatus.paused);
        await storage.setRetentionDays(a.id, 14);
        await settings.update(
          (s) => s.copyWith(
            wifiOnly: true,
            storyIntervalMin: 60,
            requestPace: RequestPace.gentle,
            notificationMode: NotificationMode.daily,
            summaryTime: const SummaryTime(8, 15),
            retentionDays: 30,
            themeMode: AppThemeMode.dark,
          ),
        );
        final text = json(await export0()());

        // A "new phone": empty repos.
        targets = FakeTargetRepo();
        settings = FakeSettingsRepo();
        storage = FakeStorageRepo(FakeContentRepo(targets: targets));
        final r = restore0();
        final preview = await r.previewBytes(utf8.encode(text));
        expect(preview.toAdd, hasLength(2));
        expect(preview.changedSettings, isNotEmpty);
        final result = await r.apply(preview, replaceSettings: true);

        expect(result.added, 2);
        final all = await targets.watchAll().first;
        final nour = all.firstWhere((t) => t.username == 'nour_k');
        expect(nour.category, TargetCategory.ownClient);
        expect(nour.checkCadence, CheckCadence.often);
        expect(nour.highlightsEnabled, isTrue);
        expect(nour.historyRange, HistoryRange.days7);
        expect(nour.status, TargetStatus.pendingLookup);
        expect(nour.remoteUserId, 'pending:nour_k');
        expect((await storage.retentionOverrides())[nour.id], 14);
        final s = await settings.get();
        expect(s.wifiOnly, isTrue);
        expect(s.storyIntervalMin, 60);
        expect(s.requestPace, RequestPace.gentle);
        expect(s.notificationMode, NotificationMode.daily);
        expect(s.summaryTime, const SummaryTime(8, 15));
        expect(s.retentionDays, 30);
        expect(s.themeMode, AppThemeMode.dark);
      },
    );

    test('file name is storize-backup-YYYYMMDD.json', () {
      expect(
        BackupCodec.fileName(DateTime(2026, 3, 7, 12)),
        'storize-backup-20260307.json',
      );
    });
  });

  group('allowlist', () {
    test('secrets and non-allowlisted data never reach the file', () async {
      await add('nour_k');
      // Everything that must never leave the phone.
      await FakeSessionStore().save(
        1,
        SessionBlob(
          cookies: const {
            'sessionid': _secretCookie,
            'csrftoken': _secretToken,
            'ds_user_id': '1',
          },
          userAgent: 'ua',
          capturedAt: DateTime.utc(2026),
        ),
      );
      await FakeAccountRepo().upsert(
        LoginAccount(
          id: LoginAccount.unsavedId,
          platform: PlatformId.instagram,
          remoteUserId: 'ds-1',
          username: _loginName,
          status: AccountStatus.active,
          connectedAt: DateTime.utc(2026),
        ),
      );
      await settings.update(
        (s) => s.copyWith(
          appLockEnabled: true,
          onboardingDone: true,
          riskAcknowledgedAt: DateTime.utc(2026, 5, 5),
          lastUpdateCheckAt: DateTime.utc(2026, 6, 6),
          hideFromGallery: true,
          pageModeInBackground: true,
        ),
      );
      final text = json(await export0()());
      final decoded = jsonDecode(text) as Map<String, Object?>;

      for (final secret in [
        _secretCookie,
        _secretToken,
        _pinHash,
        _loginName,
        _note,
        'RID-nour_k',
        'avatar_',
        'Display nour_k',
        '/data/',
        '2026-05-05',
        '2026-06-06',
      ]) {
        expect(text, isNot(contains(secret)), reason: secret);
      }
      expect(decoded.keys, unorderedEquals(BackupDocument.allowedKeys));
      for (final t in decoded['targets']! as List<Object?>) {
        expect(
          (t! as Map<String, Object?>).keys,
          unorderedEquals(BackupTarget.allowedKeys),
        );
      }
      final settingsJson = decoded['settings']! as Map<String, Object?>;
      expect(settingsJson.keys, unorderedEquals(BackupSettings.allowedKeys));
      expect(
        settingsJson.keys,
        isNot(
          anyOf(
            contains('appLockEnabled'),
            contains('onboardingDone'),
            contains('hideFromGallery'),
            contains('riskAcknowledgedAt'),
          ),
        ),
      );
    });

    test('restore never changes the app lock or onboarding state', () async {
      await settings.update(
        (s) => s.copyWith(appLockEnabled: true, onboardingDone: true),
      );
      final text = jsonEncode(
        file(
          settings: {
            'appLockEnabled': false,
            'onboardingDone': false,
            'wifiOnly': true,
          },
        ),
      );
      final r = restore0();
      final p = await r.previewBytes(utf8.encode(text));
      await r.apply(p, replaceSettings: true);
      final s = await settings.get();
      expect(s.appLockEnabled, isTrue);
      expect(s.onboardingDone, isTrue);
      expect(s.wifiOnly, isTrue);
    });
  });

  group('format checks', () {
    BackupErrorKind kindOf(String text) {
      try {
        BackupCodec.decode(text);
      } on BackupFormatException catch (e) {
        return e.kind;
      }
      fail('expected BackupFormatException');
    }

    test('garbage, wrong format, missing and newer version', () {
      expect(kindOf('not json {'), BackupErrorKind.notJson);
      expect(kindOf('[1,2]'), BackupErrorKind.notJson);
      expect(
        kindOf(jsonEncode({'format': 'other', 'version': 1})),
        BackupErrorKind.wrongFormat,
      );
      expect(
        kindOf(jsonEncode(file(version: null))),
        BackupErrorKind.missingVersion,
      );
      expect(
        kindOf(jsonEncode(file(version: 'one'))),
        BackupErrorKind.missingVersion,
      );
      expect(
        kindOf(jsonEncode(file(version: 2))),
        BackupErrorKind.newerVersion,
      );
    });

    test('invalid utf-8 bytes are refused', () {
      expect(
        () => BackupCodec.decodeBytes([0xff, 0xfe, 0x00]),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('size cap and target cap', () {
      expect(
        () => BackupCodec.decodeBytes(
          List.filled(BackupCodec.maxBytes + 1, 0x20),
        ),
        throwsA(
          isA<BackupFormatException>().having(
            (e) => e.kind,
            'kind',
            BackupErrorKind.tooLarge,
          ),
        ),
      );
      final many = [
        for (var i = 0; i <= BackupCodec.maxTargets; i++) entry('u$i'),
      ];
      expect(
        kindOf(jsonEncode(file(targets: many))),
        BackupErrorKind.tooManyTargets,
      );
      final ok = [
        for (var i = 0; i < BackupCodec.maxTargets; i++) entry('u$i'),
      ];
      expect(
        BackupCodec.decode(jsonEncode(file(targets: ok))).document.targets,
        hasLength(BackupCodec.maxTargets),
      );
    });

    test('unknown keys are ignored; bad entries skipped and counted', () {
      final r = BackupCodec.decode(
        jsonEncode(
          file(
            extra: {'futureThing': 1},
            settings: {'wifiOnly': true, 'evil': 'x', 'storyIntervalMin': 10},
            targets: [
              entry('good_one', more: {'surprise': true}),
              entry('.'),
              entry('..'),
              entry('a/b'),
              entry('has space'),
              entry('https://instagram.com/x'),
              entry('@at'),
              entry('x' * 31),
              entry('nocat', more: {'category': 'NOPE'}),
              entry(
                'notracks',
                more: {
                  'trackStories': false,
                  'trackPosts': false,
                  'trackReels': false,
                },
              ),
              42,
              entry('UPPER_Case'),
            ],
          ),
        ),
      );
      expect(r.document.targets.map((t) => t.username), [
        'good_one',
        'upper_case',
      ]);
      expect(r.skipped, 10);
      expect(r.document.settings.toJson(), {'wifiOnly': true});
    });
  });

  group('restore', () {
    test(
      'merges case-insensitively without duplicates; existing unchanged',
      () async {
        final existing = await add(
          'Nour_K',
          category: TargetCategory.ownClient,
          cadence: CheckCadence.rarely,
        );
        final text = jsonEncode(
          file(
            targets: [
              entry(
                'nour_k',
                more: {'category': 'PUBLIC', 'cadence': 'OFTEN'},
              ),
              entry('new_a'),
              entry('NEW_A'),
            ],
          ),
        );
        final r = restore0();
        final p = await r.previewBytes(utf8.encode(text));
        expect(p.toAdd.map((t) => t.username), ['new_a']);
        expect(p.alreadyPresent, 2);
        final res = await r.apply(p, replaceSettings: false);
        expect(res.added, 1);
        expect(res.alreadyPresent, 2);
        final all = await targets.watchAll().first;
        expect(all, hasLength(2));
        expect(await targets.getById(existing.id), existing);
        // Restoring again adds nothing.
        final again = await r.apply(
          await r.previewBytes(utf8.encode(text)),
          replaceSettings: false,
        );
        expect(again.added, 0);
        expect(await targets.watchAll().first, hasLength(2));
      },
    );

    test('settings change only after the user confirms', () async {
      final text = jsonEncode(file(settings: {'wifiOnly': true}));
      final r = restore0();
      final p = await r.previewBytes(utf8.encode(text));
      expect(p.changedSettings, ['wifiOnly']);

      final kept = await r.apply(p, replaceSettings: false);
      expect(kept.settingsReplaced, isFalse);
      expect((await settings.get()).wifiOnly, isFalse);

      final replaced = await r.apply(p, replaceSettings: true);
      expect(replaced.settingsReplaced, isTrue);
      expect((await settings.get()).wifiOnly, isTrue);
    });

    test('equal settings are not reported as different', () async {
      final text = jsonEncode(file(settings: {'wifiOnly': false}));
      final p = await restore0().previewBytes(utf8.encode(text));
      expect(p.changedSettings, isEmpty);
    });

    test('over-limit accounts are skipped and reported', () async {
      await add('one');
      final text = jsonEncode(
        file(targets: [entry('two'), entry('three'), entry('four')]),
      );
      final r = restore0(limit: 3);
      final p = await r.previewBytes(utf8.encode(text));
      expect(p.toAdd.map((t) => t.username), ['two', 'three']);
      expect(p.overLimit, 1);
      final res = await r.apply(p, replaceSettings: false);
      expect(res.added, 2);
      expect(res.overLimit, 1);
      expect(await targets.watchAll().first, hasLength(3));
    });

    test('sends no Instagram request; only queues work', () async {
      final text = jsonEncode(file(targets: [entry('new_a')]));
      final r = restore0();
      await r.apply(
        await r.previewBytes(utf8.encode(text)),
        replaceSettings: true,
      );
      expect(platform.calls, isEmpty);
      expect(scheduler.checkNowCalls, hasLength(1));
    });

    test('schedule is re-applied after adding or replacing settings', () async {
      final r = restore0();
      await r.apply(
        await r.previewBytes(utf8.encode(jsonEncode(file()))),
        replaceSettings: true,
      );
      expect(reapplied, 0);
      await r.apply(
        await r.previewBytes(
          utf8.encode(jsonEncode(file(targets: [entry('new_a')]))),
        ),
        replaceSettings: false,
      );
      expect(reapplied, 1);
      await r.apply(
        await r.previewBytes(
          utf8.encode(jsonEncode(file(settings: {'wifiOnly': true}))),
        ),
        replaceSettings: true,
      );
      expect(reapplied, 2);
    });

    test('a failing scheduler does not undo the restore', () async {
      final r = RestoreBackup(
        targets: targets,
        settings: settings,
        storage: storage,
        scheduler: scheduler,
        clock: clock,
        reapplySchedule: () async => throw StateError('boom'),
        log: log,
      );
      final res = await r.apply(
        await r.previewBytes(
          utf8.encode(jsonEncode(file(targets: [entry('new_a')]))),
        ),
        replaceSettings: false,
      );
      expect(res.added, 1);
    });

    test('logs hold counts only, never usernames', () async {
      final text = jsonEncode(
        file(targets: [entry('secret_person_a'), entry('..')]),
      );
      final r = restore0();
      await r.apply(
        await r.previewBytes(utf8.encode(text)),
        replaceSettings: false,
      );
      expect(log.entries, isNotEmpty);
      for (final e in log.entries) {
        expect(e.message, isNot(contains('secret_person')));
      }
    });

    test('new targets get the pending watermark of today', () async {
      final r = restore0();
      await r.apply(
        await r.previewBytes(
          utf8.encode(jsonEncode(file(targets: [entry('new_a')]))),
        ),
        replaceSettings: false,
      );
      final t = (await targets.watchAll().first).single;
      final local = clock.now().toLocal();
      expect(
        t.postsWatermarkAt,
        DateTime(local.year, local.month, local.day).toUtc(),
      );
    });
  });
}
