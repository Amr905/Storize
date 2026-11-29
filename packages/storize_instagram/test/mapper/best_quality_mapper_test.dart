// FR-81 best quality: the mapper picks the largest image, the largest (then
// highest-bitrate, then highest-type) video, per carousel slide and on every
// path. Synthetic fixtures only (ZZFAKE_ values, .invalid URLs).
// ignore_for_file: lines_longer_than_80_chars
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storize_instagram/mapper/mapper.dart';
import 'package:storize_model/storize_model.dart';

const _media = MediaMapper();

Map<String, Object?> _v(
  String name, {
  int? w,
  int? h,
  int? bandwidth,
  int? type,
  bool noUrl = false,
}) => {
  if (!noUrl) 'url': 'https://cdn.example.invalid/ZZFAKE_$name.mp4',
  'width': ?w,
  'height': ?h,
  'bandwidth': ?bandwidth,
  'type': ?type,
};

Map<String, Object?> _video(
  List<Map<String, Object?>> versions, {
  String? dash,
  int? originalWidth,
  int? originalHeight,
}) => {
  'pk': 'ZZFAKE_video',
  'code': 'ZZFAKE_code',
  'media_type': 2,
  'taken_at': 1800000000,
  'video_duration': 12.5,
  'video_versions': versions,
  'video_dash_manifest': ?dash,
  'original_width': ?originalWidth,
  'original_height': ?originalHeight,
  'image_versions2': {
    'candidates': [
      {
        'url': 'https://cdn.example.invalid/ZZFAKE_cover.jpg',
        'width': 90,
        'height': 160,
      },
    ],
  },
};

Map<String, Object?> _photo(List<Map<String, Object?>> candidates) => {
  'pk': 'ZZFAKE_photo',
  'code': 'ZZFAKE_code',
  'media_type': 1,
  'taken_at': 1800000000,
  'image_versions2': {'candidates': candidates},
};

Map<String, Object?> _img(String name, {int? w, int? h, bool noUrl = false}) =>
    {
      if (!noUrl) 'url': 'https://cdn.example.invalid/ZZFAKE_$name.jpg',
      'width': ?w,
      'height': ?h,
    };

RemoteMedia _story(Map<String, Object?> item) =>
    _media.story(Node.root(item, 'item'))!.slides.single;

RemoteMedia _firstSlide(Map<String, Object?> node) =>
    _media.post(Node.root(node, 'node')).slides.single;

String _urlOf(RemoteMedia m) => m.url.split('/').last;

void main() {
  group('video picker (FR-81)', () {
    test('largest area wins over a smaller entry listed first', () {
      final m = _firstSlide(
        _video([_v('small', w: 360, h: 640), _v('big', w: 720, h: 1280)]),
      );
      expect(_urlOf(m), 'ZZFAKE_big.mp4');
      expect(m.width, 720);
    });

    test('equal areas: the higher bandwidth wins', () {
      final m = _firstSlide(
        _video([
          _v('low', w: 720, h: 1280, bandwidth: 800000),
          _v('high', w: 720, h: 1280, bandwidth: 2400000),
        ]),
      );
      expect(_urlOf(m), 'ZZFAKE_high.mp4');
    });

    test('equal areas and bandwidth: the higher type (101/102/103) wins', () {
      final m = _firstSlide(
        _video([
          _v('t101', w: 720, h: 1280, bandwidth: 1000000, type: 101),
          _v('t103', w: 720, h: 1280, bandwidth: 1000000, type: 103),
          _v('t102', w: 720, h: 1280, bandwidth: 1000000, type: 102),
        ]),
      );
      expect(_urlOf(m), 'ZZFAKE_t103.mp4');
    });

    test('bandwidth missing on one side ranks as 0 (present beats absent)', () {
      final m = _firstSlide(
        _video([
          _v('none', w: 720, h: 1280),
          _v('some', w: 720, h: 1280, bandwidth: 1),
        ]),
      );
      expect(_urlOf(m), 'ZZFAKE_some.mp4');
    });

    test('full tie (same area, bandwidth and type): the first entry wins', () {
      final m = _firstSlide(
        _video([
          _v('first', w: 720, h: 1280, bandwidth: 5, type: 101),
          _v('second', w: 720, h: 1280, bandwidth: 5, type: 101),
        ]),
      );
      expect(_urlOf(m), 'ZZFAKE_first.mp4');
    });

    test('missing width or height counts as area 0 but is kept when it is the only entry', () {
      final m = _firstSlide(_video([_v('nosize')]));
      expect(_urlOf(m), 'ZZFAKE_nosize.mp4');
      // No size on the rendition: the width falls back to the cover (90).
      expect(m.width, 90);
    });

    test(
      'a sized entry beats an entry with no size, even when listed later',
      () {
        final m = _firstSlide(
          _video([
            _v('nosize', bandwidth: 9999999, type: 103),
            _v('sized', w: 360, h: 640),
          ]),
        );
        expect(_urlOf(m), 'ZZFAKE_sized.mp4');
      },
    );

    test('an entry with no URL is skipped even when it is the largest', () {
      final m = _firstSlide(
        _video([
          _v('huge', w: 4000, h: 4000, noUrl: true),
          _v('ok', w: 360, h: 640),
        ]),
      );
      expect(_urlOf(m), 'ZZFAKE_ok.mp4');
    });

    test(
      'only entries without a URL: the video is unsupported, not a crash',
      () {
        final node = _video([_v('x', w: 1, h: 1, noUrl: true)]);
        expect(
          () => _media.post(Node.root(node, 'node')),
          throwsA(isA<SchemaException>()),
        );
      },
    );
  });

  group('image picker (FR-81)', () {
    test('largest area wins', () {
      final m = _firstSlide(
        _photo([_img('small', w: 320, h: 320), _img('big', w: 1080, h: 1350)]),
      );
      expect(_urlOf(m), 'ZZFAKE_big.jpg');
    });

    test('a candidate with a missing size is kept when it is the only one', () {
      final m = _firstSlide(_photo([_img('nosize')]));
      expect(_urlOf(m), 'ZZFAKE_nosize.jpg');
      expect(m.width, 0);
    });

    test('a sized candidate beats a size-less one', () {
      final m = _firstSlide(
        _photo([_img('nosize'), _img('sized', w: 150, h: 150)]),
      );
      expect(_urlOf(m), 'ZZFAKE_sized.jpg');
    });

    test('an image candidate with no URL is skipped', () {
      final m = _firstSlide(
        _photo([
          _img('huge', w: 4000, h: 4000, noUrl: true),
          _img('ok', w: 100, h: 100),
        ]),
      );
      expect(_urlOf(m), 'ZZFAKE_ok.jpg');
    });
  });

  group('carousels and other paths (FR-81)', () {
    test('a carousel mixing video and image picks the best per child', () {
      final node = {
        'pk': 'ZZFAKE_car',
        'code': 'ZZFAKE_code',
        'media_type': 8,
        'taken_at': 1800000000,
        'carousel_media': [
          _photo([
            _img('a_small', w: 100, h: 100),
            _img('a_big', w: 1080, h: 1080),
          ]),
          _video([
            _v('v_small', w: 360, h: 640),
            _v('v_big', w: 720, h: 1280, bandwidth: 2),
          ]),
          _photo([_img('c_only', w: 10, h: 10)]),
        ],
      };
      final post = _media.post(Node.root(node, 'node'));
      expect(post.slides.map((s) => s.index), [0, 1, 2]);
      expect(_urlOf(post.slides[0]), 'ZZFAKE_a_big.jpg');
      expect(_urlOf(post.slides[1]), 'ZZFAKE_v_big.mp4');
      expect(post.slides[1].type, MediaType.video);
      expect(_urlOf(post.slides[2]), 'ZZFAKE_c_only.jpg');
    });

    test('a story video uses the same picker', () {
      final item = {
        ..._video([
          _v('s_small', w: 360, h: 640),
          _v('s_big', w: 720, h: 1280),
        ]),
        'pk': 'ZZFAKE_story',
        'expiring_at': 1800086400,
      };
      expect(_urlOf(_story(item)), 'ZZFAKE_s_big.mp4');
    });

    test('a story photo uses the largest candidate', () {
      final item = {
        ..._photo([
          _img('p_small', w: 320, h: 320),
          _img('p_big', w: 1080, h: 1080),
        ]),
        'pk': 'ZZFAKE_story_photo',
        'expiring_at': 1800086400,
      };
      expect(_urlOf(_story(item)), 'ZZFAKE_p_big.jpg');
    });
  });

  group('DASH higher-quality flag (FR-81)', () {
    const manifestTaller =
        '<MPD><Period><AdaptationSet>'
        '<Representation id="a" height="360" bandwidth="1"/> '
        "<Representation id='b' height='1080' bandwidth='9'/> "
        '</AdaptationSet></Period></MPD>';

    test(
      'true when a DASH representation is taller than the progressive best',
      () {
        final m = _firstSlide(
          _video([_v('prog', w: 540, h: 960)], dash: manifestTaller),
        );
        expect(_urlOf(m), 'ZZFAKE_prog.mp4');
        expect(m.higherQualityAvailable, isTrue);
      },
    );

    test('false when the progressive best is as tall as the DASH best', () {
      final m = _firstSlide(
        _video([_v('prog', w: 1080, h: 1920)], dash: manifestTaller),
      );
      expect(m.higherQualityAvailable, isFalse);
    });

    test('false without a manifest', () {
      final m = _firstSlide(_video([_v('prog', w: 720, h: 1280)]));
      expect(m.higherQualityAvailable, isFalse);
    });

    test('false when the manifest has no readable heights', () {
      final m = _firstSlide(
        _video([
          _v('prog', w: 720, h: 1280),
        ], dash: '<MPD><garbage height="x"/></MPD>'),
      );
      expect(m.higherQualityAvailable, isFalse);
    });

    test('false when the progressive height is unknown (no guess)', () {
      final m = _firstSlide(_video([_v('prog')], dash: manifestTaller));
      expect(m.higherQualityAvailable, isFalse);
    });

    test('a DASH-only video is still left out, not flagged', () {
      final node = _video(const [], dash: manifestTaller);
      final post = _media.post(Node.root(node, 'node'));
      expect(post.slides, isEmpty);
      expect(post.extras[unsupportedStreamKey], [0]);
    });

    test('the flag is not part of the photo media', () {
      final m = _firstSlide(_photo([_img('p', w: 10, h: 10)]));
      expect(m.higherQualityAvailable, isFalse);
    });
  });

  group('guard (FR-81)', () {
    test('no mapper indexes candidates[0] or versions[0] (the thumbnail picker iterates)', () {
      final dir = Directory('lib/mapper');
      final pattern = RegExp(
        r'(candidates|versions)\s*(\[\s*0\s*\]|\.first\b)',
      );
      final offenders = <String>[];
      for (final f in dir.listSync().whereType<File>().where(
        (f) => f.path.endsWith('.dart'),
      )) {
        final lines = f.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          if (pattern.hasMatch(lines[i])) offenders.add('${f.path}:${i + 1}');
        }
      }
      expect(offenders, isEmpty);
    });
  });
}
