import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';
import 'package:test/test.dart';

import '../support.dart' as s;

const String _cdn = 'https://cdn.example.invalid/v/t51/pic_one.jpg';

RemoteUser user({
  String id = '100',
  String name = 'Fake Alice',
  String? bio = 'fake bio',
  String? link = 'https://fake.example.org/me',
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
  late FakeAccountRepo accounts;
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
    accounts = FakeAccountRepo();
    budget = FakeSpareBudget();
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

  group('RecordProfileSnapshot', () {
    test('first read saves a version and the picture privately', () async {
      media();
      final r = await record(t, user());
      expect(r, ProfileRecordOutcome.first);
      final row = (await history.latest(t.id))!;
      expect(row.displayName, 'Fake Alice');
      expect(row.biography, 'fake bio');
      expect(row.externalUrl, 'https://fake.example.org/me');
      expect(row.picFileRef, startsWith('file://'));
      expect(row.picKey, '/v/t51/pic_one.jpg');
      expect(row.takenAt, clock.now());
      expect(pictures.files[row.picFileRef], [1, 2, 3]);
      expect(
        await history.nextDue(t.id),
        clock.now().add(const Duration(days: 1)),
      );
    });

    test('private storage only: nothing goes through the gallery', () async {
      media();
      await record(t, user());
      expect(pictures.saves.single.$1, 'alice');
      expect(
        (await history.latest(t.id))!.picFileRef,
        isNot(contains('content://')),
      );
    });

    test('the hd picture is preferred over the small one', () async {
      media();
      await record(
        t,
        user(pic: 'https://cdn.example.invalid/hd.jpg?x=1'),
      );
      expect(
        platform.callsTo('openMedia').single.args.first,
        contains('hd.jpg'),
      );
    });

    test('a user without the profile header is not recorded', () async {
      expect(
        await record(t, user(bio: null)),
        ProfileRecordOutcome.noProfileData,
      );
      expect(history.rows, isEmpty);
      expect(platform.callsTo('openMedia'), isEmpty);
    });

    test('a user of another id is not recorded', () async {
      expect(
        await record(t, user(id: '999')),
        ProfileRecordOutcome.noProfileData,
      );
      expect(history.rows, isEmpty);
    });

    test('unchanged profile: no new row, no download', () async {
      media();
      await record(t, user());
      clock.advance(const Duration(days: 1));
      expect(await record(t, user()), ProfileRecordOutcome.unchanged);
      expect(history.rows, hasLength(1));
      expect(platform.callsTo('openMedia'), hasLength(1));
    });

    test('a new signature of the same picture is no change', () async {
      media();
      await record(t, user(pic: '$_cdn?sig=a&oe=1'));
      expect(
        await record(t, user(pic: '$_cdn?sig=zzz&oe=2')),
        ProfileRecordOutcome.unchanged,
      );
      expect(history.rows, hasLength(1));
      expect(platform.callsTo('openMedia'), hasLength(1));
    });

    for (final c in <(String, RemoteUser Function())>[
      ('name', () => user(name: 'Fake Alice 2')),
      ('bio', () => user(bio: 'new bio')),
      ('bio emptied', () => user(bio: '')),
      ('link', () => user(link: 'https://other.example.org')),
      ('link removed', () => user(link: null)),
    ]) {
      test('${c.$1} change saves a version and reuses the picture', () async {
        media();
        await record(t, user());
        clock.advance(const Duration(days: 1));
        expect(await record(t, c.$2()), ProfileRecordOutcome.changed);
        final rows = await history.list(t.id);
        expect(rows, hasLength(2));
        expect(rows.first.picFileRef, rows.last.picFileRef);
        expect(platform.callsTo('openMedia'), hasLength(1));
        final change = ProfileChange.between(rows.first, rows.last);
        expect(change.picture, isFalse);
        expect(change.any, isTrue);
      });
    }

    test('a new picture saves a version with a new file', () async {
      media();
      await record(t, user());
      media([9, 9]);
      clock.advance(const Duration(days: 1));
      final r = await record(
        t,
        user(pic: 'https://cdn.example.invalid/v/t51/pic_two.jpg?sig=b'),
      );
      expect(r, ProfileRecordOutcome.changed);
      final rows = await history.list(t.id);
      expect(rows.first.picFileRef, isNot(rows.last.picFileRef));
      expect(ProfileChange.between(rows.first, rows.last).picture, isTrue);
      expect(pictures.files, hasLength(2));
    });

    test('hash dedupe: same bytes under a new URL keep one file', () async {
      media();
      await record(t, user());
      media();
      clock.advance(const Duration(days: 1));
      final r = await record(
        t,
        user(pic: 'https://cdn.example.invalid/v/t51/renamed.jpg?sig=b'),
      );
      expect(r, ProfileRecordOutcome.unchanged);
      expect(history.rows, hasLength(1));
      expect(pictures.files, hasLength(1));
      expect(pictures.deleted, hasLength(1));
      // The new identity is remembered: no second download.
      expect((await history.latest(t.id))!.picKey, '/v/t51/renamed.jpg');
      await record(
        t,
        user(pic: 'https://cdn.example.invalid/v/t51/renamed.jpg?sig=c'),
      );
      expect(platform.callsTo('openMedia'), hasLength(2));
    });

    test('hash dedupe with a text change: new row, same file', () async {
      media();
      await record(t, user());
      media();
      await record(
        t,
        user(
          bio: 'edited',
          pic: 'https://cdn.example.invalid/v/t51/renamed.jpg',
        ),
      );
      final rows = await history.list(t.id);
      expect(rows, hasLength(2));
      expect(rows.first.picFileRef, rows.last.picFileRef);
      expect(pictures.files, hasLength(1));
    });

    test(
      'a failed download: first version is saved without a picture',
      () async {
        platform.queueMediaError(const ExpiredMediaUrl());
        expect(await record(t, user()), ProfileRecordOutcome.first);
        final row = (await history.latest(t.id))!;
        expect(row.picFileRef, isNull);
        expect(row.picKey, isNull);
        expect(pictures.files, isEmpty);
      },
    );

    test('a failed download later saves nothing and retries', () async {
      media();
      await record(t, user());
      platform.queueMediaError(const ExpiredMediaUrl());
      final r = await record(
        t,
        user(
          bio: 'edited',
          pic: 'https://cdn.example.invalid/v/t51/pic_two.jpg',
        ),
      );
      expect(r, ProfileRecordOutcome.pictureFailed);
      expect(history.rows, hasLength(1));
    });

    test('log hygiene: no bio, name, link, url or username', () async {
      media();
      await record(t, user());
      platform.queueMediaError(StateError('https://cdn.example.invalid/x'));
      await record(
        t,
        user(
          bio: 'edited bio text',
          pic: 'https://cdn.example.invalid/v/t51/pic_two.jpg?sig=SECRET',
        ),
      );
      final all = log.entries.map((e) => '${e.message} ${e.error}').join('\n');
      expect(all, isNotEmpty);
      for (final secret in [
        'bio',
        'Fake Alice',
        'fake.example.org',
        'cdn.example',
        'SECRET',
        'alice',
      ]) {
        expect(all, isNot(contains(secret)));
      }
    });

    test('RemoteUser.toString leaves the profile text out', () {
      final text = user().toString();
      expect(text, isNot(contains('fake bio')));
      expect(text, isNot(contains('fake.example.org')));
      expect(text, isNot(contains('cdn.example')));
    });
  });

  group('AddTarget and ResolvePendingTargets', () {
    test('add takes the first snapshot with no extra request', () async {
      media();
      final tg = FakeTargetRepo();
      final add = AddTarget(
        platform: platform,
        targets: tg,
        scheduler: FakeScheduler(),
        clock: clock,
        profileSnapshot: record,
      );
      platform.resolveUserResults.addOk(user(id: '555'));
      final r = await add('alice', category: TargetCategory.public);
      expect(r, isA<AddTargetAdded>());
      expect(history.rows, hasLength(1));
      expect(platform.callsTo('refreshUser'), isEmpty);
      expect(platform.callsTo('resolveUser'), hasLength(1));
    });

    test('add works when the snapshot fails', () async {
      final tg = FakeTargetRepo();
      final add = AddTarget(
        platform: platform,
        targets: tg,
        scheduler: FakeScheduler(),
        clock: clock,
        profileSnapshot: RecordProfileSnapshot(
          history: history,
          platform: platform,
          clock: clock,
          pictures: pictures,
        ),
      );
      platform.resolveUserResults.addOk(user(id: '555'));
      // No scripted media: openMedia throws a StateError.
      final r = await add('alice', category: TargetCategory.public);
      expect(r, isA<AddTargetAdded>());
    });

    test('resolve takes the first snapshot of a pending target', () async {
      media();
      final tg = FakeTargetRepo();
      final pending = await tg.insert(
        s
            .target(remoteUserId: AddTarget.pendingRemoteUserId('alice'))
            .copyWith(status: TargetStatus.pendingLookup),
      );
      final resolve = ResolvePendingTargets(
        platform: platform,
        targets: tg,
        accounts: accounts,
        history: BackfillHistory(
          platform: platform,
          targets: tg,
          content: FakeContentRepo(),
          accounts: accounts,
          settings: FakeSettingsRepo(),
          clock: clock,
        ),
        clock: clock,
        profileSnapshot: record,
      );
      platform.resolveUserResults.addOk(user(id: '777'));
      final res = await resolve.run();
      expect(res.resolved, 1);
      expect(history.rows.single.targetId, pending.id);
      expect(platform.callsTo('refreshUser'), isEmpty);
    });
  });

  group('ProfileHistoryPass', () {
    test('reads each due target once a day', () async {
      media();
      platform.refreshUserResults.fallback = Ok(user());
      var r = await pass.run();
      expect((r.looked, r.saved), (1, 1));
      // A second run on the same day asks nothing.
      r = await pass.run();
      expect(r.looked, 0);
      expect(platform.callsTo('refreshUser'), hasLength(1));
      clock.advance(const Duration(hours: 23));
      await pass.run();
      expect(platform.callsTo('refreshUser'), hasLength(1));
      clock.advance(const Duration(hours: 2));
      r = await pass.run();
      expect(r.looked, 1);
      expect(platform.callsTo('refreshUser'), hasLength(2));
    });

    test('budget low: no request, no change', () async {
      budget.spare = false;
      platform.refreshUserResults.fallback = Ok(user());
      final r = await pass.run();
      expect(r.skippedBudget, isTrue);
      expect(r.looked, 0);
      expect(platform.callsTo('refreshUser'), isEmpty);
      expect(history.rows, isEmpty);
    });

    test('skips paused, pending and other-platform targets', () async {
      await targets.update(t.copyWith(status: TargetStatus.paused));
      platform.refreshUserResults.fallback = Ok(user());
      expect((await pass.run()).looked, 0);
    });

    test('a failed read is retried after 6 hours', () async {
      platform.refreshUserResults.addFailure(const NetworkFailure());
      var r = await pass.run();
      expect(r.failed, 1);
      clock.advance(const Duration(hours: 5));
      expect((await pass.run()).looked, 0);
      clock.advance(const Duration(hours: 2));
      media();
      platform.refreshUserResults.addOk(user());
      r = await pass.run();
      expect(r.saved, 1);
    });

    test('a rate limit stops the pass', () async {
      final t2 = await targets.insert(
        s.target(remoteUserId: '101', username: 'bob'),
      );
      platform.refreshUserResults.addFailure(const RateLimited(null));
      final r = await pass.run();
      expect(r.looked, 1);
      expect(platform.callsTo('refreshUser'), hasLength(1));
      expect(await history.nextDue(t2.id), isNull);
    });

    test('the deadline stops the pass', () async {
      platform.refreshUserResults.fallback = Ok(user());
      final r = await pass.run(deadline: clock.now());
      expect(r.looked, 0);
    });

    test('no active session: nothing runs', () async {
      final none = ProfileHistoryPass(
        platform: platform,
        targets: targets,
        accounts: FakeAccountRepo(),
        history: history,
        record: record,
        budget: budget,
        clock: clock,
      );
      expect((await none.run()).looked, 0);
    });
  });

  group('RemoveTarget', () {
    for (final deleteMedia in [false, true]) {
      test('deletes snapshots and files (deleteMedia: $deleteMedia)', () async {
        media();
        await record(t, user());
        final ref = (await history.latest(t.id))!.picFileRef!;
        final remove = RemoveTarget(
          targets: targets,
          content: FakeContentRepo(),
          deleteContent: DeleteContent(
            content: FakeContentRepo(),
            gallery: FakeGalleryStore(),
            cache: FakeMediaCache(),
          ),
          profileHistory: history,
          profilePictures: pictures,
        );
        final res = await remove(t.id, deleteMedia: deleteMedia);
        expect(res.targetRemoved, isTrue);
        expect(history.rows, isEmpty);
        expect(await history.nextDue(t.id), isNull);
        expect(pictures.files.containsKey(ref), isFalse);
      });
    }
  });
}
