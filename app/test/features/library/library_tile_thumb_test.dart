// T-062: the library tile with and without a thumbnail.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/library/library_providers.dart';
import 'package:storize_app/features/library/library_tile.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

ContentWithMedia _item({
  String? thumbPath,
  ContentKind kind = ContentKind.story,
  PostType? postType,
  MediaType type = MediaType.photo,
  int slides = 1,
  int? durationMs,
}) {
  final at = DateTime.utc(2026, 11, 20, 9);
  return ContentWithMedia(
    Content(
      id: 1,
      targetId: 1,
      kind: kind,
      remoteId: 'r1',
      postType: postType,
      postedAt: at,
      detectedAt: at,
      status: ContentStatus.done,
      slideCount: slides,
    ),
    [
      MediaFile(
        id: 1,
        contentId: 1,
        slideIndex: 0,
        mediaType: type,
        sourceUrl: 'https://example.invalid/m',
        status: MediaFileStatus.done,
        thumbPath: thumbPath,
        durationMs: durationMs,
      ),
    ],
  );
}

Widget _host(ContentWithMedia item, LibraryKind kind, {Brightness? b}) =>
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: (b ?? Brightness.light) == Brightness.light
          ? StorizeTheme.light()
          : StorizeTheme.dark(),
      home: Scaffold(
        body: SizedBox(
          width: 120,
          height: 213,
          child: LibraryTile(
            item: item,
            account: 'zed',
            now: DateTime.utc(2026, 11, 20, 12),
            kind: kind,
            selected: false,
            selectionMode: false,
            cacheWidth: 120,
            thumbBuilder: (context, path, w) =>
                Image.file(File(path), key: const ValueKey('thumb-image')),
            onTap: (_, _) {},
            onLongPress: (_) {},
          ),
        ),
      ),
    );

void main() {
  testWidgets('a tile with a thumbnail path shows the picture', (t) async {
    await t.pumpWidget(
      _host(_item(thumbPath: '/t/1.webp'), LibraryKind.stories),
    );
    expect(find.byKey(const ValueKey('thumb-image')), findsOneWidget);
    expect(find.byType(ThumbPlaceholder), findsNothing);
  });

  testWidgets('a tile without one shows a photo placeholder, no image', (
    t,
  ) async {
    await t.pumpWidget(_host(_item(), LibraryKind.stories));
    expect(find.byKey(const ValueKey('thumb-image')), findsNothing);
    expect(find.byIcon(Icons.photo_outlined), findsOneWidget);
    expect(find.byIcon(Icons.broken_image_rounded), findsNothing);
  });

  testWidgets('a video keeps its placeholder icon and duration badge', (
    t,
  ) async {
    await t.pumpWidget(
      _host(
        _item(type: MediaType.video, durationMs: 12000),
        LibraryKind.stories,
      ),
    );
    expect(find.byIcon(Icons.videocam_outlined), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(find.text('0:12'), findsOneWidget);
  });

  testWidgets('a carousel post keeps its count badge and icon', (t) async {
    await t.pumpWidget(
      _host(
        _item(kind: ContentKind.post, postType: PostType.carousel, slides: 3),
        LibraryKind.posts,
      ),
    );
    expect(find.byIcon(Icons.collections_outlined), findsOneWidget);
    expect(find.byIcon(Icons.collections_rounded), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('the placeholder works in the dark theme too', (t) async {
    await t.pumpWidget(
      _host(_item(), LibraryKind.stories, b: Brightness.dark),
    );
    expect(find.byIcon(Icons.photo_outlined), findsOneWidget);
  });

  testWidgets('the default builder falls back to the placeholder', (t) async {
    late LibraryThumbBuilder build;
    await t.pumpWidget(
      ProviderScope(
        child: Consumer(
          builder: (context, ref, _) {
            build = ref.watch(libraryThumbBuilderProvider);
            return MaterialApp(
              home: Builder(
                builder: (c) => build(c, '/missing/file.webp', 100),
              ),
            );
          },
        ),
      ),
    );
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await t.pump();
    expect(find.byType(ThumbPlaceholder), findsOneWidget);
  });
}
