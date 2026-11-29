// T-072: failed lookups are counted and end in a visible state.
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';
import 'package:test/test.dart';

import '../support.dart' as s;

void main() {
  late FakeContentPlatform platform;
  late FakeTargetRepo targets;
  late FakeClock clock;
  late ResolvePendingTargets resolve;
  late int id;

  setUp(() async {
    platform = FakeContentPlatform();
    targets = FakeTargetRepo();
    clock = FakeClock(DateTime.utc(2026, 11, 29, 6));
    final accounts = FakeAccountRepo();
    await accounts.upsert(
      LoginAccount(
        id: LoginAccount.unsavedId,
        platform: PlatformId.instagram,
        remoteUserId: 'me',
        username: 'me',
        status: AccountStatus.active,
        connectedAt: s.t0,
      ),
    );
    resolve = ResolvePendingTargets(
      platform: platform,
      targets: targets,
      accounts: accounts,
      history: BackfillHistory(
        platform: platform,
        targets: targets,
        content: FakeContentRepo(targets: targets),
        accounts: accounts,
        settings: FakeSettingsRepo(),
        clock: clock,
      ),
      clock: clock,
    );
    final t = await targets.insert(
      s
          .target(username: 'nour_k')
          .copyWith(
            remoteUserId: AddTarget.pendingRemoteUserId('nour_k'),
            status: TargetStatus.pendingLookup,
          ),
    );
    id = t.id;
  });

  Future<Target> get() async => (await targets.getById(id))!;

  Future<void> fail(Failure f, {Duration after = Duration.zero}) async {
    clock.advance(after);
    platform.resolveUserResults.addFailure(f);
    await resolve.run();
  }

  test('failures before the limit keep the target pending', () async {
    for (var i = 0; i < 4; i++) {
      await fail(const SchemaChanged('x'), after: const Duration(hours: 2));
    }
    final t = await get();
    expect(t.status, TargetStatus.pendingLookup);
    expect(LookupFailures.read(t)!.count, 4);
  });

  test('5 failures within 6 hours stay pending (span rule)', () async {
    for (var i = 0; i < 6; i++) {
      await fail(
        const UnknownFailure(null, 'username_unresolvable'),
        after: const Duration(minutes: 30),
      );
    }
    final t = await get();
    expect(t.status, TargetStatus.pendingLookup);
    expect(LookupFailures.read(t)!.count, 6);
  });

  test('5 failures over 6 hours give the visible error state', () async {
    for (var i = 0; i < 4; i++) {
      await fail(const SchemaChanged('x'), after: const Duration(hours: 1));
    }
    clock.advance(const Duration(hours: 3));
    platform.resolveUserResults.addFailure(const SchemaChanged('x'));
    final r = await resolve.run();
    expect(r.gaveUp, 1);
    expect(r.remaining, 0);
    final t = await get();
    expect(t.status, TargetStatus.error);
    expect(LookupFailures.isGaveUp(t), isTrue);
    expect(t.statusReason, LookupFailures.reasonSchema);
    // No more lookups for it.
    final calls = platform.calls.length;
    await resolve.run();
    expect(platform.calls.length, calls);
  });

  test('an unknown failure gives the unknown reason', () async {
    for (var i = 0; i < 5; i++) {
      await fail(
        const UnknownFailure(null, 'x'),
        after: const Duration(hours: 2),
      );
    }
    expect((await get()).statusReason, LookupFailures.reasonUnknown);
  });

  test('rate limits and network failures do not count', () async {
    await fail(const SchemaChanged('x'));
    for (var i = 0; i < 8; i++) {
      await fail(
        i.isEven ? const RateLimited(null) : const NetworkFailure(),
        after: const Duration(hours: 2),
      );
    }
    final t = await get();
    expect(t.status, TargetStatus.pendingLookup);
    expect(LookupFailures.read(t)!.count, 1);
  });

  test('a later success clears the counter', () async {
    await fail(const SchemaChanged('x'));
    platform.resolveUserResults.addOk(
      const RemoteUser(
        remoteUserId: '55',
        username: 'nour_k',
        followedByViewer: true,
        blockedByViewer: false,
      ),
    );
    await resolve.run();
    final t = await get();
    expect(t.status, TargetStatus.active);
    expect(t.lastCheckCode, isNull);
  });

  test('retry resets the counter and resolves now', () async {
    for (var i = 0; i < 5; i++) {
      await fail(const SchemaChanged('x'), after: const Duration(hours: 2));
    }
    expect(LookupFailures.isGaveUp(await get()), isTrue);
    platform.resolveUserResults.addOk(
      const RemoteUser(
        remoteUserId: '55',
        username: 'nour_k',
        followedByViewer: true,
        blockedByViewer: false,
      ),
    );
    final r = await resolve.retry(id);
    expect(r.resolved, 1);
    final t = await get();
    expect(t.status, TargetStatus.active);
    expect(t.remoteUserId, '55');
    expect(t.statusReason, isNull);
  });

  test('retry that fails again starts a fresh count', () async {
    for (var i = 0; i < 5; i++) {
      await fail(const SchemaChanged('x'), after: const Duration(hours: 2));
    }
    platform.resolveUserResults.addFailure(const SchemaChanged('x'));
    await resolve.retry(id);
    final t = await get();
    expect(t.status, TargetStatus.pendingLookup);
    expect(LookupFailures.read(t)!.count, 1);
  });

  test('retry ignores an unrelated target', () async {
    final other = await targets.insert(s.target(username: 'ok_user'));
    final r = await resolve.retry(other.id);
    expect(r.resolved, 0);
    expect((await targets.getById(other.id))!.status, TargetStatus.active);
  });
}
