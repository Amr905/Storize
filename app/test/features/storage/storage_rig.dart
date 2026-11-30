import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/core/providers.dart';
import 'package:storize_app/features/storage/storage_page.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';

import '../settings/settings_rig.dart';

/// The settings rig plus the storage tools' fakes.
class StorageRig {
  StorageRig() : settings = SettingsRig();

  final SettingsRig settings;
  FakeStorageRepo get storage => settings.storageRepo;
  final FakeContentHasher hasher = FakeContentHasher();

  DateTime get now => rigNow;

  /// A saved story of [target] with [size] bytes and content [hash].
  Future<int> save(
    Target target,
    String remoteId, {
    required int size,
    String? hash,
    DateTime? downloadedAt,
    DateTime? postedAt,
  }) async {
    final file = await settings.gallery.save(
      sourcePath: 'none',
      relativeDir: 'Pictures/Storize/${target.username}',
      displayName: '$remoteId.jpg',
      mime: 'image/jpeg',
    );
    final posted = postedAt ?? now.subtract(const Duration(days: 1));
    final r = await settings.content.insertIfNew(
      Content(
        id: Content.unsavedId,
        targetId: target.id,
        kind: ContentKind.story,
        remoteId: remoteId,
        postedAt: posted,
        slideCount: 1,
        detectedAt: posted,
        status: ContentStatus.done,
      ),
      [
        MediaFile(
          id: MediaFile.unsavedId,
          contentId: Content.unsavedId,
          slideIndex: 0,
          mediaType: MediaType.photo,
          sourceUrl: 'https://cdn.example.test/$remoteId',
          status: MediaFileStatus.done,
          contentUri: file.uri,
          sizeBytes: size,
          contentHash: hash,
          downloadedAt: downloadedAt ?? posted,
        ),
      ],
    );
    if (hash != null) hasher.byReference[file.uri] = hash;
    return r.contentId;
  }

  List<Override> get overrides => [
    ...settings.overrides,
    contentHasherProvider.overrideWithValue(hasher),
  ];
}

/// Pumps [home] in a router; the target detail route is a stand-in.
Future<GoRouter> pumpStorage(
  WidgetTester tester,
  StorageRig rig, {
  Widget home = const StoragePage(),
  Brightness brightness = Brightness.light,
  Size size = const Size(400, 900),
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => home),
      GoRoute(
        path: '/targets/:id',
        builder: (_, s) =>
            Scaffold(body: Text('detail ${s.pathParameters['id']}')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: rig.overrides,
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        routerConfig: router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: brightness == Brightness.light
            ? StorizeTheme.light()
            : StorizeTheme.dark(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}
