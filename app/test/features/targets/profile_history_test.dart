import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/core/providers.dart';
import 'package:storize_app/features/targets/profile_history_page.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';

import 'target_detail_rig.dart';

final DateTime _d1 = DateTime.utc(2026, 10, 2, 9);
final DateTime _d2 = DateTime.utc(2026, 11, 3, 10);
final DateTime _d3 = DateTime.utc(2026, 11, 20, 18);

ProfileSnapshot snap(
  int target,
  DateTime at, {
  String? name = 'Fake Nour',
  String? bio = 'fake bio one',
  String? link = 'https://fake.example.org/me',
  String? ref,
  String? hash,
}) => ProfileSnapshot(
  id: ProfileSnapshot.unsavedId,
  targetId: target,
  takenAt: at,
  displayName: name,
  biography: bio,
  externalUrl: link,
  picFileRef: ref,
  picHash: hash,
);

/// Three versions: first copy, bio+link change, name+picture change.
Future<FakeProfileHistoryRepo> threeVersions(int target) async {
  final repo = FakeProfileHistoryRepo();
  await repo.insert(snap(target, _d1, ref: 'file:///x/1.jpg', hash: 'a'));
  await repo.insert(
    snap(
      target,
      _d2,
      bio: 'fake bio two',
      link: null,
      ref: 'file:///x/1.jpg',
      hash: 'a',
    ),
  );
  await repo.insert(
    snap(
      target,
      _d3,
      name: 'Fake Nour K',
      bio: 'fake bio two',
      link: null,
      ref: 'file:///x/2.jpg',
      hash: 'b',
    ),
  );
  return repo;
}

Future<void> pumpPage(
  WidgetTester tester, {
  required ProfileHistoryRepo repo,
  Brightness brightness = Brightness.light,
  int targetId = 1,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(400, 900);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [profileHistoryRepoProvider.overrideWithValue(repo)],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: brightness == Brightness.light
            ? StorizeTheme.light()
            : StorizeTheme.dark(),
        home: ProfileHistoryPage(targetId: targetId, username: 'nour_k'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('timeline page', () {
    testWidgets('lists versions newest first with their text', (t) async {
      await pumpPage(t, repo: await threeVersions(1));
      expect(find.text('Profile history'), findsOneWidget);
      final newest = t.getTopLeft(find.text('Fake Nour K'));
      final oldest = t.getTopLeft(find.text('Fake Nour').last);
      expect(newest.dy, lessThan(oldest.dy));
      expect(find.text('fake bio one'), findsOneWidget);
      expect(find.text('fake bio two'), findsNWidgets(2));
      expect(find.text('https://fake.example.org/me'), findsOneWidget);
      expect(find.text('No link'), findsNWidgets(2));
      expect(find.textContaining('Nov 20, 2026'), findsOneWidget);
    });

    testWidgets('shows a chip for each changed field', (t) async {
      await pumpPage(t, repo: await threeVersions(1));
      // Newest: name + picture. Middle: bio + link. Oldest: first copy.
      expect(find.text('First copy'), findsOneWidget);
      expect(find.text('Name changed'), findsOneWidget);
      expect(find.text('Picture changed'), findsOneWidget);
      expect(find.text('Bio changed'), findsOneWidget);
      expect(find.text('Link changed'), findsOneWidget);
    });

    testWidgets('a version with no change in a field has no chip for it', (
      t,
    ) async {
      final repo = FakeProfileHistoryRepo();
      await repo.insert(snap(1, _d1));
      await repo.insert(snap(1, _d2, bio: 'edited'));
      await pumpPage(t, repo: repo);
      expect(find.text('Bio changed'), findsOneWidget);
      expect(find.text('Name changed'), findsNothing);
      expect(find.text('Link changed'), findsNothing);
      expect(find.text('Picture changed'), findsNothing);
    });

    testWidgets('the bio and link can be selected', (t) async {
      await pumpPage(t, repo: await threeVersions(1));
      expect(find.byType(SelectableText), findsWidgets);
      expect(
        find.widgetWithText(SelectableText, 'fake bio one'),
        findsOneWidget,
      );
    });

    testWidgets('empty state', (t) async {
      await pumpPage(t, repo: FakeProfileHistoryRepo());
      expect(find.text('No changes yet'), findsOneWidget);
      expect(
        find.text('Storize keeps a copy whenever the profile changes.'),
        findsOneWidget,
      );
    });

    testWidgets("another target's versions are not shown", (t) async {
      final repo = await threeVersions(2);
      await pumpPage(t, repo: repo);
      expect(find.text('No changes yet'), findsOneWidget);
    });

    testWidgets('a version without a picture shows the letter avatar', (
      t,
    ) async {
      final repo = FakeProfileHistoryRepo();
      await repo.insert(snap(1, _d1));
      await pumpPage(t, repo: repo);
      expect(find.text('N'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('tapping a picture opens it full screen', (t) async {
      final dir = Directory.systemTemp.createTempSync('storize_ph_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final png = File('${dir.path}/p.jpg')..writeAsBytesSync(_png);
      final repo = FakeProfileHistoryRepo();
      await repo.insert(
        snap(1, _d1, ref: Uri.file(png.path).toString(), hash: 'a'),
      );
      await pumpPage(t, repo: repo);
      await t.tap(find.bySemanticsLabel(RegExp('Profile picture from')));
      await t.pumpAndSettle();
      expect(find.text('Profile picture'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await t.tap(find.byType(CloseButton));
      await t.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
    });

    testWidgets('the footer says the copies are private', (t) async {
      await pumpPage(t, repo: await threeVersions(1));
      await t.scrollUntilVisible(
        find.textContaining('private in Storize'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('not saved to your gallery'), findsOneWidget);
    });
  });

  group('S-09 row', () {
    testWidgets('shows count and last change, and opens the page', (t) async {
      final rig = DetailRig();
      await rig.addAccount();
      final target = await rig.addTarget('nour_k');
      final repo = await threeVersions(target.id);
      await pumpDetail(
        t,
        rig: rig,
        targetId: target.id,
        extra: [profileHistoryRepoProvider.overrideWithValue(repo)],
      );
      await t.scrollUntilVisible(
        find.text('Profile history'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.text('3 versions · last change Nov 20, 2026'),
        findsOneWidget,
      );
      await t.tap(find.text('Profile history'));
      await t.pumpAndSettle();
      expect(find.byType(ProfileHistoryPage), findsOneWidget);
      expect(find.text('Name changed'), findsOneWidget);
    });

    testWidgets('one version reads "1 version"', (t) async {
      final rig = DetailRig();
      await rig.addAccount();
      final target = await rig.addTarget('nour_k');
      final repo = FakeProfileHistoryRepo();
      await repo.insert(snap(target.id, _d1));
      await pumpDetail(
        t,
        rig: rig,
        targetId: target.id,
        extra: [profileHistoryRepoProvider.overrideWithValue(repo)],
      );
      await t.scrollUntilVisible(
        find.text('Profile history'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('1 version ·'), findsOneWidget);
    });

    testWidgets('no versions: "No copies yet"', (t) async {
      final rig = DetailRig();
      await rig.addAccount();
      final target = await rig.addTarget('nour_k');
      await pumpDetail(
        t,
        rig: rig,
        targetId: target.id,
        extra: [
          profileHistoryRepoProvider.overrideWithValue(
            FakeProfileHistoryRepo(),
          ),
        ],
      );
      await t.scrollUntilVisible(
        find.text('Profile history'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('No copies yet'), findsOneWidget);
    });

    testWidgets('hidden when profile history is not wired', (t) async {
      final rig = DetailRig();
      await rig.addAccount();
      final target = await rig.addTarget('nour_k');
      await pumpDetail(t, rig: rig, targetId: target.id);
      expect(find.text('Profile history'), findsNothing);
    });
  });
}

/// A 1x1 PNG.
const List<int> _png = [
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00,
  0x0d, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0xf8, 0xff, 0xff, 0x3f,
  0x00, 0x05, 0xfe, 0x02, 0xfe, 0xa7, 0x35, 0x81, 0x84, 0x00, 0x00, 0x00,
  0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
];
