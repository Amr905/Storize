import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/viewer/story_media.dart';
import 'package:storize_app/features/viewer/story_player_page.dart';
import 'package:storize_app/features/viewer/story_providers.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/router/routes.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_model/storize_model.dart';

import '../../ui/golden_helpers.dart';
import '../library/library_rig.dart' show testNow;
import 'story_rig.dart';

Future<void> pumpPlayer(
  WidgetTester t,
  StoryRig rig, {
  StoryPlayQuery? query,
  Brightness brightness = Brightness.light,
  TextDirection? direction,
}) async {
  t.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(400, 800);
  addTearDown(t.view.reset);
  final q = query ?? StoryPlayQuery();
  final router = GoRouter(
    initialLocation: Routes.storyPlayLocation(
      targetIds: q.targetIds,
      from: q.from,
      to: q.to,
    ),
    routes: [
      GoRoute(
        path: Routes.libraryPath,
        builder: (_, _) => const Scaffold(body: Text('LIBRARY')),
      ),
      GoRoute(
        path: Routes.storyPlayerPath,
        builder: (_, state) => StoryPlayerPage(
          query: StoryPlayQuery.fromQuery(state.uri.queryParameters),
        ),
      ),
    ],
  );
  await t.pumpWidget(
    ProviderScope(
      overrides: rig.overrides,
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: brightness == Brightness.light
            ? StorizeTheme.light()
            : StorizeTheme.dark(),
        builder: direction == null
            ? null
            : (_, child) => Directionality(
                textDirection: direction,
                child: child!,
              ),
        routerConfig: router,
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
  await t.pump(const Duration(milliseconds: 50));
}

int shownId(WidgetTester t) =>
    (t.widget(find.byType(StoryMediaView)) as StoryMediaView).item.content.id;

Future<void> tapAtFraction(WidgetTester t, double f) async {
  final r = t.getRect(find.byType(StoryMediaView));
  await t.tapAt(Offset(r.left + r.width * f, r.center.dy));
  await t.pump(const Duration(milliseconds: 50));
}

double barValue(WidgetTester t, int i) => t
    .widget<LinearProgressIndicator>(find.byKey(ValueKey('play-bar-$i')))
    .value!;

void main() {
  setUpAll(loadTestFonts);

  Future<(StoryRig, List<int>)> twoPhotos() async {
    final rig = StoryRig();
    final target = await rig.addTarget('nour_k');
    // Added newest first: the player still starts at the oldest.
    final b = await rig.addStory(
      target,
      postedAt: testNow.subtract(const Duration(hours: 1)),
    );
    final a = await rig.addStory(
      target,
      postedAt: testNow.subtract(const Duration(hours: 3)),
    );
    return (rig, [a, b]);
  }

  testWidgets('plays oldest first and advances after 5 s, then closes', (
    t,
  ) async {
    final (rig, ids) = await twoPhotos();
    await pumpPlayer(t, rig);
    expect(shownId(t), ids[0]);
    await t.pump(const Duration(seconds: 4));
    expect(shownId(t), ids[0]);
    expect(barValue(t, 0), inInclusiveRange(0.7, 0.9));
    await t.pump(const Duration(milliseconds: 1500));
    expect(shownId(t), ids[1]);
    expect(barValue(t, 0), 1);
    await t.pump(const Duration(seconds: 5, milliseconds: 200));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('LIBRARY'), findsOneWidget);
  });

  testWidgets('tap zones: right third next, left third previous, middle none', (
    t,
  ) async {
    final (rig, ids) = await twoPhotos();
    await pumpPlayer(t, rig);
    await tapAtFraction(t, 0.5);
    expect(shownId(t), ids[0]);
    await tapAtFraction(t, 0.9);
    expect(shownId(t), ids[1]);
    await tapAtFraction(t, 0.1);
    expect(shownId(t), ids[0]);
    // The first story starts over instead of closing.
    await t.pump(const Duration(seconds: 2));
    await tapAtFraction(t, 0.1);
    expect(shownId(t), ids[0]);
    expect(barValue(t, 0), lessThan(0.1));
  });

  testWidgets('tap zones swap in right-to-left', (t) async {
    final (rig, ids) = await twoPhotos();
    await pumpPlayer(t, rig, direction: TextDirection.rtl);
    await tapAtFraction(t, 0.1);
    expect(shownId(t), ids[1]);
    await tapAtFraction(t, 0.9);
    expect(shownId(t), ids[0]);
  });

  testWidgets('hold pauses and release resumes', (t) async {
    final (rig, ids) = await twoPhotos();
    await pumpPlayer(t, rig);
    await t.pump(const Duration(seconds: 2));
    final g = await t.startGesture(t.getCenter(find.byType(StoryMediaView)));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('play-paused')), findsOneWidget);
    final held = barValue(t, 0);
    await t.pump(const Duration(seconds: 20));
    expect(shownId(t), ids[0]);
    expect(barValue(t, 0), held);
    await g.up();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('play-paused')), findsNothing);
    await t.pump(const Duration(seconds: 3, milliseconds: 100));
    expect(shownId(t), ids[1]);
  });

  testWidgets('video plays to its end, hold pauses the video', (t) async {
    final rig = StoryRig();
    final target = await rig.addTarget('nour_k');
    final v = await rig.addStory(
      target,
      postedAt: testNow.subtract(const Duration(hours: 3)),
      type: MediaType.video,
      durationMs: 12000,
    );
    final p = await rig.addStory(
      target,
      postedAt: testNow.subtract(const Duration(hours: 1)),
    );
    await pumpPlayer(t, rig);
    await t.pump(const Duration(seconds: 6));
    // A photo would have moved on by now.
    expect(shownId(t), v);
    final player = rig.players.single;
    expect(player.plays, 1);
    expect(find.byTooltip('Pause'), findsNothing); // no scrubber in play mode

    final g = await t.startGesture(t.getCenter(find.byType(StoryMediaView)));
    await t.pump(const Duration(milliseconds: 600));
    expect(player.pauses, 1);
    await g.up();
    await t.pump(const Duration(milliseconds: 50));
    expect(player.plays, 2);

    await player.seekTo(const Duration(seconds: 12));
    await t.pump(const Duration(milliseconds: 100));
    expect(shownId(t), p);
  });

  testWidgets('continues with the next account, bars follow the account', (
    t,
  ) async {
    final rig = StoryRig();
    final ann = await rig.addTarget('ann');
    final bob = await rig.addTarget('bob');
    final a1 = await rig.addStory(
      ann,
      postedAt: testNow.subtract(const Duration(hours: 5)),
    );
    final b1 = await rig.addStory(
      bob,
      postedAt: testNow.subtract(const Duration(hours: 4)),
    );
    final b2 = await rig.addStory(
      bob,
      postedAt: testNow.subtract(const Duration(hours: 2)),
    );
    await pumpPlayer(t, rig);
    expect(find.text('@ann'), findsOneWidget);
    expect(find.byKey(const ValueKey('play-bar-1')), findsNothing);
    await t.pump(const Duration(seconds: 5, milliseconds: 100));
    expect(shownId(t), b1);
    expect(find.text('@bob'), findsOneWidget);
    expect(find.byKey(const ValueKey('play-bar-1')), findsOneWidget);
    await t.pump(const Duration(seconds: 5, milliseconds: 100));
    expect(shownId(t), b2);
    expect(a1, isNot(b1));
  });

  testWidgets('scopes to one account and to a time range', (t) async {
    final rig = StoryRig();
    final ann = await rig.addTarget('ann');
    final bob = await rig.addTarget('bob');
    await rig.addStory(
      ann,
      postedAt: testNow.subtract(const Duration(hours: 5)),
    );
    final b = await rig.addStory(
      bob,
      postedAt: testNow.subtract(const Duration(hours: 4)),
    );
    await rig.addStory(
      bob,
      postedAt: testNow.subtract(const Duration(days: 3)),
    );
    await pumpPlayer(
      t,
      rig,
      query: StoryPlayQuery(
        targetIds: {bob.id},
        from: testNow.subtract(const Duration(days: 1)),
      ),
    );
    expect(shownId(t), b);
    expect(find.byKey(const ValueKey('play-bar-1')), findsNothing);
  });

  testWidgets('pauses while the app is not resumed', (t) async {
    final (rig, ids) = await twoPhotos();
    await pumpPlayer(t, rig);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump(const Duration(seconds: 20));
    expect(shownId(t), ids[0]);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    await t.pump(const Duration(seconds: 5, milliseconds: 100));
    expect(shownId(t), ids[1]);
  });

  testWidgets('swipe down closes', (t) async {
    final (rig, _) = await twoPhotos();
    await pumpPlayer(t, rig);
    await t.flingFrom(const Offset(200, 300), const Offset(0, 300), 2000);
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('LIBRARY'), findsOneWidget);
  });

  testWidgets('info stays reachable and pauses the story', (t) async {
    final (rig, ids) = await twoPhotos();
    await pumpPlayer(t, rig);
    await t.tap(find.text('Info'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(seconds: 10));
    await t.pump(const Duration(milliseconds: 400));
    await t.tapAt(const Offset(200, 20));
    await t.pump(const Duration(milliseconds: 400));
    expect(shownId(t), ids[0]);
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
  });

  testWidgets('delete removes the story and moves on', (t) async {
    final (rig, ids) = await twoPhotos();
    await pumpPlayer(t, rig);
    await t.tap(find.text('Delete'));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('Delete'),
      ),
    );
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    expect(shownId(t), ids[1]);
  });

  testWidgets('nothing to play shows the empty state', (t) async {
    final rig = StoryRig();
    await pumpPlayer(t, rig);
    expect(find.text('No saved stories to play'), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
  });

  testWidgets('route round trip and a11y labels', (t) async {
    final loc = Routes.storyPlayLocation(
      targetIds: {3, 1},
      from: DateTime.utc(2026, 11, 20),
      to: DateTime.utc(2026, 11, 21),
    );
    final q = StoryPlayQuery.fromQuery(Uri.parse(loc).queryParameters);
    expect(
      q,
      StoryPlayQuery(
        targetIds: const {1, 3},
        from: DateTime.utc(2026, 11, 20),
        to: DateTime.utc(2026, 11, 21),
      ),
    );
    expect(
      StoryPlayQuery.fromQuery(const {'from': 'x', 'targets': 'a,,2'})
          .targetIds,
      {2},
    );

    final (rig, _) = await twoPhotos();
    final handle = t.ensureSemantics();
    await pumpPlayer(t, rig);
    expect(find.bySemanticsLabel('Story 1 of 2'), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
    handle.dispose();
  });

  for (final b in Brightness.values) {
    testWidgets('player golden photo (${b.name})', (t) async {
      final (rig, _) = await twoPhotos();
      await pumpPlayer(t, rig, brightness: b);
      await t.pump(const Duration(seconds: 2));
      await expectLater(
        find.byType(StoryPlayerPage),
        matchesGoldenFile('goldens/player_photo_${b.name}.png'),
      );
    });

    testWidgets('player golden paused (${b.name})', (t) async {
      final (rig, _) = await twoPhotos();
      await pumpPlayer(t, rig, brightness: b);
      await t.pump(const Duration(seconds: 2));
      await t.startGesture(t.getCenter(find.byType(StoryMediaView)));
      await t.pump(const Duration(milliseconds: 600));
      await expectLater(
        find.byType(StoryPlayerPage),
        matchesGoldenFile('goldens/player_paused_${b.name}.png'),
      );
    });

    testWidgets('player golden empty (${b.name})', (t) async {
      await pumpPlayer(t, StoryRig(), brightness: b);
      await expectLater(
        find.byType(StoryPlayerPage),
        matchesGoldenFile('goldens/player_empty_${b.name}.png'),
      );
    });
  }
}
