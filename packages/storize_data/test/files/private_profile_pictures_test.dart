import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storize_data/files/files.dart';
import 'package:storize_domain/storize_domain.dart';

void main() {
  late Directory tmp;
  late Directory pictures;
  late PrivateFiles priv;
  late PrivateProfilePictures store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('storize_profile_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    pictures = Directory('${tmp.path}/ext/Pictures')
      ..createSync(recursive: true);
    priv = PrivateFiles(pictures: () async => pictures);
    store = PrivateProfilePictures(priv);
  });

  final at = DateTime.utc(2026, 11, 30, 8);

  test('saves under Storize/<username>/.profile/<ts>.jpg, private', () async {
    final r = await store.save(
      username: 'fake_user',
      takenAt: at,
      bytes: Stream.fromIterable([
        [1, 2],
        [3],
      ]),
    );
    expect(r.fileRef, startsWith('file://'));
    final path = (await priv.pathOf(r.fileRef))!;
    expect(
      path,
      endsWith(
        'Pictures/Storize/fake_user/.profile/${at.millisecondsSinceEpoch}.jpg',
      ),
    );
    expect(File(path).readAsBytesSync(), [1, 2, 3]);
    expect(r.hash, PrivateFiles.sha256OfBytes([1, 2, 3]));
    expect(File('${pictures.path}/Storize/.nomedia').existsSync(), isTrue);
    expect(storageTargetOf(r.fileRef), StorageTarget.private);
  });

  test('equal bytes give equal hashes', () async {
    final x = await store.save(
      username: 'fake_user',
      takenAt: at,
      bytes: Stream.value([5, 5]),
    );
    final y = await store.save(
      username: 'fake_user',
      takenAt: at.add(const Duration(days: 1)),
      bytes: Stream.value([5, 5]),
    );
    expect(x.hash, y.hash);
    expect(x.fileRef, isNot(y.fileRef));
  });

  test('a failed or empty download leaves nothing behind', () async {
    Stream<List<int>> broken() async* {
      yield [1];
      throw const SocketException('x');
    }

    await expectLater(
      store.save(username: 'fake_user', takenAt: at, bytes: broken()),
      throwsA(anything),
    );
    await expectLater(
      store.save(
        username: 'fake_user',
        takenAt: at,
        bytes: const Stream.empty(),
      ),
      throwsA(isA<GalleryStoreException>()),
    );
    final dir = Directory('${pictures.path}/Storize/fake_user/.profile');
    expect(dir.listSync(), isEmpty);
  });

  test('delete removes the file, refuses outside the folder', () async {
    final r = await store.save(
      username: 'fake_user',
      takenAt: at,
      bytes: Stream.value([1]),
    );
    final outside = File('${tmp.path}/other.jpg')..writeAsBytesSync([1]);
    expect(await store.delete(Uri.file(outside.path).toString()), isFalse);
    expect(outside.existsSync(), isTrue);
    expect(await store.delete(r.fileRef), isTrue);
    expect(await store.delete(r.fileRef), isFalse);
  });
}
