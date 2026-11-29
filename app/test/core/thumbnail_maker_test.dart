// T-062: the production thumbnail maker over the real Flutter codec.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/core/thumbnail_maker.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

Future<Uint8List> _png(int w, int h) async {
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF3366CC),
  );
  final image = await rec.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Future<(int, int)> _size(List<int> bytes) async {
  final codec = await ui.instantiateImageCodec(Uint8List.fromList(bytes));
  final frame = await codec.getNextFrame();
  final r = (frame.image.width, frame.image.height);
  frame.image.dispose();
  codec.dispose();
  return r;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  FlutterThumbnailMaker make({
    Future<Uint8List?> Function(String)? read,
    Future<Uint8List?> Function(String, int)? frame,
  }) => FlutterThumbnailMaker(
    readBytes: read ?? (_) async => null,
    videoFrame: frame ?? (_, _) async => null,
  );

  testWidgets('downscales a large image to at most 360 on the long side', (
    t,
  ) async {
    await t.runAsync(() async {
      final out = await make().fromImageBytes(await _png(1080, 540));
      expect(out, isNotNull);
      final (w, h) = await _size(out!);
      expect(w, 360);
      expect(h, 180);
    });
  });

  testWidgets('a portrait image is limited by its height', (t) async {
    await t.runAsync(() async {
      final out = await make().fromImageBytes(await _png(400, 1000));
      final (w, h) = await _size(out!);
      expect(h, 360);
      expect(w, 144);
    });
  });

  testWidgets('never upscales a small image', (t) async {
    await t.runAsync(() async {
      final out = await make().fromImageBytes(await _png(100, 50));
      final (w, h) = await _size(out!);
      expect((w, h), (100, 50));
    });
  });

  testWidgets('garbage and empty bytes give null, not an exception', (
    t,
  ) async {
    await t.runAsync(() async {
      expect(await make().fromImageBytes([1, 2, 3, 4]), isNull);
      expect(await make().fromImageBytes(const []), isNull);
    });
  });

  testWidgets('a saved photo is read through the reader and downscaled', (
    t,
  ) async {
    await t.runAsync(() async {
      String? asked;
      final png = await _png(800, 800);
      final out = await make(
        read: (uri) async {
          asked = uri;
          return png;
        },
      ).fromSavedFile('content://media/x/1', type: MediaType.photo);
      expect(asked, 'content://media/x/1');
      expect((await _size(out!)).$1, 360);
    });
  });

  testWidgets('a saved video asks the frame reader with the size', (t) async {
    await t.runAsync(() async {
      String? uri;
      int? size;
      final out = await make(
        frame: (u, s) async {
          uri = u;
          size = s;
          return Uint8List.fromList([5, 6]);
        },
      ).fromSavedFile('file:///p/v.mp4', type: MediaType.video, maxSize: 200);
      expect(uri, 'file:///p/v.mp4');
      expect(size, 200);
      expect(out, [5, 6]);
    });
  });

  testWidgets('a missing file or a throwing reader gives null', (t) async {
    await t.runAsync(() async {
      expect(
        await make().fromSavedFile('content://x', type: MediaType.photo),
        isNull,
      );
      final boom = make(
        read: (_) async => throw StateError('io'),
        frame: (_, _) async => throw StateError('io'),
      );
      expect(
        await boom.fromSavedFile('content://x', type: MediaType.photo),
        isNull,
      );
      expect(
        await boom.fromSavedFile('content://x', type: MediaType.video),
        isNull,
      );
    });
  });

  test('the default size is 360', () {
    expect(ThumbnailMaker.defaultMaxSize, 360);
  });
}
