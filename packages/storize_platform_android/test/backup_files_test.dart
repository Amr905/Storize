import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storize_platform_android/storize_platform_android.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  void mock(Future<Object?> Function(MethodCall) handler) {
    calls.clear();
    messenger.setMockMethodCallHandler(storizeBackupChannel, (call) {
      calls.add(call);
      return handler(call);
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(storizeBackupChannel, null),
    );
  }

  final api = StorizePlatformAndroid();
  final bytes = Uint8List.fromList([1, 2, 3]);

  test('save sends name and bytes and maps saved and cancelled', () async {
    mock((_) async => true);
    expect(await api.saveBackup('b.json', bytes), isTrue);
    expect(calls.single.method, 'saveBackup');
    expect(calls.single.arguments, {'name': 'b.json', 'bytes': bytes});
    mock((_) async => false);
    expect(await api.saveBackup('b.json', bytes), isFalse);
  });

  test('pick returns bytes or null when cancelled', () async {
    mock((_) async => bytes);
    expect(await api.pickBackup(), bytes);
    mock((_) async => null);
    expect(await api.pickBackup(), isNull);
  });

  test('pick refuses a result that is not bytes', () async {
    mock((_) async => 'text');
    await expectLater(
      api.pickBackup(),
      throwsA(isA<StorizePlatformException>()),
    );
  });

  test('share sends name and bytes', () async {
    mock((_) async => true);
    await api.shareBackup('b.json', bytes);
    expect(calls.single.method, 'shareBackup');
  });

  test('files over 2 MB are refused before any call', () async {
    mock((_) async => true);
    final big = Uint8List(storizeBackupMaxBytes + 1);
    await expectLater(
      api.saveBackup('b.json', big),
      throwsA(isA<StorizePlatformException>()),
    );
    await expectLater(
      api.shareBackup('b.json', big),
      throwsA(isA<StorizePlatformException>()),
    );
    expect(calls, isEmpty);
  });

  test('native errors become typed exceptions without content', () async {
    mock(
      (_) async => throw PlatformException(code: 'UNAVAILABLE', message: 'x'),
    );
    await expectLater(
      api.saveBackup('b.json', bytes),
      throwsA(isA<StorizePlatformException>()),
    );
    mock((_) async => throw MissingPluginException());
    await expectLater(
      api.pickBackup(),
      throwsA(isA<StorizePlatformException>()),
    );
  });
}
