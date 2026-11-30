// T-071 (FR-88): the logins screen and its actions, on in-memory fakes.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/features/logins/logins_model.dart';
import 'package:storize_app/features/logins/logins_providers.dart';
import 'package:storize_app/features/logins/logins_row.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

import '../settings/settings_rig.dart';
import 'logins_rig.dart';

SessionBlob _blob(String name) => SessionBlob(
  cookies: {'sessionid': 'SECRET-SID-$name', 'ds_user_id': 'uid-$name'},
  userAgent: 'ua',
  capturedAt: rigNow,
);

void main() {
  group('model', () {
    LoginAccount acc(AccountStatus s, {String? reason}) => LoginAccount(
      id: 1,
      platform: PlatformId.instagram,
      remoteUserId: 'r',
      username: 'u',
      status: s,
      statusReason: reason,
      connectedAt: rigNow,
    );

    test('chip: ok, paused, logged out, checkpoint', () {
      expect(loginChipOf(acc(AccountStatus.active)), LoginChip.ok);
      expect(
        loginChipOf(acc(AccountStatus.active), pausedUntil: rigNow),
        LoginChip.paused,
      );
      expect(loginChipOf(acc(AccountStatus.loggedOut)), LoginChip.loggedOut);
      expect(
        loginChipOf(acc(AccountStatus.needsRelogin, reason: 'SESSION_EXPIRED')),
        LoginChip.loggedOut,
      );
      expect(
        loginChipOf(
          acc(
            AccountStatus.needsRelogin,
            reason: VerifySession.reasonCheckpoint,
          ),
        ),
        LoginChip.checkpoint,
      );
      expect(
        loginChipOf(acc(AccountStatus.needsRelogin, reason: 'challenge')),
        LoginChip.checkpoint,
      );
      expect(loginChipOf(acc(AccountStatus.restricted)), LoginChip.checkpoint);
    });

    test('a pause on a logged-out login says logged out', () {
      expect(
        loginChipOf(acc(AccountStatus.loggedOut), pausedUntil: rigNow),
        LoginChip.loggedOut,
      );
    });
  });

  group('actions', () {
    late SettingsRig rig;
    late ProviderContainer c;
    late List<LoginAccount> logins;
    setUp(() async {
      rig = SettingsRig();
      logins = [
        for (final n in ['a', 'b', 'c']) await rig.addAccount(username: n),
      ];
      for (final l in logins) {
        await rig.sessions.save(l.id, _blob(l.username));
      }
      c = ProviderContainer(overrides: rig.overrides);
      addTearDown(c.dispose);
    });

    test('log out of a non-primary login clears only its own vault entry '
        'and keeps the others and the schedules', () async {
      await c.read(loginActionsProvider).logOut(logins[1].id);
      expect(
        (await rig.accounts.getById(logins[1].id))!.status,
        AccountStatus.loggedOut,
      );
      expect(rig.sessions.accountIds, {logins[0].id, logins[2].id});
      expect(
        (await rig.sessions.load(logins[0].id))!.cookies['sessionid'],
        'SECRET-SID-a',
      );
      expect((await rig.accounts.getPrimary())!.id, logins[0].id);
      expect(rig.scheduler.cancelAllCalls, 0);
      expect(
        (await rig.accounts.listUsable()).map((a) => a.id),
        [logins[0].id, logins[2].id],
      );
    });

    test('log out of the primary promotes the next usable login', () async {
      await c.read(loginActionsProvider).logOut(logins[0].id);
      expect((await rig.accounts.getPrimary())!.id, logins[1].id);
      expect(rig.sessions.accountIds, {logins[1].id, logins[2].id});
      expect(rig.scheduler.cancelAllCalls, 0);
    });

    test('log out of the last usable login stops the schedules', () async {
      final actions = c.read(loginActionsProvider);
      await actions.logOut(logins[1].id);
      await actions.logOut(logins[2].id);
      expect(rig.scheduler.cancelAllCalls, 0);
      await actions.logOut(logins[0].id);
      expect(rig.scheduler.cancelAllCalls, 1);
      expect(rig.sessions.accountIds, isEmpty);
      // The primary stays a (logged-out) row: re-login restores it.
      expect((await rig.accounts.getPrimary())!.id, logins[0].id);
    });

    test('make primary moves the flag only', () async {
      await c.read(loginActionsProvider).makePrimary(logins[2].id);
      final all = await rig.accounts.list();
      expect(all.first.id, logins[2].id);
      expect([for (final a in all) a.isPrimary], [true, false, false]);
      expect(rig.sessions.accountIds, hasLength(3));
    });

    test('remove frees a slot and drops the vault entry; a missing id is '
        'ignored', () async {
      final actions = c.read(loginActionsProvider);
      await actions.logOut(logins[2].id);
      await actions.remove(logins[2].id);
      expect(await rig.accounts.list(), hasLength(2));
      await actions.remove(999);
      await actions.logOut(999);
      expect(await rig.accounts.list(), hasLength(2));
      // A new login fits again.
      await rig.addAccount(username: 'd');
      expect(await rig.accounts.list(), hasLength(3));
    });

    test(
      'remove of a login that still has a session logs it out first',
      () async {
        await c.read(loginActionsProvider).remove(logins[1].id);
        expect(rig.sessions.accountIds, {logins[0].id, logins[2].id});
        expect(await rig.accounts.getById(logins[1].id), isNull);
      },
    );
  });

  group('screen', () {
    testWidgets('lists every login with badge, chip and budget; the budget '
        'comes from the Health snapshot', (t) async {
      final rig = SettingsRig();
      await threeLogins(rig);
      await pumpLogins(
        t,
        rig,
        snapshot: loginsSnapshot(await rig.accounts.list()),
      );
      expect(find.text('@main_login'), findsOneWidget);
      expect(find.text('@second_login'), findsOneWidget);
      expect(find.text('@third_login'), findsOneWidget);
      expect(find.text('Primary'), findsOneWidget);
      expect(find.text('OK'), findsOneWidget);
      expect(find.textContaining('Paused until'), findsOneWidget);
      expect(find.text('Checkpoint'), findsOneWidget);
      expect(find.text('2 of 6 requests used'), findsOneWidget);
    });

    testWidgets('three logins: the add button gives way to the limit text', (
      t,
    ) async {
      final rig = SettingsRig();
      await threeLogins(rig);
      await pumpLogins(t, rig);
      expect(find.text('Add another login'), findsNothing);
      expect(find.textContaining('up to 3 logins'), findsOneWidget);
    });

    testWidgets('fewer than three: Add another login opens the login screen', (
      t,
    ) async {
      final rig = SettingsRig();
      await rig.addAccount(username: 'main_login');
      await pumpLogins(t, rig);
      expect(find.text('Make primary'), findsNothing); // it is the primary
      await t.tap(find.text('Add another login'));
      await t.pumpAndSettle();
      expect(find.text('S-02 login'), findsOneWidget);
    });

    testWidgets('Make primary changes the badge', (t) async {
      final rig = SettingsRig();
      await rig.addAccount(username: 'one');
      final two = await rig.addAccount(username: 'two');
      await pumpLogins(t, rig);
      await t.tap(find.text('Make primary'));
      await t.pumpAndSettle();
      expect((await rig.accounts.getPrimary())!.id, two.id);
    });

    testWidgets('Log out asks first and logs out only that login', (t) async {
      final rig = SettingsRig();
      final one = await rig.addAccount(username: 'one');
      final two = await rig.addAccount(username: 'two');
      await rig.sessions.save(one.id, _blob('one'));
      await rig.sessions.save(two.id, _blob('two'));
      await pumpLogins(t, rig);
      await t.tap(find.text('Log out').last);
      await t.pumpAndSettle();
      expect(find.text('Log out @two?'), findsOneWidget);
      await t.tap(find.text('Log out').last);
      await t.pumpAndSettle();
      expect(rig.sessions.accountIds, {one.id});
      expect(
        (await rig.accounts.getById(two.id))!.status,
        AccountStatus.loggedOut,
      );
      expect(find.text('Logged out'), findsOneWidget);
      expect(find.text('Remove'), findsOneWidget);
    });

    testWidgets('no login: empty text and the add button', (t) async {
      final rig = SettingsRig();
      await pumpLogins(t, rig);
      expect(find.text('No Instagram login is connected.'), findsOneWidget);
      expect(find.text('Add another login'), findsOneWidget);
    });
  });

  group('settings row', () {
    testWidgets('shows the count and opens the logins screen', (t) async {
      final rig = SettingsRig();
      await rig.addAccount(username: 'one');
      await rig.addAccount(username: 'two');
      await pumpSettings(t, rig);
      expect(find.byType(LoginsRow), findsOneWidget);
      expect(find.text('Instagram logins'), findsOneWidget);
      expect(find.text('2 logins'), findsOneWidget);
      await t.tap(find.text('Instagram logins'));
      await t.pumpAndSettle();
      expect(find.text('Instagram logins page'), findsOneWidget);
    });
  });
}
