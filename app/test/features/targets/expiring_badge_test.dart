import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/core/providers.dart';
import 'package:storize_app/features/targets/expiring_badge.dart';
import 'package:storize_app/features/targets/target_detail_page.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';

import 'target_detail_rig.dart';
import 'targets_rig.dart';

/// Stores a story of [target] that expires [left] after the rig's "now".
Future<void> addUnsaved(
  DetailRig rig,
  Target target,
  Duration left, {
  MediaFileStatus media = MediaFileStatus.pending,
}) async {
  await rig.content.insertIfNew(
    Content(
      id: Content.unsavedId,
      targetId: target.id,
      kind: ContentKind.story,
      remoteId: 'u${left.inMinutes}-${media.name}',
      postedAt: detailNow.add(left).subtract(const Duration(hours: 24)),
      detectedAt: detailNow,
      slideCount: 1,
    ),
    [
      MediaFile(
        id: MediaFile.unsavedId,
        contentId: MediaFile.unsavedContentId,
        slideIndex: 0,
        mediaType: MediaType.photo,
        sourceUrl: 'https://example.invalid/x',
        status: media,
      ),
    ],
  );
}

Finder _tooltip(String message) => find.byWidgetPredicate(
  (w) => w is Tooltip && w.message == message,
);

Widget _wrap(Widget child, {Brightness brightness = Brightness.light}) =>
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: brightness == Brightness.light
          ? StorizeTheme.light()
          : StorizeTheme.dark(),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  group('ExpiringBadge (FR-82)', () {
    testWidgets('shows nothing at zero', (t) async {
      await t.pumpWidget(_wrap(const ExpiringBadge(count: 0)));
      expect(find.byType(DecoratedBox), findsNothing);
      expect(find.textContaining('expiring'), findsNothing);
    });

    testWidgets('accent pill with text, tooltip and semantics label', (
      t,
    ) async {
      final handle = t.ensureSemantics();
      await t.pumpWidget(_wrap(const ExpiringBadge(count: 3)));
      expect(find.text('3 expiring'), findsOneWidget);

      const hint = "3 stories expire within 2 hours and aren't saved yet";
      expect(_tooltip(hint), findsOneWidget);
      expect(find.bySemanticsLabel(hint), findsOneWidget);

      final box = t.widget<DecoratedBox>(
        find.descendant(
          of: find.byType(ExpiringBadge),
          matching: find.byType(DecoratedBox),
        ),
      );
      final accent = StorizeColors.of(
        t.element(find.byType(ExpiringBadge)),
      ).accent;
      expect((box.decoration as BoxDecoration).color, accent.container);
      expect(
        t.widget<Text>(find.text('3 expiring')).style?.color,
        accent.onContainer,
      );
      handle.dispose();
    });

    testWidgets('one story uses the singular hint', (t) async {
      await t.pumpWidget(_wrap(const ExpiringBadge(count: 1)));
      expect(
        _tooltip("1 story expires within 2 hours and isn't saved yet"),
        findsOneWidget,
      );
    });
  });

  group('Accounts row', () {
    testWidgets('shows the pill only for active accounts with stories in the '
        'window', (t) async {
      final rig = TargetsRig();
      await rig.addAccount();
      final content = FakeContentRepoFor(rig);
      final hot = await rig.addTarget('hot_acct');
      final cold = await rig.addTarget('cold_acct');
      final paused = await rig.addTarget(
        'paused_acct',
        status: TargetStatus.paused,
      );
      final now = rig.clock.now();
      await content.add(hot.id, now.add(const Duration(hours: 1)));
      await content.add(hot.id, now.add(const Duration(minutes: 30)));
      await content.add(cold.id, now.add(const Duration(hours: 5)));
      await content.add(paused.id, now.add(const Duration(hours: 1)));
      await content.add(
        hot.id,
        now.add(const Duration(hours: 1)),
        media: MediaFileStatus.done,
      );

      await pumpTargets(
        t,
        rig: rig,
        extra: [contentRepoProvider.overrideWithValue(content.repo)],
      );
      expect(find.text('2 expiring'), findsOneWidget);
      expect(find.byType(ExpiringBadge), findsNWidgets(1));
    });

    testWidgets('a story saved later removes the pill', (t) async {
      final rig = TargetsRig();
      await rig.addAccount();
      final content = FakeContentRepoFor(rig);
      final hot = await rig.addTarget('hot_acct');
      final id = await content.add(
        hot.id,
        rig.clock.now().add(const Duration(hours: 1)),
      );
      await pumpTargets(
        t,
        rig: rig,
        extra: [contentRepoProvider.overrideWithValue(content.repo)],
      );
      expect(find.text('1 expiring'), findsOneWidget);

      final media = (await content.repo.getById(id))!.media.single;
      await content.repo.updateMediaFile(
        media.copyWith(status: MediaFileStatus.done),
      );
      await t.pumpAndSettle();
      expect(find.text('1 expiring'), findsNothing);
    });

    testWidgets('a story that moves into the window shows the pill after '
        'the next minute tick', (t) async {
      final rig = TargetsRig();
      await rig.addAccount();
      final content = FakeContentRepoFor(rig);
      final acct = await rig.addTarget('later_acct');
      await content.add(
        acct.id,
        rig.clock.now().add(const Duration(hours: 2, minutes: 1)),
      );
      await pumpTargets(
        t,
        rig: rig,
        extra: [contentRepoProvider.overrideWithValue(content.repo)],
      );
      expect(find.byType(ExpiringBadge), findsNothing);
      rig.clock.advance(const Duration(minutes: 2));
      await t.pump(const Duration(minutes: 1, seconds: 1));
      await t.pumpAndSettle();
      expect(find.text('1 expiring'), findsOneWidget);
    });
  });

  group('Account detail', () {
    testWidgets('the header shows the pill', (t) async {
      final rig = DetailRig();
      await rig.addAccount();
      final target = await rig.addTarget('nour_k');
      await addUnsaved(rig, target, const Duration(hours: 1));
      await addUnsaved(
        rig,
        target,
        const Duration(minutes: 90),
        media: MediaFileStatus.failed,
      );
      await pumpDetail(t, rig: rig, targetId: target.id);
      expect(find.text('2 expiring'), findsOneWidget);
    });

    testWidgets('no pill without unsaved stories', (t) async {
      final rig = DetailRig();
      await rig.addAccount();
      final target = await rig.addTarget('nour_k');
      await rig.addContent(target);
      await pumpDetail(t, rig: rig, targetId: target.id);
      expect(find.byType(ExpiringBadge), findsOneWidget);
      expect(find.textContaining('expiring'), findsNothing);
    });
  });

  group('Check now from the notification action', () {
    Future<void> pumpOpen(
      WidgetTester t,
      DetailRig rig,
      int id, {
      required bool checkNow,
    }) => t.pumpWidget(
      ProviderScope(
        overrides: rig.overrides,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: StorizeTheme.light(),
          home: TargetDetailPage(targetId: id, checkNowOnOpen: checkNow),
        ),
      ),
    );

    testWidgets('runs one foreground Check now for that account', (t) async {
      final rig = DetailRig();
      await rig.addAccount();
      final target = await rig.addTarget('nour_k');
      await pumpOpen(t, rig, target.id, checkNow: true);
      await t.pumpAndSettle();
      expect(rig.checkNow.calls, 1);
      expect(rig.checkNow.targetIds, [target.id]);
      // A rebuild does not start another one.
      await t.pumpAndSettle();
      expect(rig.checkNow.calls, 1);
    });

    testWidgets('not asked: no Check now', (t) async {
      final rig = DetailRig();
      await rig.addAccount();
      final target = await rig.addTarget('nour_k');
      await pumpOpen(t, rig, target.id, checkNow: false);
      await t.pumpAndSettle();
      expect(rig.checkNow.calls, 0);
    });

    testWidgets('a lost session does not start a check', (t) async {
      final rig = DetailRig();
      await rig.addAccount(status: AccountStatus.needsRelogin);
      final target = await rig.addTarget('nour_k');
      await pumpOpen(t, rig, target.id, checkNow: true);
      await t.pumpAndSettle();
      expect(rig.checkNow.calls, 0);
    });
  });
}

/// A content repo over the targets of a [TargetsRig].
class FakeContentRepoFor {
  FakeContentRepoFor(TargetsRig rig)
    : repo = FakeContentRepo(targets: rig.targets);

  final FakeContentRepo repo;
  int _n = 0;

  Future<int> add(
    int targetId,
    DateTime expiresAt, {
    MediaFileStatus media = MediaFileStatus.pending,
  }) async => (await repo.insertIfNew(
    Content(
      id: Content.unsavedId,
      targetId: targetId,
      kind: ContentKind.story,
      remoteId: 'c${_n++}',
      postedAt: expiresAt.subtract(const Duration(hours: 24)),
      detectedAt: expiresAt.subtract(const Duration(hours: 23)),
      slideCount: 1,
    ),
    [
      MediaFile(
        id: MediaFile.unsavedId,
        contentId: MediaFile.unsavedContentId,
        slideIndex: 0,
        mediaType: MediaType.photo,
        sourceUrl: 'https://example.invalid/x',
        status: media,
      ),
    ],
  )).contentId;
}
