// T-071 (FR-88): the real composition with several logins: which session a
// call uses, independent budgets, and no secret in the log.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/core/governor_login_budgets.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

import 'composition_rig.dart';

SessionBlob _blob(String tag, String uid) => SessionBlob(
  cookies: {
    'sessionid': 'SID-$tag',
    'ds_user_id': uid,
    'csrftoken': 'csrf-$tag',
  },
  userAgent: 'ua',
  capturedAt: t0,
);

void main() {
  late CompositionRig rig;
  late LoginAccount a;
  late LoginAccount b;

  setUp(() async {
    rig = CompositionRig();
    final accounts = rig.composition.accounts;
    LoginAccount mk(String n) => LoginAccount(
      id: LoginAccount.unsavedId,
      platform: PlatformId.instagram,
      remoteUserId: 'uid-$n',
      username: 'name_$n',
      status: AccountStatus.active,
      connectedAt: t0,
    );
    a = await accounts.upsert(mk('a'));
    b = await accounts.upsert(mk('b'));
    await rig.sessions.save(a.id, _blob('A', 'uid-a'));
    await rig.sessions.save(b.id, _blob('B', 'uid-b'));
  });
  tearDown(() => rig.dispose());

  /// Starts a call and returns the cookie header of the first request it
  /// sends. The fake network fails every request, and the retry that follows
  /// waits in real time, so the call itself is left to finish on its own.
  Future<String> cookieOfNextCall(int? login) async {
    rig.clock.advance(const Duration(minutes: 1)); // jitter gap on fake time
    final before = rig.network.requests.length;
    Future<void> call() async {
      await rig.composition.platform.verifySession();
    }

    unawaited(login == null ? call() : LoginScope.run(login, call));
    for (var i = 0; i < 500 && rig.network.requests.length == before; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    // A retry of an earlier call may add requests too: return them all.
    return [
      for (final r in rig.network.requests.skip(before)) r.headers['Cookie'],
    ].join(' | ');
  }

  test(
    'an unbound call uses the primary; a bound call uses that login',
    () async {
      expect(await cookieOfNextCall(null), contains('SID-A'));
      expect(await cookieOfNextCall(b.id), contains('SID-B'));
    },
  );

  test('each login sends only its own session', () async {
    for (final (login, mine) in [
      (a.id, 'SID-A'),
      (b.id, 'SID-B'),
    ]) {
      expect(await cookieOfNextCall(login), contains(mine));
    }
    // A retry of an earlier call may still be on its way; whatever was sent,
    // no request carries both sessions.
    expect(rig.network.requests, isNotEmpty);
    for (final r in rig.network.requests) {
      final cookie = r.headers['Cookie'] ?? '';
      expect(cookie.contains('SID-A') && cookie.contains('SID-B'), isFalse);
    }
  });

  test(
    'a logged-out primary: unbound calls fall to the next usable login',
    () async {
      await rig.composition.accounts.setStatus(a.id, AccountStatus.loggedOut);
      expect(await cookieOfNextCall(null), contains('SID-B'));
    },
  );

  test('budgets are independent: exhausting A leaves B full, and the '
      'selector moves to B', () async {
    final g = rig.composition.governor;
    final burst = g.config.burst;
    // A's stored bucket is empty (as after a burst of calls).
    await rig.composition.leases.acquire(
      accountId: a.id,
      holder: 'seed',
      ttl: const Duration(minutes: 1),
      initialBucket: GovernorBucket(tokens: 0, lastRefillAt: rig.clock.now()),
    );
    await rig.composition.leases.release(accountId: a.id, holder: 'seed');
    expect(await g.remainingTokens(a.id), lessThan(1));
    expect(await g.remainingTokens(b.id), closeTo(burst.toDouble(), 0.01));
    final budgets = GovernorLoginBudgets(g);
    expect((await budgets.budgetOf(b.id)).tokens, greaterThan(burst - 1));
    expect((await rig.composition.logins.pick())!.id, b.id);
    // Pausing A (rate limit) does not pause B.
    await g.reportRateLimited(a.id, const RateLimited(Duration(minutes: 5)));
    expect(await g.isPaused(a.id), isTrue);
    expect(await g.isPaused(b.id), isFalse);
    expect((await rig.composition.logins.pick())!.id, b.id);
  });

  test('the log holds no cookie, token or username', () async {
    await cookieOfNextCall(a.id);
    await cookieOfNextCall(b.id);
    final text = rig.log.entries.map((e) => e.toString()).join('\n');
    for (final secret in ['SID-', 'csrf-', 'name_a', 'name_b']) {
      expect(text, isNot(contains(secret)));
    }
  });
}
