// QA tests for T-067: the real-governor SpareBudget. Synthetic values only.
import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/core/governor_spare_budget.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_instagram/governor/governor.dart';
import 'package:storize_model/storize_model.dart';

void main() {
  final t0 = DateTime.utc(2026, 11, 30, 8);
  late FakeClock clock;
  late FakeAccountRepo accounts;
  late RequestGovernor governor;
  late GovernorSpareBudget budget;
  late int id;

  setUp(() async {
    clock = FakeClock(t0);
    accounts = FakeAccountRepo();
    governor = RequestGovernor(
      leases: FakeGovernorLeaseRepo(clock),
      clock: clock,
      holder: 'test',
      config: const GovernorConfig(
        jitterMin: Duration.zero,
        jitterMax: Duration.zero,
      ),
    );
    budget = GovernorSpareBudget(governor: governor, accounts: accounts);
    id = (await accounts.upsert(
      LoginAccount(
        id: LoginAccount.unsavedId,
        platform: PlatformId.instagram,
        remoteUserId: '100',
        username: 'zz_own',
        status: AccountStatus.active,
        connectedAt: t0,
      ),
    )).id;
  });

  Future<void> spend(int n) async {
    for (var i = 0; i < n; i++) {
      await governor.run(
        accountId: id,
        cost: RequestCost.api,
        call: () async {},
      );
    }
  }

  test('no account: no spare', () async {
    expect(
      await GovernorSpareBudget(
        governor: governor,
        accounts: FakeAccountRepo(),
      ).hasSpare(),
      isFalse,
    );
  });

  test('full bucket (6) has room: 1 request + reserve 3 fit', () async {
    expect(await budget.hasSpare(), isTrue);
  });

  test(
    'stops at exactly request + reserve (<= 1 + reserve is no room)',
    () async {
      await spend(2); // 4 left: 1 + 3 reserve fits
      expect(await budget.hasSpare(), isTrue);
      await spend(1); // 3 left: only the reserve
      expect(await budget.hasSpare(), isFalse);
    },
  );

  test('a paused account has no spare even with a full bucket', () async {
    await governor.reportRateLimited(id, const RateLimited(null));
    expect(await budget.hasSpare(), isFalse);
  });
}
