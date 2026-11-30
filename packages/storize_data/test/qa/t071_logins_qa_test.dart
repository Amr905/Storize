// QA T-071 (FR-88): the account repository under the rules of several logins,
// on the drift implementation.
import 'package:flutter_test/flutter_test.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

import '../repo/contract/account_activity_contract.dart' show anAccount;
import '../repo/support/builders.dart';
import '../repo/support/harness.dart';

void main() {
  late DriftHarness h;
  setUp(() => h = DriftHarness());
  tearDown(() => h.dispose());

  test('four racing first-time logins: exactly three are stored', () async {
    final results = await Future.wait(
      [
        for (var i = 0; i < 4; i++)
          h.accounts
              .upsert(anAccount(remoteUserId: 'r$i', username: 'u$i'))
              .then<Object>((v) => v, onError: (Object e) => e),
      ],
    );
    expect(results.whereType<TooManyLoginsException>(), hasLength(1));
    expect(await h.accounts.list(), hasLength(3));
    final primaries = [
      for (final a in await h.accounts.list())
        if (a.isPrimary) a,
    ];
    expect(primaries, hasLength(1));
  });

  test('a refresh of a known login at the limit is not "too many" and '
      'keeps id and primary flag', () async {
    final a = await h.accounts.upsert(anAccount(remoteUserId: 'a'));
    final b = await h.accounts.upsert(anAccount(remoteUserId: 'b'));
    await h.accounts.upsert(anAccount(remoteUserId: 'c'));
    final again = await h.accounts.upsert(
      anAccount(remoteUserId: 'b', username: 'renamed'),
    );
    expect(again.id, b.id);
    expect(again.isPrimary, isFalse);
    expect((await h.accounts.getPrimary())!.id, a.id);
    expect(await h.accounts.list(), hasLength(3));
  });

  test('a logged-out login stays listed, is not usable, and the usable '
      'list leads with the next login (interactive fallback)', () async {
    final a = await h.accounts.upsert(anAccount(remoteUserId: 'a'));
    final b = await h.accounts.upsert(anAccount(remoteUserId: 'b'));
    await h.accounts.setStatus(a.id, AccountStatus.loggedOut);
    expect((await h.accounts.list()).map((x) => x.id), [a.id, b.id]);
    expect((await h.accounts.listUsable()).map((x) => x.id), [b.id]);
  });

  test('removing a login keeps its targets (login id set to null)', () async {
    final a = await h.accounts.upsert(anAccount(remoteUserId: 'a'));
    final b = await h.accounts.upsert(anAccount(remoteUserId: 'b'));
    final t = await h.targets.insert(aTarget(loginAccountId: b.id));
    await h.accounts.remove(b.id);
    final kept = await h.targets.getById(t.id);
    expect(kept, isNotNull);
    expect(kept!.loginAccountId, isNull);
    expect((await h.accounts.getPrimary())!.id, a.id);
  });

  test('logout then login again does not reset the login budget', () async {
    final a = await h.accounts.upsert(anAccount(remoteUserId: 'a'));
    await h.leases.acquire(
      accountId: a.id,
      holder: 'x',
      ttl: const Duration(minutes: 1),
      initialBucket: GovernorBucket(tokens: 1.5, lastRefillAt: h.clock.now()),
    );
    await h.leases.release(accountId: a.id, holder: 'x');
    await h.accounts.setStatus(a.id, AccountStatus.loggedOut);
    final back = await h.accounts.upsert(anAccount(remoteUserId: 'a'));
    expect(back.id, a.id);
    final lease = await h.leases.read(a.id);
    expect(lease, isNotNull);
    expect(lease!.bucket.tokens, closeTo(1.5, 1e-9));
  });
}
