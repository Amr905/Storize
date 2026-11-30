import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/library/library_calendar.dart';
import 'package:storize_app/features/library/library_filters.dart';
import 'package:storize_app/features/library/library_page.dart';
import 'package:storize_app/features/library/library_providers.dart';
import 'package:storize_app/features/viewer/story_providers.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

import '../../ui/golden_helpers.dart';
import 'library_rig.dart';

/// A fake zone: UTC+2 until 2026-03-29 01:00Z (EET), then UTC+3 (EEST).
DateTime _eet(DateTime t) {
  final u = t.toUtc();
  final summer = !u.isBefore(DateTime.utc(2026, 3, 29, 1));
  return u.add(Duration(hours: summer ? 3 : 2));
}

ContentWithMedia _item(DateTime postedAt, {ContentKind? kind, int id = 1}) =>
    ContentWithMedia(
      Content(
        id: id,
        targetId: 1,
        kind: kind ?? ContentKind.story,
        remoteId: 'r$id',
        postedAt: postedAt,
        detectedAt: postedAt,
        slideCount: 1,
        status: ContentStatus.done,
      ),
      const [],
    );

Future<void> _pumpCalendar(
  WidgetTester t,
  Map<DateTime, DayCounts> counts, {
  Brightness brightness = Brightness.light,
  TextDirection? direction,
  void Function(DateTime, DayCounts)? onTap,
  DateTime? today,
}) async {
  t.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(400, 640);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: brightness == Brightness.light
          ? StorizeTheme.light()
          : StorizeTheme.dark(),
      builder: direction == null
          ? null
          : (_, c) => Directionality(textDirection: direction, child: c!),
      home: Scaffold(
        body: RepaintBoundary(
          child: LibraryCalendar(
            counts: counts,
            today: today ?? DateTime(2026, 11, 20),
            onDayTap: onTap ?? (_, _) {},
          ),
        ),
      ),
    ),
  );
  await t.pump();
}

Map<DateTime, DayCounts> _sample() => {
  calendarDayKey(2026, 11, 3): const DayCounts(stories: 2),
  calendarDayKey(2026, 11, 7): const DayCounts(posts: 1),
  calendarDayKey(2026, 11, 19): const DayCounts(stories: 3, posts: 2),
  calendarDayKey(2026, 11, 20): const DayCounts(stories: 1),
};

void main() {
  setUpAll(loadTestFonts);

  group('countByLocalDay', () {
    test('groups by local day across midnight and a DST change', () {
      final items = [
        _item(DateTime.utc(2026, 3, 28, 21, 30)), // 23:30 on 28th
        _item(DateTime.utc(2026, 3, 28, 22, 30), id: 2), // 00:30 on 29th
        _item(DateTime.utc(2026, 3, 29, 20, 30), id: 3), // 23:30 on 29th (+3)
        _item(DateTime.utc(2026, 3, 29, 21, 30), id: 4), // 00:30 on 30th
        _item(DateTime.utc(2026, 3, 29, 21, 45), kind: ContentKind.post, id: 5),
        _item(
          DateTime.utc(2026, 3, 29, 21, 50),
          kind: ContentKind.highlight,
          id: 6,
        ),
      ];
      final counts = countByLocalDay(items, toLocal: _eet);
      expect(counts[calendarDayKey(2026, 3, 28)], const DayCounts(stories: 1));
      expect(counts[calendarDayKey(2026, 3, 29)], const DayCounts(stories: 2));
      expect(
        counts[calendarDayKey(2026, 3, 30)],
        const DayCounts(stories: 2, posts: 1),
      );
      expect(counts, hasLength(3));
    });

    test('the device zone is used by default', () {
      final at = DateTime(2026, 11, 20, 23, 59).toUtc();
      final counts = countByLocalDay([_item(at)]);
      expect(counts.keys.single, calendarDayKey(2026, 11, 20));
    });

    test('no items, no days', () => expect(countByLocalDay([]), isEmpty));
  });

  group('calendar widget', () {
    testWidgets('month navigation and empty months', (t) async {
      await _pumpCalendar(t, _sample());
      expect(find.text('November 2026'), findsOneWidget);
      expect(find.byKey(const ValueKey('calendar-empty')), findsNothing);
      expect(find.byKey(const ValueKey('calendar-day-30')), findsOneWidget);

      await t.tap(find.byTooltip('Next month'));
      await t.pump();
      expect(find.text('December 2026'), findsOneWidget);
      expect(find.byKey(const ValueKey('calendar-empty')), findsOneWidget);
      expect(find.text('Nothing saved this month'), findsOneWidget);
      expect(find.byKey(const ValueKey('calendar-day-31')), findsOneWidget);

      await t.tap(find.byTooltip('Previous month'));
      await t.tap(find.byTooltip('Previous month'));
      await t.pump();
      expect(find.text('October 2026'), findsOneWidget);
      // February is shorter.
      for (var i = 0; i < 8; i++) {
        await t.tap(find.byTooltip('Previous month'));
      }
      await t.pump();
      expect(find.text('February 2026'), findsOneWidget);
      expect(find.byKey(const ValueKey('calendar-day-28')), findsOneWidget);
      expect(find.byKey(const ValueKey('calendar-day-29')), findsNothing);
    });

    testWidgets('first column follows the locale, RTL mirrors it', (t) async {
      // October 2026 starts on a Thursday; English weeks start on Sunday.
      await _pumpCalendar(
        t,
        _sample(),
        today: DateTime(2026, 10, 5),
      );
      final grid = t.getRect(find.byKey(const ValueKey('calendar-grid')));
      final cell = grid.width / 7;
      final day1 = t.getRect(find.byKey(const ValueKey('calendar-day-1')));
      expect(day1.left, closeTo(grid.left + 4 * cell, 1));

      await _pumpCalendar(
        t,
        _sample(),
        today: DateTime(2026, 10, 5),
        direction: TextDirection.rtl,
      );
      final rtlGrid = t.getRect(find.byKey(const ValueKey('calendar-grid')));
      final rtlDay1 = t.getRect(find.byKey(const ValueKey('calendar-day-1')));
      expect(rtlDay1.right, closeTo(rtlGrid.right - 4 * cell, 1));
    });

    testWidgets('only days with items are tappable', (t) async {
      final taps = <(DateTime, DayCounts)>[];
      await _pumpCalendar(t, _sample(), onTap: (d, c) => taps.add((d, c)));
      await t.tap(find.byKey(const ValueKey('calendar-day-4')));
      expect(taps, isEmpty);
      await t.tap(find.byKey(const ValueKey('calendar-day-19')));
      expect(taps.single.$1, DateTime(2026, 11, 19));
      expect(taps.single.$2, const DayCounts(stories: 3, posts: 2));
    });

    testWidgets('days have accessible labels', (t) async {
      final handle = t.ensureSemantics();
      await _pumpCalendar(t, _sample());
      expect(
        find.bySemanticsLabel(
          'Thursday, November 19, 2026: 3 stories, 2 posts',
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Friday, November 20, 2026: 1 story, no posts'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Wednesday, November 4, 2026: nothing saved'),
        findsOneWidget,
      );
      expect(find.byTooltip('Next month'), findsOneWidget);
      handle.dispose();
    });

    for (final b in Brightness.values) {
      testWidgets('calendar golden (${b.name})', (t) async {
        await _pumpCalendar(t, _sample(), brightness: b);
        await expectLater(
          find.byType(Scaffold),
          matchesGoldenFile('goldens/calendar_${b.name}.png'),
        );
      });

      testWidgets('calendar empty month golden (${b.name})', (t) async {
        await _pumpCalendar(t, const {}, brightness: b);
        await expectLater(
          find.byType(Scaffold),
          matchesGoldenFile('goldens/calendar_empty_${b.name}.png'),
        );
      });
    }
  });

  group('library page', () {
    Future<(ProviderContainer, List<String>)> pump(
      WidgetTester t,
      LibraryRig rig,
    ) async {
      final played = <String>[];
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(400, 2400);
      addTearDown(t.view.reset);
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const LibraryPage()),
          GoRoute(
            path: '/play',
            builder: (_, s) {
              played.add(s.uri.toString());
              return const Scaffold(body: Text('PLAYER'));
            },
          ),
        ],
      );
      addTearDown(router.dispose);
      await t.pumpWidget(
        ProviderScope(
          overrides: rig.overrides,
          child: MaterialApp.router(
            debugShowCheckedModeBanner: false,
            routerConfig: router,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: StorizeTheme.light(),
          ),
        ),
      );
      await t.pumpAndSettle();
      return (
        ProviderScope.containerOf(t.element(find.byType(LibraryPage))),
        played,
      );
    }

    testWidgets('toggle shows the calendar, tap a day filters the library', (
      t,
    ) async {
      final rig = LibraryRig();
      await seedStandard(rig);
      final (container, _) = await pump(t, rig);
      expect(find.byType(LibraryCalendar), findsNothing);

      await t.tap(find.byTooltip('Calendar view'));
      await t.pumpAndSettle();
      expect(find.byType(LibraryCalendar), findsOneWidget);
      expect(find.text('November 2026'), findsOneWidget);
      expect(find.byTooltip('Grid view'), findsOneWidget);

      await t.tap(find.byKey(const ValueKey('calendar-day-19')));
      await t.pumpAndSettle();
      expect(find.byType(LibraryCalendar), findsNothing);
      final f = container.read(libraryFiltersProvider);
      expect(f.date, DatePreset.custom);
      expect(f.customFrom, DateTime(2026, 11, 19));
      expect(f.customTo, DateTime(2026, 11, 19));
      final view = container.read(libraryViewProvider).requireValue;
      expect(view.itemCount, greaterThan(0));
      // Only the 19th is left (the 20th has more items).
      final all = container.read(allContentProvider).requireValue;
      final on19 = all.where((c) {
        final l = c.content.postedAt.toLocal();
        return l.day == 19 && c.content.kind == ContentKind.story;
      });
      expect(view.itemCount, on19.length);
      expect(find.byTooltip("Play that day's stories"), findsOneWidget);
    });

    testWidgets('play that day opens the player with the day range', (t) async {
      final rig = LibraryRig();
      await seedStandard(rig);
      final (_, played) = await pump(t, rig);
      expect(find.byTooltip('Play all stories'), findsOneWidget);
      await t.tap(find.byTooltip('Calendar view'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('calendar-day-19')));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip("Play that day's stories"));
      await t.pumpAndSettle();
      expect(find.text('PLAYER'), findsOneWidget);
      final q = StoryPlayQuery.fromQuery(
        Uri.parse(played.single).queryParameters,
      );
      expect(q.from, DateTime(2026, 11, 19).toUtc());
      expect(q.to, DateTime(2026, 11, 20).toUtc());
      expect(q.targetIds, isEmpty);
    });

    testWidgets('play all stories has no scope', (t) async {
      final rig = LibraryRig();
      await seedStandard(rig);
      final (_, played) = await pump(t, rig);
      await t.tap(find.byTooltip('Play all stories'));
      await t.pumpAndSettle();
      expect(played.single, '/play');
    });

    testWidgets('a day with only posts opens the Posts tab', (t) async {
      final rig = LibraryRig();
      final a = await rig.addTarget('ann');
      await rig.addContent(
        a,
        postedAt: DateTime(2026, 11, 7, 10),
        kind: ContentKind.post,
      );
      final (container, _) = await pump(t, rig);
      await t.tap(find.byTooltip('Calendar view'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('calendar-day-7')));
      await t.pumpAndSettle();
      expect(container.read(libraryKindProvider), LibraryKind.posts);
    });
  });
}
