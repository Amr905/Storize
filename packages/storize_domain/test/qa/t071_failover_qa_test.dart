// QA T-071 (FR-88): edges of failover inside one run.
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';
import 'package:test/test.dart';

import '../usecases/multi_login_test.dart' show Rig;

void main() {
  late Rig r;
  late LoginAccount a;
  late LoginAccount b;
  late LoginAccount c;

  setUp(() async {
    r = Rig();
    a = await r.login('login_a');
    b = await r.login('login_b');
    c = await r.login('login_c');
    r.budgets
      ..set(a.id, 6)
      ..set(b.id, 5)
      ..set(c.id, 4);
  });

  test('A answers batch 1 then loses its session in batch 2: batch 2 moves '
      'on, batch 1 is not checked again, A gets no success stamp', () async {
    await r.addTargets(25);
    var n = 0;
    r.platform.stories[a.id] = (ids) {
      if (++n == 1) return Ok({for (final u in ids) u: <RemoteContent>[]});
      return const Err(SessionInvalid(SessionReason.loginRequired));
    };
    // Keep A first for both batches.
    r.budgets
      ..set(b.id, 0.5)
      ..set(c.id, 0.5);
    final res = await r.go();
    expect(res.result, CheckResult.ok);
    expect(res.run.targetsChecked, 25);
    // Every target id was asked in exactly one successful call.
    final calls = r.platform.calls;
    expect(calls.first.$1, a.id);
    expect(calls.first.$2, hasLength(20));
    final rest = calls.skip(1).where((x) => x.$1 != a.id);
    expect(rest.expand((x) => x.$2).toSet(), hasLength(5));
    expect(
      rest.expand((x) => x.$2).toSet().intersection(calls.first.$2.toSet()),
      isEmpty,
    );
    expect(
      (await r.accounts.getById(a.id))!.status,
      AccountStatus.needsRelogin,
    );
    expect(res.lostLogins.map((l) => l.accountId), [a.id]);
    expect((await r.accounts.getById(a.id))!.lastSuccessAt, isNull);
  });

  test('A limited, B paused, C fine: C takes the batch and B is never '
      'called', () async {
    await r.addTargets(3);
    r.budgets.set(
      b.id,
      5,
      pausedUntil: r.clock.now().add(const Duration(hours: 1)),
    );
    r.platform.stories[a.id] = (_) =>
        const Err(RateLimited(Duration(minutes: 5)));
    final res = await r.go();
    expect(res.result, CheckResult.ok);
    expect([for (final x in r.platform.calls) x.$1], [a.id, c.id]);
  });

  test('A lost, B limited, C paused: the run ends, A is reported, nothing '
      'is sent on the paused login', () async {
    await r.addTargets(3);
    r.budgets.set(
      c.id,
      6,
      pausedUntil: r.clock.now().add(const Duration(hours: 1)),
    );
    r.platform.stories[a.id] = (_) =>
        const Err(SessionInvalid(SessionReason.loginRequired));
    r.platform.stories[b.id] = (_) =>
        const Err(RateLimited(Duration(minutes: 15)));
    final res = await r.go();
    expect(res.result, CheckResult.rateLimited);
    expect({for (final x in r.platform.calls) x.$1}, {a.id, b.id});
    expect(res.lostLogins.map((l) => l.accountId), [a.id]);
    expect((await r.accounts.getById(b.id))!.status, AccountStatus.active);
  });

  test('after failover the target remembers the login that checked it '
      '(affinity moves with the success)', () async {
    final ts = await r.addTargets(2);
    r.platform.stories[a.id] = (_) =>
        const Err(RateLimited(Duration(minutes: 5)));
    await r.go();
    for (final t in ts) {
      final now = await r.targets.getById(t.id);
      expect(now!.loginAccountId, b.id);
    }
  });

  test(
    'a restricted login is left out for the rest of the run and marked',
    () async {
      await r.addTargets(25);
      r.platform.stories[a.id] = (_) => const Err(AccountRestricted());
      final res = await r.go();
      expect(res.result, CheckResult.ok);
      expect(
        (await r.accounts.getById(a.id))!.status,
        AccountStatus.restricted,
      );
      expect(r.platform.calls.where((x) => x.$1 == a.id), hasLength(1));
    },
  );
}
