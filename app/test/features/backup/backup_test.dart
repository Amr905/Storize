import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/backup/backup_file_gateway.dart';
import 'package:storize_app/features/backup/restore_preview_sheet.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';
import 'package:storize_platform_android/storize_platform_android.dart';

import '../../ui/golden_helpers.dart';
import '../settings/settings_rig.dart';

class _Gateway implements BackupFileGateway {
  Uint8List? picked;
  final List<(String, String)> shared = [];
  final List<(String, String)> saved = [];

  @override
  Future<Uint8List?> pick() async => picked;

  @override
  Future<void> share(String name, Uint8List bytes) async =>
      shared.add((name, utf8.decode(bytes)));

  @override
  Future<bool> save(String name, Uint8List bytes) async {
    saved.add((name, utf8.decode(bytes)));
    return true;
  }
}

RestorePreview _preview({
  int add = 2,
  int present = 1,
  int over = 0,
  int invalid = 0,
  List<String> changed = const ['wifiOnly', 'storyIntervalMin'],
}) => RestorePreview(
  document: BackupDocument(
    exportedAt: DateTime.utc(2026, 11, 30),
    appVersion: '1.0.0',
    targets: const [],
    settings: BackupSettings.fromAppSettings(const AppSettings()),
  ),
  toAdd: [
    for (var i = 0; i < add; i++)
      BackupTarget(username: 'user_$i', category: TargetCategory.public),
  ],
  alreadyPresent: present,
  overLimit: over,
  invalid: invalid,
  changedSettings: changed,
);

Future<void> _pumpSheet(
  WidgetTester t,
  RestorePreview p, {
  Brightness brightness = Brightness.light,
  ValueChanged<bool?>? onResult,
}) async {
  t.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(400, 640);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: brightness == Brightness.light
          ? StorizeTheme.light()
          : StorizeTheme.dark(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                final v = await showRestorePreviewSheet(context, p);
                onResult?.call(v);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

/// Taps [f] and lets the use cases finish: they read repo streams with real
/// async, so the tap runs in `runAsync`.
Future<void> _tapReal(WidgetTester t, Finder f) async {
  await t.runAsync(() async {
    await t.tap(f);
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadTestFonts);

  group('preview sheet', () {
    for (final b in Brightness.values) {
      testWidgets('golden (${b.name})', (t) async {
        await _pumpSheet(
          t,
          _preview(over: 1, invalid: 2),
          brightness: b,
        );
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/restore_preview_${b.name}.png'),
        );
      });
    }

    testWidgets('settings are kept unless the switch is turned on', (t) async {
      bool? result;
      var calls = 0;
      await _pumpSheet(
        t,
        _preview(),
        onResult: (v) {
          result = v;
          calls++;
        },
      );
      expect(find.text("Replace my settings with the backup's?"), findsOne);
      await t.tap(find.text('Restore'));
      await t.pumpAndSettle();
      expect(calls, 1);
      expect(result, isFalse);
    });

    testWidgets('turning the switch on returns true', (t) async {
      bool? result;
      await _pumpSheet(t, _preview(), onResult: (v) => result = v);
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      await t.tap(find.text('Restore'));
      await t.pumpAndSettle();
      expect(result, isTrue);
    });

    testWidgets('cancel returns null', (t) async {
      var calls = 0;
      bool? result = true;
      await _pumpSheet(
        t,
        _preview(),
        onResult: (v) {
          result = v;
          calls++;
        },
      );
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(calls, 1);
      expect(result, isNull);
    });

    testWidgets('nothing to restore disables the button', (t) async {
      await _pumpSheet(t, _preview(add: 0, present: 3, changed: const []));
      expect(find.text('Nothing to restore from this file.'), findsOne);
      final button = t.widget<ButtonStyleButton>(
        find.ancestor(
          of: find.text('Restore'),
          matching: find.bySubtype<ButtonStyleButton>(),
        ),
      );
      expect(button.onPressed, isNull);
    });
  });

  group('settings rows', () {
    Future<(SettingsRig, _Gateway)> pumpPage(WidgetTester t) async {
      final rig = SettingsRig();
      final gateway = _Gateway();
      await pumpSettings(
        t,
        rig,
        extra: [backupFileGatewayProvider.overrideWithValue(gateway)],
      );
      return (rig, gateway);
    }

    testWidgets('export offers share and save with the dated file name', (
      t,
    ) async {
      final (rig, gateway) = await pumpPage(t);
      await rig.addTarget('nour_k');
      await t.scrollUntilVisible(
        find.text('Export backup'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await _tapReal(t, find.text('Export backup'));
      await _tapReal(t, find.text('Share'));
      expect(gateway.shared, hasLength(1));
      expect(gateway.shared.single.$1, 'storize-backup-20261121.json');
      expect(gateway.shared.single.$2, contains('nour_k'));
      expect(gateway.shared.single.$2, isNot(contains('uid-nour_k')));
    });

    testWidgets('restore of garbage shows an error and changes nothing', (
      t,
    ) async {
      final (rig, gateway) = await pumpPage(t);
      gateway.picked = Uint8List.fromList(utf8.encode('not a backup'));
      await t.scrollUntilVisible(
        find.text('Restore from file'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await _tapReal(t, find.text('Restore from file'));
      expect(find.text('This file is not a Storize backup.'), findsOne);
      expect(await t.runAsync(() => rig.targets.watchAll().first), isEmpty);
    });

    testWidgets('newer version shows the update hint', (t) async {
      final (_, gateway) = await pumpPage(t);
      gateway.picked = Uint8List.fromList(
        utf8.encode(jsonEncode({'format': 'storize-backup', 'version': 9})),
      );
      await t.scrollUntilVisible(
        find.text('Restore from file'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await _tapReal(t, find.text('Restore from file'));
      expect(find.textContaining('newer version of Storize'), findsOne);
    });

    testWidgets('restore adds new accounts after the preview', (t) async {
      final (rig, gateway) = await pumpPage(t);
      await rig.addTarget('already');
      gateway.picked = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'format': 'storize-backup',
            'version': 1,
            'targets': [
              {'username': 'Already', 'category': 'PUBLIC'},
              {'username': 'fresh_one', 'category': 'PUBLIC'},
              {'username': '..', 'category': 'PUBLIC'},
            ],
          }),
        ),
      );
      await t.scrollUntilVisible(
        find.text('Restore from file'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await _tapReal(t, find.text('Restore from file'));
      expect(find.text('1 new account will be added'), findsOne);
      expect(find.textContaining('already tracked'), findsOne);
      expect(find.textContaining('not valid'), findsOne);
      await _tapReal(t, find.text('Restore'));
      final all = await t.runAsync(() => rig.targets.watchAll().first);
      final names = [for (final x in all!) x.username];
      expect(names, ['already', 'fresh_one']);
    });

    testWidgets('a missing file screen tells the user', (t) async {
      final rig = SettingsRig();
      await pumpSettings(t, rig);
      await t.scrollUntilVisible(
        find.text('Restore from file'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await _tapReal(t, find.text('Restore from file'));
      expect(find.textContaining('No app on your phone'), findsOne);
    });
  });

  group('platform gateway', () {
    const channel = MethodChannel('test/backup');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final bytes = Uint8List.fromList([1, 2, 3]);

    PlatformBackupFileGateway gatewayWith(
      Future<Object?> Function(MethodCall) handler,
    ) {
      messenger.setMockMethodCallHandler(channel, handler);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      return PlatformBackupFileGateway(StorizePlatformAndroid(backup: channel));
    }

    test('save, pick and share reach the plugin', () async {
      final calls = <String>[];
      final g = gatewayWith((c) async {
        calls.add(c.method);
        return c.method == 'pickBackup' ? bytes : true;
      });
      expect(await g.save('a.json', bytes), isTrue);
      expect(await g.pick(), bytes);
      await g.share('a.json', bytes);
      expect(calls, ['saveBackup', 'pickBackup', 'shareBackup']);
    });

    test('cancelled pick is null and cancelled save is false', () async {
      final g = gatewayWith(
        (c) async => c.method == 'pickBackup' ? null : false,
      );
      expect(await g.pick(), isNull);
      expect(await g.save('a.json', bytes), isFalse);
    });

    test('native UNAVAILABLE maps to unavailable, others to failed', () async {
      var code = 'UNAVAILABLE';
      final g = gatewayWith(
        (_) async => throw PlatformException(code: code, message: 'secret'),
      );
      await expectLater(
        g.pick(),
        throwsA(
          isA<BackupFileException>().having(
            (e) => e.unavailable,
            'unavailable',
            isTrue,
          ),
        ),
      );
      code = 'IO_ERROR';
      await expectLater(
        g.save('a.json', bytes),
        throwsA(
          isA<BackupFileException>().having(
            (e) => e.unavailable,
            'unavailable',
            isFalse,
          ),
        ),
      );
    });
  });
}
