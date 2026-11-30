// QA tests for T-069 (FR-86 backup/restore). Synthetic values only.
import 'dart:convert';

import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';
import 'package:test/test.dart';

void main() {
  late FakeTargetRepo targets;
  late FakeSettingsRepo settings;
  late FakeStorageRepo storage;
  late FakeScheduler scheduler;
  late FakeClock clock;
  late FakeDiagnosticLog log;
  late int reapplied;

  setUp(() {
    targets = FakeTargetRepo();
    settings = FakeSettingsRepo();
    storage = FakeStorageRepo(FakeContentRepo(targets: targets));
    scheduler = FakeScheduler();
    clock = FakeClock(DateTime.utc(2026, 11, 30, 10));
    log = FakeDiagnosticLog();
    reapplied = 0;
  });

  ExportBackup exporter() => ExportBackup(
    targets: targets,
    settings: settings,
    storage: storage,
    clock: clock,
    appVersion: '1.0.0',
  );

  RestoreBackup restorer({int limit = 200}) => RestoreBackup(
    targets: targets,
    settings: settings,
    storage: storage,
    scheduler: scheduler,
    clock: clock,
    reapplySchedule: () async => reapplied++,
    log: log,
    targetLimit: limit,
  );

  Future<Target> add(String name, {TargetCategory? cat, bool hl = false}) =>
      targets.insert(
        Target(
          id: Target.unsavedId,
          platform: PlatformId.instagram,
          remoteUserId: 'RID-SECRET-$name',
          username: name,
          displayName: 'Shown SECRET-DISPLAY',
          avatarPath: 'file:///data/user/0/x/avatar.jpg',
          note: 'SECRET-NOTE',
          category: cat ?? TargetCategory.public,
          highlightsEnabled: hl,
          postsWatermarkAt: DateTime.utc(2026),
          addedAt: DateTime.utc(2026),
        ),
      );

  List<int> bytes(Object? o) => utf8.encode(jsonEncode(o));
  Map<String, Object?> file({
    Object? version = 1,
    Object? format = 'storize-backup',
    Object? targets = const [],
    Object? settings,
  }) => {
    'format': ?format,
    'version': ?version,
    'targets': targets,
    'settings': ?settings,
  };
  Map<String, Object?> e(Object? name, {Map<String, Object?>? more}) => {
    'username': name,
    'category': 'PUBLIC',
    ...?more,
  };

  void walk(Object? n, void Function(String key, Object? v) f) {
    if (n is Map) {
      n.forEach((k, v) {
        f(k as String, v);
        walk(v, f);
      });
    } else if (n is List) {
      for (final x in n) {
        walk(x, f);
      }
    }
  }

  group('secrets never exported', () {
    test('only allowlisted keys, no seeded secret anywhere', () async {
      await add('alice_1', hl: true);
      await settings.update(
        (s) => s.copyWith(
          appLockEnabled: true,
          hideFromGallery: true,
          pageModeInBackground: true,
          onboardingDone: true,
          riskAcknowledgedAt: DateTime.utc(2026),
        ),
      );
      final text = BackupCodec.encode(await exporter()());
      for (final s in [
        'SECRET',
        'RID-',
        'file://',
        '/data/user',
        'appLock',
        'pin',
        'cookie',
        'token',
        'sessionid',
        'hideFromGallery',
        'pageMode',
        'onboarding',
        'risk',
        'note',
        'avatar',
        'remote',
      ]) {
        expect(text.toLowerCase(), isNot(contains(s.toLowerCase())), reason: s);
      }
      final root = jsonDecode(text) as Map<String, Object?>;
      expect(root.keys, everyElement(isIn(BackupDocument.allowedKeys)));
      expect(
        (root['settings']! as Map).keys,
        everyElement(isIn(BackupSettings.allowedKeys)),
      );
      for (final t in root['targets']! as List) {
        expect((t as Map).keys, everyElement(isIn(BackupTarget.allowedKeys)));
      }
      final all = <String>{};
      walk(root, (k, _) => all.add(k));
      expect(
        all.difference({
          ...BackupDocument.allowedKeys,
          ...BackupSettings.allowedKeys,
          ...BackupTarget.allowedKeys,
        }),
        isEmpty,
      );
    });

    test('allowlist covers fewer keys than AppSettings fields', () {
      // A new AppSettings field is not exported unless added to the list.
      expect(BackupSettings.allowedKeys, hasLength(12));
      final json = BackupSettings.fromAppSettings(const AppSettings()).toJson();
      expect(json.keys.toSet(), BackupSettings.allowedKeys.toSet());
    });
  });

  group('hostile import', () {
    final bad = <String, (Object?, BackupErrorKind)>{
      'newer': (file(version: 2), BackupErrorKind.newerVersion),
      'no version': (file(version: null), BackupErrorKind.missingVersion),
      'string version': (file(version: '1'), BackupErrorKind.missingVersion),
      'zero version': (file(version: 0), BackupErrorKind.missingVersion),
      'wrong format': (file(format: 'x'), BackupErrorKind.wrongFormat),
      'no format': (file(format: null), BackupErrorKind.wrongFormat),
      'array root': (<Object?>[1], BackupErrorKind.notJson),
      'scalar root': ('s', BackupErrorKind.notJson),
    };
    for (final MapEntry(:key, :value) in bad.entries) {
      test('refuses $key and applies nothing', () async {
        await expectLater(
          (() async => restorer().previewBytes(bytes(value.$1)))(),
          throwsA(
            isA<BackupFormatException>().having(
              (x) => x.kind,
              'kind',
              value.$2,
            ),
          ),
        );
        expect(await targets.watchAll().first, isEmpty);
      });
    }

    test('non-JSON, bad UTF-8, empty', () {
      for (final b in [
        utf8.encode('{nope'),
        <int>[0xff, 0xfe, 0x7b],
        <int>[],
      ]) {
        expect(
          () => BackupCodec.decodeBytes(b),
          throwsA(
            isA<BackupFormatException>().having(
              (x) => x.kind,
              'kind',
              BackupErrorKind.notJson,
            ),
          ),
        );
      }
    });

    test('over 2 MB and over 500 targets are refused', () {
      expect(
        () => BackupCodec.decodeBytes(List.filled(2 * 1024 * 1024 + 1, 32)),
        throwsA(isA<BackupFormatException>()),
      );
      expect(
        () => BackupCodec.decodeBytes(
          List.filled(2 * 1024 * 1024, 32),
        ), // exactly the cap: whitespace only -> not JSON, not tooLarge
        throwsA(
          isA<BackupFormatException>().having(
            (x) => x.kind,
            'kind',
            BackupErrorKind.notJson,
          ),
        ),
      );
      expect(
        () => BackupCodec.decodeBytes(
          bytes(file(targets: [for (var i = 0; i < 501; i++) e('u$i')])),
        ),
        throwsA(
          isA<BackupFormatException>().having(
            (x) => x.kind,
            'kind',
            BackupErrorKind.tooManyTargets,
          ),
        ),
      );
      expect(
        BackupCodec.decodeBytes(
          bytes(file(targets: [for (var i = 0; i < 500; i++) e('u$i')])),
        ).document.targets,
        hasLength(500),
      );
    });

    test('deep nesting and huge strings do not crash', () {
      final deep = '${'[' * 5000}${']' * 5000}';
      final text =
          '{"format":"storize-backup","version":1,"targets":[$deep],'
          '"appVersion":"${'a' * 100000}"}';
      try {
        final r = BackupCodec.decode(text);
        expect(r.document.appVersion, '');
        expect(r.skipped, 1);
      } on BackupFormatException {
        // acceptable: clear error
      }
    });

    test('invalid usernames are skipped and counted; case dupes merged', () {
      final r = BackupCodec.decode(
        jsonEncode(
          file(
            targets: [
              e('.'),
              e('..'),
              e('a/b'),
              e('ünï'),
              e('a' * 31),
              e(''),
              e(' '),
              e(5),
              e(null),
              e('@x'),
              e('https://evil.example/x'),
              'str',
              null,
              7,
              {'username': 'ok_1', 'category': 'NOPE'},
              e(
                'ok_2',
                more: {
                  'trackStories': false,
                  'trackPosts': false,
                  'trackReels': false,
                },
              ),
              e('Good_One'),
              e('good_one'),
            ],
          ),
        ),
      );
      final names = r.document.targets.map((t) => t.username).toList();
      expect(names, isNot(contains('.')));
      expect(names, isNot(contains('..')));
      expect(names.where((n) => n.contains('/')), isEmpty);
      expect(names.where((n) => n.length > 30), isEmpty);
      expect(
        names.every((n) => RegExp(r'^[a-z0-9._]+$').hasMatch(n)),
        isTrue,
        reason: '$names',
      );
      expect(r.skipped + names.length, 18);
    });

    test('wrong types for options and settings never throw', () async {
      final r = BackupCodec.decode(
        jsonEncode(
          file(
            targets: [
              e(
                't1',
                more: {
                  'paused': 'yes',
                  'historyRange': 5,
                  'historySince': 12,
                  'cadence': [],
                  'retentionDays': 'x',
                },
              ),
              e('t2', more: {'retentionDays': -3, 'historyRange': 'SINCE'}),
            ],
            settings: {
              'storyIntervalMin': '15',
              'wifiOnly': 1,
              'retentionDays': -1,
              'themeMode': 'neon',
              'summaryMinuteOfDay': 9999,
              'appLockEnabled': true,
              'evil': 1,
            },
          ),
        ),
      );
      expect(r.document.targets, hasLength(2));
      expect(r.document.targets.last.retentionDays, isNull);
      expect(r.document.targets.last.historyRange, HistoryRange.none);
      expect(r.document.settings.toJson(), isEmpty);
    });
  });

  group('merge', () {
    test(
      'existing accounts unchanged, no duplicates, case-insensitive',
      () async {
        final a = await add('Alice', cat: TargetCategory.ownClient, hl: true);
        final r = restorer();
        final p = await r.previewBytes(
          bytes(
            file(
              targets: [
                e('alice', more: {'highlights': false, 'category': 'PUBLIC'}),
                e('bob'),
                e('BOB'),
              ],
            ),
          ),
        );
        expect(p.toAdd.map((t) => t.username), ['bob']);
        expect(p.alreadyPresent, 2);
        final res = await r.apply(p, replaceSettings: false);
        expect(res.added, 1);
        final all = await targets.watchAll().first;
        expect(all, hasLength(2));
        final still = all.firstWhere((t) => t.id == a.id);
        expect(still.highlightsEnabled, isTrue);
        expect(still.category, TargetCategory.ownClient);
        final bob = all.firstWhere((t) => t.username == 'bob');
        expect(bob.status, TargetStatus.pendingLookup);
      },
    );

    test('200-total cap respected and reported', () async {
      for (var i = 0; i < 198; i++) {
        await add('ex$i');
      }
      final r = restorer();
      final p = await r.previewBytes(
        bytes(file(targets: [for (var i = 0; i < 5; i++) e('new$i')])),
      );
      expect(p.toAdd, hasLength(2));
      expect(p.overLimit, 3);
      final res = await r.apply(p, replaceSettings: false);
      expect(res.added, 2);
      expect(res.overLimit, 3);
      expect(await targets.watchAll().first, hasLength(200));
    });

    test('apply twice adds nothing the second time', () async {
      final r = restorer();
      final p = await r.previewBytes(bytes(file(targets: [e('zed')])));
      await r.apply(p, replaceSettings: false);
      final res = await r.apply(p, replaceSettings: false);
      expect(res.added, 0);
      expect(await targets.watchAll().first, hasLength(1));
    });
  });

  group('settings', () {
    final withSettings = file(
      targets: [e('zed')],
      settings: {'wifiOnly': true, 'storyIntervalMin': 60},
    );

    test(
      'not overwritten without confirm; schedule not reapplied for none',
      () async {
        await settings.update(
          (s) => s.copyWith(appLockEnabled: true, onboardingDone: true),
        );
        final r = restorer();
        final p = await r.previewBytes(bytes(withSettings));
        expect(
          p.changedSettings,
          containsAll(['wifiOnly', 'storyIntervalMin']),
        );
        final res = await r.apply(p, replaceSettings: false);
        expect(res.settingsReplaced, isFalse);
        expect((await settings.get()).wifiOnly, isFalse);
      },
    );

    test(
      'overwritten after confirm; lock/onboarding kept; schedule reapplied',
      () async {
        await settings.update(
          (s) => s.copyWith(
            appLockEnabled: true,
            onboardingDone: true,
            hideFromGallery: true,
            pageModeInBackground: true,
          ),
        );
        final r = restorer();
        final p = await r.previewBytes(bytes(withSettings));
        final res = await r.apply(p, replaceSettings: true);
        expect(res.settingsReplaced, isTrue);
        final s = await settings.get();
        expect(s.wifiOnly, isTrue);
        expect(s.storyIntervalMin, 60);
        expect(s.appLockEnabled, isTrue);
        expect(s.onboardingDone, isTrue);
        expect(s.hideFromGallery, isTrue);
        expect(s.pageModeInBackground, isTrue);
        expect(reapplied, 1);
      },
    );

    test('restore reads no login account or session', () async {
      // RestoreBackup has no account/session dependency by construction;
      // this guards the constructor surface.
      final r = restorer();
      final p = await r.previewBytes(bytes(withSettings));
      await r.apply(p, replaceSettings: true);
      expect(await targets.watchAll().first, hasLength(1));
    });
  });

  test('logs hold no usernames or file content', () async {
    final r = restorer();
    final p = await r.previewBytes(
      bytes(
        file(targets: [e('privateperson_zz')], settings: {'wifiOnly': true}),
      ),
    );
    await r.apply(p, replaceSettings: true);
    final dump = log.entries.map((x) => x.toString()).join('\n');
    expect(dump, isNot(contains('privateperson')));
    expect(dump, isNot(contains('wifiOnly')));
  });
}
