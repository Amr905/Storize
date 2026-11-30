// T-071 (FR-88): several logins. Selection, failover inside one run, the
// call-site rules (interactive = primary, background = usable list) and the
// limits, on in-memory fakes.
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';
import 'package:test/test.dart';

import '../support.dart' as s;

typedef StoriesResult = Result<Map<String, List<RemoteContent>>>;

/// Budgets the tests set by hand; a call on a login can spend a token.
final class FakeBudgets implements LoginBudgets {
  final Map<int, LoginBudget> byId = {};

  void set(int id, double tokens, {DateTime? pausedUntil}) =>
      byId[id] = LoginBudget(tokens: tokens, pausedUntil: pausedUntil);

  @override
  Future<LoginBudget> budgetOf(int accountId) async =>
      byId[accountId] ?? const LoginBudget(tokens: 6);
}

/// A platform whose answer depends on the login bound by `LoginScope`.
final class LoginAwarePlatform implements ContentPlatform, ContentSignals {
  LoginAwarePlatform(this.budgets);

  final FakeBudgets budgets;

  /// Per login: what `fetchStories` answers. Default: every user empty.
  final Map<int, StoriesResult Function(List<String> ids)> stories = {};

  /// Every call: the bound login and the user ids.
  final List<(int?, List<String>)> calls = [];

  @override
  PlatformId get id => PlatformId.instagram;

  @override
  Future<Result<Map<String, List<RemoteContent>>>> fetchStories(
    List<String> userIds, {
    required ExtractionPolicy policy,
  }) async {
    final login = LoginScope.current;
    calls.add((login, List.of(userIds)));
    // A call spends one token of ITS login.
    final b = budgets.byId[login];
    if (login != null && b != null) {
      budgets.set(login, b.tokens - 1, pausedUntil: b.pausedUntil);
    }
    final script = stories[login];
    return script != null
        ? script(userIds)
        : Ok({for (final u in userIds) u: <RemoteContent>[]});
  }

  @override
  Future<Result<RemoteUser>> refreshUser(
    String remoteUserId,
    String lastUsername,
  ) async => Ok(
    RemoteUser(
      remoteUserId: remoteUserId,
      username: lastUsername,
      followedByViewer: true,
      blockedByViewer: false,
    ),
  );

  @override
  ContentSignalsSnapshot takeSignals() => const ContentSignalsSnapshot();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

final class Rig {
  Rig() {
    platform = LoginAwarePlatform(budgets);
    selector = BudgetLoginSelector(
      accounts: accounts,
      budgets: budgets,
      clock: clock,
    );
    run = RunCheck(
      platform: platform,
      signals: platform,
      targets: targets,
      content: content,
      accounts: accounts,
      checkRuns: checkRuns,
      activity: activity,
      settings: FakeSettingsRepo(),
      clock: clock,
      logins: selector,
    );
  }

  final budgets = FakeBudgets();
  final targets = FakeTargetRepo();
  final accounts = FakeAccountRepo();
  final checkRuns = FakeCheckRunRepo();
  final clock = FakeClock(s.t0.add(const Duration(days: 1)));
  late final FakeContentRepo content = FakeContentRepo(targets: targets);
  late final FakeActivityRepo activity = FakeActivityRepo(clock);
  late final LoginAwarePlatform platform;
  late final BudgetLoginSelector selector;
  late final RunCheck run;

  Future<LoginAccount> login(
    String name, {
    AccountStatus status = AccountStatus.active,
    DateTime? lastSuccessAt,
  }) => accounts.upsert(
    LoginAccount(
      id: LoginAccount.unsavedId,
      platform: PlatformId.instagram,
      remoteUserId: 'rid-$name',
      username: name,
      status: status,
      connectedAt: s.t0,
      lastSuccessAt: lastSuccessAt,
    ),
  );

  Future<List<Target>> addTargets(int n) async => [
    for (var i = 0; i < n; i++)
      await targets.insert(
        s
            .target(remoteUserId: 'u$i', username: 'name$i')
            .copyWith(trackPosts: false, trackReels: false),
      ),
  ];

  Future<CheckRunResult> go() =>
      run(scope: CheckScope.stories, trigger: CheckTrigger.periodic);
}

void main() {
  group('selection (BudgetLoginSelector)', () {
    late Rig r;
    late LoginAccount a;
    late LoginAccount b;
    late LoginAccount c;
    setUp(() async {
      r = Rig();
      a = await r.login('login_a');
      b = await r.login('login_b');
      c = await r.login('login_c');
    });

    test('picks the usable login with the most tokens', () async {
      r.budgets
        ..set(a.id, 2)
        ..set(b.id, 5)
        ..set(c.id, 4);
      expect((await r.selector.pick())!.id, b.id);
    });

    test('equal tokens: the least recently used goes first', () async {
      r.budgets
        ..set(a.id, 4)
        ..set(b.id, 4)
        ..set(c.id, 4);
      r.selector.markUsed(a.id);
      r.clock.advance(const Duration(minutes: 1));
      r.selector.markUsed(c.id);
      // b was never used in this isolate and has no success stamp: oldest.
      expect((await r.selector.pick())!.id, b.id);
      r.selector.markUsed(b.id);
      expect((await r.selector.pick())!.id, a.id);
    });

    test('soft affinity wins within the slack, not beyond it', () async {
      r.budgets
        ..set(a.id, 6)
        ..set(b.id, 4)
        ..set(c.id, 1);
      expect((await r.selector.pick(preferredId: b.id))!.id, b.id);
      expect((await r.selector.pick(preferredId: c.id))!.id, a.id);
      // A preferred login that is paused is never chosen.
      r.budgets.set(
        b.id,
        6,
        pausedUntil: r.clock.now().add(const Duration(hours: 1)),
      );
      expect((await r.selector.pick(preferredId: b.id))!.id, a.id);
    });

    test('paused, logged-out and excluded logins are skipped', () async {
      await r.accounts.setStatus(c.id, AccountStatus.loggedOut);
      r.budgets.set(
        a.id,
        6,
        pausedUntil: r.clock.now().add(const Duration(minutes: 5)),
      );
      expect((await r.selector.pick())!.id, b.id);
      expect(await r.selector.pick(exclude: {b.id}), isNull);
    });

    test('everything paused: the first call still gets the primary (as '
        'today), a retry gets null', () async {
      final until = r.clock.now().add(const Duration(hours: 1));
      for (final x in [a, b, c]) {
        r.budgets.set(x.id, 0, pausedUntil: until);
      }
      expect((await r.selector.pick())!.id, a.id);
      expect(await r.selector.pick(exclude: {a.id}), isNull);
    });

    test('no usable login: null', () async {
      for (final x in [a, b, c]) {
        await r.accounts.setStatus(x.id, AccountStatus.needsRelogin);
      }
      expect(await r.selector.pick(), isNull);
    });

    test('an exhausted login does not block the others (budgets are '
        'independent; the sum is what is available)', () async {
      r.budgets
        ..set(a.id, 0)
        ..set(b.id, 3)
        ..set(c.id, 2);
      final total = r.budgets.byId.values.fold<double>(
        0,
        (n, x) => n + x.tokens,
      );
      expect(total, 5);
      expect((await r.selector.pick())!.id, b.id);
      r.budgets.set(b.id, 0);
      expect((await r.selector.pick())!.id, c.id);
    });
  });

  group('RunCheck over several logins', () {
    late Rig r;
    late LoginAccount a;
    late LoginAccount b;
    setUp(() async {
      r = Rig();
      a = await r.login('login_a');
      b = await r.login('login_b');
      r.budgets
        ..set(a.id, 6)
        ..set(b.id, 6);
    });

    test('batches are spread across logins; each target is checked exactly '
        'once and remembers its login', () async {
      final ts = await r.addTargets(45); // batches of 20, 20 and 5
      final res = await r.go();
      expect(res.result, CheckResult.ok);
      expect(res.run.targetsChecked, 45);
      final used = [for (final c in r.platform.calls) c.$1];
      expect(used, hasLength(3));
      expect(used.toSet(), {a.id, b.id}); // both did work
      // No target in two calls, none missing.
      final asked = [for (final c in r.platform.calls) ...c.$2];
      expect(asked.toSet(), hasLength(45));
      expect(asked, hasLength(45));
      // The login of each call is stored on its targets (soft affinity).
      for (final c in r.platform.calls) {
        for (final id in c.$2) {
          final t = ts.firstWhere((x) => x.remoteUserId == id);
          expect((await r.targets.getById(t.id))!.loginAccountId, c.$1);
        }
      }
    });

    test('affinity: a second run sends a target back to its last login while '
        'that login has tokens', () async {
      await r.addTargets(3);
      r.budgets
        ..set(a.id, 5)
        ..set(b.id, 6);
      await r.go();
      expect(r.platform.calls.single.$1, b.id);
      r.platform.calls.clear();
      // Now a has slightly more tokens, but the targets belong to b.
      r.budgets
        ..set(a.id, 6)
        ..set(b.id, 5);
      await r.go();
      expect(r.platform.calls.single.$1, b.id);
    });

    test('a rate limit on one login moves the same batch to the other, in '
        'the same run: nothing lost, nothing checked twice', () async {
      await r.addTargets(25); // two batches
      r.budgets
        ..set(a.id, 6)
        ..set(b.id, 5);
      r.platform.stories[a.id] = (_) =>
          const Err(RateLimited(Duration(minutes: 30)));
      final res = await r.go();
      expect(res.result, CheckResult.ok);
      expect(res.run.targetsChecked, 25);
      // First batch: a (limited), then b. Second batch: b only (a is out).
      expect([for (final c in r.platform.calls) c.$1], [a.id, b.id, b.id]);
      expect(r.platform.calls[0].$2, r.platform.calls[1].$2);
      final ok = [
        for (final c in r.platform.calls.skip(1)) ...c.$2,
      ];
      expect(ok.toSet(), hasLength(25));
      expect(ok, hasLength(25));
      expect(await r.eventsOf(ActivityType.rateLimited), hasLength(1));
      expect(res.lostLogins, isEmpty); // a pause is not a lost session
      // b answered, a did not: only b gets the success stamp.
      expect((await r.accounts.getById(b.id))!.lastSuccessAt, isNotNull);
      expect((await r.accounts.getById(a.id))!.lastSuccessAt, isNull);
    });

    test('a lost session on one login moves the work and is reported by '
        'name; the other login finishes the run', () async {
      await r.addTargets(5);
      r.budgets
        ..set(a.id, 6)
        ..set(b.id, 5);
      r.platform.stories[a.id] = (_) =>
          const Err(SessionInvalid(SessionReason.loginRequired));
      final res = await r.go();
      expect(res.result, CheckResult.ok);
      expect(res.run.targetsChecked, 5);
      expect(
        (await r.accounts.getById(a.id))!.status,
        AccountStatus.needsRelogin,
      );
      expect((await r.accounts.getById(b.id))!.status, AccountStatus.active);
      expect(res.lostLogins.single.accountId, a.id);
      expect(res.lostLogins.single.username, 'login_a');
      // The activity log (visible in the UI and exportable) never carries
      // the username.
      for (final e in await r.activity.watchRecent().first) {
        expect('${e.payload}', isNot(contains('login_a')));
      }
    });

    test(
      'the only login rate limited: the run ends as it always did',
      () async {
        final solo = Rig();
        final x = await solo.login('solo');
        solo.budgets.set(x.id, 6);
        await solo.addTargets(3);
        solo.platform.stories[x.id] = (_) =>
            const Err(RateLimited(Duration(minutes: 10)));
        final res = await solo.go();
        expect(res.result, CheckResult.rateLimited);
        expect(res.retryAfter, const Duration(minutes: 10));
        expect(solo.platform.calls, hasLength(1)); // no retry loop
      },
    );

    test(
      'every login limited: one try each, then the run ends rate limited',
      () async {
        await r.addTargets(3);
        for (final x in [a, b]) {
          r.platform.stories[x.id] = (_) =>
              const Err(RateLimited(Duration(minutes: 20)));
        }
        final res = await r.go();
        expect(res.result, CheckResult.rateLimited);
        expect(r.platform.calls, hasLength(2));
        expect({for (final c in r.platform.calls) c.$1}, {a.id, b.id});
      },
    );

    test('all logins paused: same as one paused login today (one call, the '
        'primary, governor says paused)', () async {
      await r.addTargets(2);
      final until = r.clock.now().add(const Duration(hours: 1));
      r.budgets
        ..set(a.id, 0, pausedUntil: until)
        ..set(b.id, 0, pausedUntil: until);
      r.platform.stories[a.id] = (_) =>
          const Err(RateLimited(Duration(minutes: 60)));
      final res = await r.go();
      expect(res.result, CheckResult.rateLimited);
      expect(r.platform.calls.map((c) => c.$1), [a.id]);
    });

    test('no usable login: skipped session, no call', () async {
      await r.accounts.setStatus(a.id, AccountStatus.loggedOut);
      await r.accounts.setStatus(b.id, AccountStatus.needsRelogin);
      await r.addTargets(2);
      final res = await r.go();
      expect(res.result, CheckResult.skippedSession);
      expect(r.platform.calls, isEmpty);
    });

    test('without a selector (a user-started check) the primary goes first, '
        'and failover still works', () async {
      final plain = RunCheck(
        platform: r.platform,
        signals: r.platform,
        targets: r.targets,
        content: r.content,
        accounts: r.accounts,
        checkRuns: r.checkRuns,
        activity: r.activity,
        settings: FakeSettingsRepo(),
        clock: r.clock,
      );
      await r.addTargets(3);
      r.budgets
        ..set(a.id, 1) // b has more tokens, but a is primary
        ..set(b.id, 6);
      await plain(scope: CheckScope.stories, trigger: CheckTrigger.manualAll);
      expect(r.platform.calls.single.$1, a.id);
    });
  });

  group('call sites', () {
    test('LoginScope.resolve: unbound is the primary when usable, else the '
        'first usable; a bound login wins', () async {
      final r = Rig();
      final a = await r.login('login_a');
      final b = await r.login('login_b');
      expect(LoginScope.current, isNull);
      expect((await LoginScope.resolve(r.accounts))!.id, a.id);
      await LoginScope.run(b.id, () async {
        expect(LoginScope.current, b.id);
        expect((await LoginScope.resolve(r.accounts))!.id, b.id);
      });
      await r.accounts.setStatus(a.id, AccountStatus.needsRelogin);
      expect((await r.accounts.getPrimary())!.id, a.id); // interactive: primary
      expect((await LoginScope.resolve(r.accounts))!.id, b.id); // background
      // A bound login that is no longer usable is not resolved.
      await r.accounts.setStatus(b.id, AccountStatus.loggedOut);
      await LoginScope.run(b.id, () async {
        expect(await LoginScope.resolve(r.accounts), isNull);
      });
    });

    test('VerifySession checks the primary by default and a given login '
        'on request, and only updates that one', () async {
      final r = Rig();
      final a = await r.login('login_a');
      final b = await r.login('login_b');
      final seen = <int?>[];
      final fake = FakeContentPlatform();
      final scoped = _ScopedVerify(fake, seen);
      final verify = VerifySession(
        accounts: r.accounts,
        platform: scoped,
        clock: r.clock,
      );
      fake.verifySessionResults.addFailure(
        const SessionInvalid(SessionReason.loginRequired),
      );
      await verify();
      expect(seen, [a.id]);
      expect(
        (await r.accounts.getById(a.id))!.status,
        AccountStatus.needsRelogin,
      );
      expect((await r.accounts.getById(b.id))!.status, AccountStatus.active);
      fake.verifySessionResults.addFailure(
        const SessionInvalid(SessionReason.challenge),
      );
      await verify(accountId: b.id);
      expect(seen, [a.id, b.id]);
      expect(
        (await r.accounts.getById(b.id))!.statusReason,
        VerifySession.reasonCheckpoint,
      );
    });

    test('at most three logins; the first is primary; setPrimary and remove '
        'promote', () async {
      final r = Rig();
      final a = await r.login('login_a');
      await r.login('login_b');
      final c = await r.login('login_c');
      await expectLater(
        r.login('login_d'),
        throwsA(isA<TooManyLoginsException>()),
      );
      expect(a.isPrimary, isTrue);
      await r.accounts.setPrimary(c.id);
      expect((await r.accounts.getPrimary())!.id, c.id);
      await r.accounts.remove(c.id);
      expect((await r.accounts.getPrimary())!.id, isNot(c.id));
      expect(await r.accounts.list(), hasLength(2));
    });
  });
}

extension on Rig {
  Future<List<ActivityEvent>> eventsOf(ActivityType t) async => [
    for (final e in await activity.watchRecent().first)
      if (e.type == t) e,
  ];
}

/// Records the login bound when `verifySession` runs.
final class _ScopedVerify implements ContentPlatform {
  _ScopedVerify(this.inner, this.seen);

  final FakeContentPlatform inner;
  final List<int?> seen;

  @override
  Future<Result<RemoteUser>> verifySession() {
    seen.add(LoginScope.current);
    return inner.verifySession();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}
