// QA tests for T-067 (FR-84 profile history). Synthetic values only.
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';
import 'package:test/test.dart';

import '../support.dart' as s;

const String _bio = 'ZZSECRET_bio_text';
const String _name = 'ZZSECRET Name';
const String _link = 'https://zzsecret.example.org/me';
const String _cdn = 'https://cdn.example.invalid/v/t51/pic_one.jpg';

RemoteUser user({
  String id = '100',
  String? name = _name,
  String? bio = _bio,
  String? link = _link,
  String? pic = '$_cdn?sig=a',
}) => RemoteUser(
  remoteUserId: id,
  username: 'alice',
  displayName: name,
  followedByViewer: true,
  blockedByViewer: false,
  biography: bio,
  externalUrl: link,
  hdProfilePicUrl: pic,
);

void main() {
  late FakeContentPlatform platform;
  late FakeProfileHistoryRepo history;
  late FakeProfilePictureStore pictures;
  late FakeDiagnosticLog log;
  late FakeClock clock;
  late FakeTargetRepo targets;
  late FakeSpareBudget budget;
  late RecordProfileSnapshot record;
  late ProfileHistoryPass pass;
  late Target t;

  setUp(() async {
    platform = FakeContentPlatform();
    history = FakeProfileHistoryRepo();
    pictures = FakeProfilePictureStore();
    log = FakeDiagnosticLog();
    clock = FakeClock(DateTime.utc(2026, 11, 30, 8));
    targets = FakeTargetRepo();
    budget = FakeSpareBudget();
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
    t = await targets.insert(s.target());
    record = RecordProfileSnapshot(
      history: history,
      platform: platform,
      clock: clock,
      pictures: pictures,
      log: log,
    );
    pass = ProfileHistoryPass(
      platform: platform,
      targets: targets,
      accounts: accounts,
      history: history,
      record: record,
      budget: budget,
      clock: clock,
      log: log,
    );
  });

  void media([List<int> bytes = const [1, 2, 3]]) => platform.queueMedia(bytes);

  group('traffic', () {
    test('failure backs off exactly 6 h, no tight loop', () async {
      platform.refreshUserResults.addFailure(const NetworkFailure());
      await pass.run();
      for (var i = 0; i < 5; i++) {
        await pass.run(); // repeated runs inside the window
      }
      clock.advance(const Duration(hours: 5, minutes: 59));
      await pass.run();
      expect(platform.callsTo('refreshUser'), hasLength(1));
      clock.advance(const Duration(minutes: 1));
      platform.refreshUserResults.addFailure(const NetworkFailure());
      await pass.run();
      expect(platform.callsTo('refreshUser'), hasLength(2));
    });

    test('a reply without the profile header also backs off 6 h', () async {
      platform.refreshUserResults.fallback = Ok(user(bio: null));
      final r = await pass.run();
      expect(r.failed, 1);
      await pass.run();
      expect(platform.callsTo('refreshUser'), hasLength(1));
      expect(history.rows, isEmpty);
    });

    test(
      'a failed picture download backs off 6 h, keeps old version',
      () async {
        media();
        platform.refreshUserResults.fallback = Ok(user());
        await pass.run();
        clock.advance(const Duration(hours: 25));
        platform.refreshUserResults.fallback = Ok(
          user(pic: 'https://c.invalid/v/new.jpg'),
        );
        pictures.failWith = Exception('boom $_bio');
        media();
        final r = await pass.run();
        expect(r.failed, 1);
        expect(history.rows, hasLength(1));
        clock.advance(const Duration(hours: 5));
        await pass.run();
        expect(platform.callsTo('refreshUser'), hasLength(2));
      },
    );

    test('session loss and restriction stop the whole pass', () async {
      await targets.insert(s.target(remoteUserId: '101', username: 'bob'));
      platform.refreshUserResults.addFailure(
        const SessionInvalid(SessionReason.loginRequired),
      );
      final r = await pass.run();
      expect(r.looked, 1);
      expect(platform.callsTo('refreshUser'), hasLength(1));
    });

    test('budget flips low mid-pass: stops before the next request', () async {
      await targets.insert(s.target(remoteUserId: '101', username: 'bob'));
      media();
      platform.refreshUserResults.addOk(user());
      final spy = _FlippingBudget(budget, afterCalls: 1);
      final p2 = ProfileHistoryPass(
        platform: platform,
        targets: targets,
        accounts: await _accounts(),
        history: history,
        record: record,
        budget: spy,
        clock: clock,
      );
      final r = await p2.run();
      expect(r.looked, 1);
      expect(r.skippedBudget, isTrue);
      expect(platform.callsTo('refreshUser'), hasLength(1));
    });

    test('targetId limits the pass to one target', () async {
      final t2 = await targets.insert(
        s.target(remoteUserId: '101', username: 'bob'),
      );
      media();
      platform.refreshUserResults.fallback = Ok(user(id: '101'));
      await pass.run(targetId: t2.id);
      expect(platform.callsTo('refreshUser'), hasLength(1));
      expect(history.rows.single.targetId, t2.id);
    });
  });

  group('change detection', () {
    test(
      'signature and CDN host churn alone: one version, one download',
      () async {
        media();
        await record(t, user());
        for (final u in [
          '$_cdn?sig=b&exp=2',
          'https://other-cdn.invalid/v/t51/pic_one.jpg?sig=z',
        ]) {
          expect(
            await record(t, user(pic: u)),
            ProfileRecordOutcome.unchanged,
          );
        }
        expect(history.rows, hasLength(1));
        expect(pictures.saves, hasLength(1));
      },
    );

    for (final c in <(String, RemoteUser)>[
      ('bio emptied', user(bio: '')),
      ('link removed', user(link: null)),
      ('name removed', user(name: null)),
    ]) {
      test('${c.$1} saves a version', () async {
        media();
        await record(t, user());
        expect(await record(t, c.$2), ProfileRecordOutcome.changed);
        expect(history.rows, hasLength(2));
        // and the same state again is not a third version
        expect(await record(t, c.$2), ProfileRecordOutcome.unchanged);
        expect(history.rows, hasLength(2));
      });
    }

    test(
      'first save with a failed download: text kept, picture added later',
      () async {
        pictures.failWith = Exception('x');
        media();
        expect(await record(t, user()), ProfileRecordOutcome.first);
        expect(history.rows.single.picFileRef, isNull);
        media();
        await record(t, user());
        expect(history.rows.last.picFileRef, isNotNull);
      },
    );
  });

  group('log hygiene', () {
    test(
      'a full pass with failures logs no bio, name, link, url or user',
      () async {
        pictures.failWith = Exception('$_bio $_name $_link');
        media();
        platform.refreshUserResults
          ..addOk(user())
          ..addFailure(const NetworkFailure());
        await pass.run();
        clock.advance(const Duration(hours: 7));
        await pass.run();
        final text = log.entries
            .map((e) => '${e.message} ${e.error} ${e.stack}')
            .join('\n');
        for (final secret in ['ZZSECRET', 'cdn.example', 'alice', 'sig=']) {
          expect(text, isNot(contains(secret)), reason: secret);
        }
      },
    );
  });
}

Future<AccountRepo> _accounts() async {
  final a = FakeAccountRepo();
  await a.upsert(
    LoginAccount(
      id: LoginAccount.unsavedId,
      platform: PlatformId.instagram,
      remoteUserId: 'me',
      username: 'me',
      status: AccountStatus.active,
      connectedAt: s.t0,
    ),
  );
  return a;
}

final class _FlippingBudget implements SpareBudget {
  _FlippingBudget(this._inner, {required this.afterCalls});
  final FakeSpareBudget _inner;
  final int afterCalls;
  int _n = 0;
  @override
  Future<bool> hasSpare() async => _n++ < afterCalls && await _inner.hasSpare();
}
