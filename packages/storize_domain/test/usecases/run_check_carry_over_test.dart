import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';
import 'package:test/test.dart';

import '../support.dart' as s;

/// Signals that move the clock by one minute after every platform call, so a
/// deadline stops a run after a known number of targets (the budget).
final class _TickingSignals implements ContentSignals {
  _TickingSignals(this.clock);

  final FakeClock clock;
  bool _before = true;

  @override
  ContentSignalsSnapshot takeSignals() {
    if (!_before) clock.advance(const Duration(minutes: 1));
    _before = !_before;
    return const ContentSignalsSnapshot();
  }
}

void main() {
  late FakeContentPlatform platform;
  late FakeTargetRepo targets;
  late FakeClock clock;
  late RunCheck run;

  setUp(() async {
    platform = FakeContentPlatform();
    targets = FakeTargetRepo();
    clock = FakeClock(s.t0.add(const Duration(days: 1)));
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
    run = RunCheck(
      platform: platform,
      signals: _TickingSignals(clock),
      targets: targets,
      content: FakeContentRepo(targets: targets),
      accounts: accounts,
      checkRuns: FakeCheckRunRepo(),
      activity: FakeActivityRepo(clock),
      settings: FakeSettingsRepo(),
      clock: clock,
    );
    // Ten targets, target 1 the least recently checked.
    for (var i = 1; i <= 10; i++) {
      await targets.insert(
        s
            .target(remoteUserId: '$i', username: 'u$i')
            .copyWith(
              lastPostsCheckAt: clock.now().subtract(Duration(hours: 11 - i)),
            ),
      );
    }
    platform.fetchNewPostsResults.fallback = const Ok([]);
    platform.refreshUserResults.fallback = const Ok(
      RemoteUser(
        remoteUserId: '1',
        username: 'u1',
        followedByViewer: true,
        blockedByViewer: false,
      ),
    );
  });

  List<String> checkedOrder() => [
    for (final call in platform.callsTo('fetchNewPosts'))
      call.args.first! as String,
  ];

  test(
    'a budget stop after 3 of 10 targets: the next run starts with 4 to 10',
    () async {
      final first = await run(
        scope: CheckScope.posts,
        trigger: CheckTrigger.periodic,
        deadline: clock.now().add(const Duration(minutes: 3)),
      );
      expect(first.result, CheckResult.partial);
      expect(first.run.errorCode, 'deadline');
      expect(checkedOrder(), ['1', '2', '3']);

      clock.advance(const Duration(minutes: 30));
      await run(scope: CheckScope.posts, trigger: CheckTrigger.periodic);
      final second = checkedOrder().skip(3).toList();
      // 4 to 10 come first; 1 to 3 (stamped) wait for the next round.
      expect(second, ['4', '5', '6', '7', '8', '9', '10', '1', '2', '3']);
    },
  );

  test('a second budget stop continues where the first one ended', () async {
    await run(
      scope: CheckScope.posts,
      trigger: CheckTrigger.periodic,
      deadline: clock.now().add(const Duration(minutes: 3)),
    );
    clock.advance(const Duration(minutes: 30));
    await run(
      scope: CheckScope.posts,
      trigger: CheckTrigger.periodic,
      deadline: clock.now().add(const Duration(minutes: 3)),
    );
    expect(checkedOrder(), ['1', '2', '3', '4', '5', '6']);
  });
}
