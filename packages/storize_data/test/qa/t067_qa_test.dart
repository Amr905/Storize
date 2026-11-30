// QA tests for T-067 (FR-84): private storage containment and cleanup.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storize_data/files/files.dart';
import 'package:storize_data/repo/repo.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';

import '../repo/support/builders.dart';
import '../repo/support/harness.dart';

void main() {
  late Directory tmp;
  late Directory pictures;
  late PrivateFiles priv;
  late PrivateProfilePictures store;
  final at = DateTime.utc(2026, 11, 30, 8);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('storize_qa67_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    pictures = Directory('${tmp.path}/ext/Pictures')
      ..createSync(recursive: true);
    priv = PrivateFiles(pictures: () async => pictures);
    store = PrivateProfilePictures(priv);
  });

  List<String> filesOutsideRoot() => [
    for (final e in tmp.listSync(recursive: true, followLinks: false))
      if (e is File && !e.path.startsWith('${pictures.path}/Storize/')) e.path,
  ];

  for (final name in [
    '..',
    '.',
    '...',
    '',
    'a/b',
    r'a\b',
    '../../escape',
    '%2e%2e',
    'ünï_çødé',
    'a\u0000b',
  ]) {
    test(
      'username "${name.replaceAll('\u0000', r'\0')}" stays inside',
      () async {
        try {
          final r = await store.save(
            username: name,
            takenAt: at,
            bytes: Stream.value([1, 2]),
          );
          final path = (await priv.pathOf(r.fileRef))!;
          expect(path, contains('${pictures.path}/Storize/'));
          expect(path, isNot(contains('/../')));
        } on GalleryStoreException {
          // refused: fine
        }
        expect(filesOutsideRoot(), isEmpty);
        expect(File('${tmp.path}/escape').existsSync(), isFalse);
      },
    );
  }

  test('delete refuses traversal refs and keeps foreign files', () async {
    final keep = File('${tmp.path}/ext/keep.jpg')..writeAsBytesSync([9]);
    final r = await store.save(
      username: 'fake_user',
      takenAt: at,
      bytes: Stream.value([1]),
    );
    final sneaky = r.fileRef.replaceFirst(
      '/Storize/fake_user/',
      '/Storize/../../keep.jpg#/',
    );
    expect(await store.delete(sneaky), isFalse);
    expect(
      await store.delete('file://${pictures.path}/Storize/../../keep.jpg'),
      isFalse,
    );
    expect(await store.delete('content://media/external/images/1'), isFalse);
    expect(keep.existsSync(), isTrue);
  });

  test(
    'RemoveTarget on real drift + real files: only that target goes',
    () async {
      final h = DriftHarness();
      addTearDown(h.dispose);
      final repo = DriftProfileHistoryRepo(h.db);
      final a = (await h.targets.insert(aTarget())).id;
      final b = (await h.targets.insert(
        aTarget(remoteUserId: 'u-2', username: 'beta'),
      )).id;
      Future<StoredProfilePicture> put(String u, int n) => store.save(
        username: u,
        takenAt: at.add(Duration(days: n)),
        bytes: Stream.value([n]),
      );
      final pa1 = await put('alpha', 1);
      final pa2 = await put('alpha', 2);
      final pb = await put('beta', 3);
      for (final (id, p, m) in [(a, pa1, 1), (a, pa2, 2), (b, pb, 3)]) {
        await repo.insert(
          ProfileSnapshot(
            id: ProfileSnapshot.unsavedId,
            targetId: id,
            takenAt: at.add(Duration(days: m)),
            biography: 'x',
            picFileRef: p.fileRef,
            picHash: p.hash,
            picKey: '/p$m',
          ),
        );
      }
      await repo.setNextDue(a, at);
      final foreign = File('${pictures.path}/Storize/alpha/mine.jpg')
        ..writeAsBytesSync([7]);
      final content = FakeContentRepo();
      final res = await RemoveTarget(
        targets: h.targets,
        content: content,
        deleteContent: DeleteContent(
          content: content,
          gallery: FakeGalleryStore(),
          cache: FakeMediaCache(),
        ),
        profileHistory: repo,
        profilePictures: store,
      )(a, deleteMedia: false);
      expect(res.targetRemoved, isTrue);
      expect(await repo.list(a), isEmpty);
      expect(await repo.nextDue(a), isNull);
      expect(await priv.exists(pa1.fileRef), isFalse);
      expect(await priv.exists(pa2.fileRef), isFalse);
      expect(await priv.exists(pb.fileRef), isTrue);
      expect(await repo.list(b), hasLength(1));
      expect(foreign.existsSync(), isTrue); // not a snapshot file: untouched
    },
  );

  test(
    'deleting a target row alone cascades snapshots and due times',
    () async {
      final h = DriftHarness();
      addTearDown(h.dispose);
      final repo = DriftProfileHistoryRepo(h.db);
      final a = (await h.targets.insert(aTarget())).id;
      await repo.insert(
        ProfileSnapshot(
          id: ProfileSnapshot.unsavedId,
          targetId: a,
          takenAt: at,
          biography: 'x',
        ),
      );
      await repo.setNextDue(a, at);
      await h.targets.delete(a);
      expect(await repo.list(a), isEmpty);
      expect(await repo.nextDue(a), isNull);
    },
  );
}
