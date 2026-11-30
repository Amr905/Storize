import 'package:flutter_test/flutter_test.dart';
import 'package:storize_data/db/db.dart';
import 'package:storize_data/repo/repo.dart';
import 'package:storize_domain/storize_domain.dart';

import '../db/db_test_helpers.dart';

void main() {
  late StorizeDatabase db;
  late DriftProfileHistoryRepo repo;
  late int a;
  late int b;

  setUp(() async {
    db = newDb();
    a = await db.targetsDao.insert(targetCompanion());
    b = await db.targetsDao.insert(
      targetCompanion(remoteUserId: 'u-2', username: 'user_two'),
    );
    repo = DriftProfileHistoryRepo(db);
  });
  tearDown(() => db.close());

  ProfileSnapshot snap(int target, int minutes, {String? ref, String? bio}) =>
      ProfileSnapshot(
        id: ProfileSnapshot.unsavedId,
        targetId: target,
        takenAt: minutesAfter(minutes),
        biography: bio,
        picFileRef: ref,
        picHash: ref == null ? null : 'h',
        picKey: ref == null ? null : '/p.jpg',
      );

  test('latest and list are newest first, per target', () async {
    await repo.insert(snap(a, 1, bio: 'one'));
    await repo.insert(snap(a, 3, bio: 'three'));
    await repo.insert(snap(b, 2, bio: 'other'));
    expect((await repo.latest(a))!.biography, 'three');
    expect((await repo.list(a)).map((s) => s.biography), ['three', 'one']);
    expect(await repo.latest(999), isNull);
  });

  test('watch emits again after an insert', () async {
    final seen = <int>[];
    final sub = repo.watch(a).listen((l) => seen.add(l.length));
    await pumpEventQueue();
    await repo.insert(snap(a, 1));
    await pumpEventQueue();
    await sub.cancel();
    expect(seen, containsAllInOrder([0, 1]));
  });

  test('setPicKey and nextDue update in place', () async {
    final s = await repo.insert(snap(a, 1, ref: 'file:///x/1.jpg'));
    await repo.setPicKey(s.id, '/new.jpg');
    expect((await repo.latest(a))!.picKey, '/new.jpg');
    expect(await repo.nextDue(a), isNull);
    await repo.setNextDue(a, minutesAfter(5));
    await repo.setNextDue(a, minutesAfter(9));
    expect(await repo.nextDue(a), minutesAfter(9));
  });

  test('pictureRefs are distinct and deleteForTarget keeps others', () async {
    await repo.insert(snap(a, 1, ref: 'file:///x/1.jpg'));
    await repo.insert(snap(a, 2, ref: 'file:///x/1.jpg'));
    await repo.insert(snap(a, 3));
    await repo.insert(snap(b, 4, ref: 'file:///y/1.jpg'));
    await repo.setNextDue(a, minutesAfter(1));
    expect(await repo.pictureRefs(a), ['file:///x/1.jpg']);

    await repo.deleteForTarget(a);
    expect(await repo.list(a), isEmpty);
    expect(await repo.nextDue(a), isNull);
    expect(await repo.list(b), hasLength(1));
  });

  test('deleting the target cascades to its profile history', () async {
    await repo.insert(snap(a, 1));
    await repo.setNextDue(a, minutesAfter(1));
    await db.targetsDao.deleteById(a);
    expect(await repo.list(a), isEmpty);
    expect(await repo.nextDue(a), isNull);
  });
}
