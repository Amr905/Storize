// T-062: the display thumbnail candidate. Synthetic ZZFAKE_ data only.
import 'package:flutter_test/flutter_test.dart';
import 'package:storize_instagram/mapper/mapper.dart';
import 'package:storize_model/storize_model.dart';

const _media = MediaMapper();

Node _n(Map<String, Object?> m) => Node.root(m, 'item');

Map<String, Object?> _cands(List<int> widths) => {
  'candidates': [
    for (final w in widths)
      {'url': 'https://zzfake.invalid/w$w', 'width': w, 'height': w},
  ],
};

Map<String, Object?> _photo(List<int> widths, {String pk = 'ZZFAKE_p'}) => {
  'pk': pk,
  'code': 'ZZFAKE_code',
  'media_type': 1,
  'taken_at': 1800000000,
  'image_versions2': _cands(widths),
};

Map<String, Object?> _video(List<int> widths) => {
  'pk': 'ZZFAKE_v',
  'code': 'ZZFAKE_code',
  'media_type': 2,
  'taken_at': 1800000000,
  'video_duration': 3.0,
  'image_versions2': _cands(widths),
  'video_versions': [
    {'url': 'https://zzfake.invalid/video', 'width': 720, 'height': 1280},
  ],
};

void main() {
  test('picks the smallest candidate that is at least 320 wide', () {
    final c = _media.post(_n(_photo([1080, 750, 480, 320, 240, 150])));
    expect(c.slides.single.thumbnailUrl, 'https://zzfake.invalid/w320');
    expect(c.thumbnailUrl, 'https://zzfake.invalid/w320');
    // The media itself is still the largest one.
    expect(c.slides.single.url, 'https://zzfake.invalid/w1080');
  });

  test('takes the next size up when 320 is missing', () {
    final c = _media.post(_n(_photo([1080, 640, 480, 240])));
    expect(c.thumbnailUrl, 'https://zzfake.invalid/w480');
  });

  test('takes the widest when every candidate is small', () {
    final c = _media.post(_n(_photo([150, 240, 100])));
    expect(c.thumbnailUrl, 'https://zzfake.invalid/w240');
  });

  test('skips candidates without url or size', () {
    final item = _photo([1080, 480]);
    (item['image_versions2']! as Map<String, Object?>)['candidates'] = [
      {'url': '', 'width': 400, 'height': 400},
      {'url': 'https://zzfake.invalid/nosize'},
      {'url': 'https://zzfake.invalid/w480', 'width': 480, 'height': 480},
      {'url': 'https://zzfake.invalid/w1080', 'width': 1080, 'height': 1080},
    ];
    expect(_media.post(_n(item)).thumbnailUrl, 'https://zzfake.invalid/w480');
  });

  test('a video gets its cover frame as the thumbnail', () {
    final c = _media.post(_n(_video([1080, 480, 150])));
    final slide = c.slides.single;
    expect(slide.type, MediaType.video);
    expect(slide.url, 'https://zzfake.invalid/video');
    expect(slide.thumbnailUrl, 'https://zzfake.invalid/w480');
  });

  test('stories and highlight items keep it too', () {
    final item = {
      ..._video([480]),
      'expiring_at': 1800086400,
    };
    expect(_media.story(_n(item))!.thumbnailUrl, 'https://zzfake.invalid/w480');
    expect(
      _media.highlight(_n(item), highlightId: 'h', order: 0)!.thumbnailUrl,
      'https://zzfake.invalid/w480',
    );
  });

  test('each carousel child has its own thumbnail', () {
    final node = {
      ..._photo([1080]),
      'media_type': 8,
      'carousel_media': [
        {
          ..._photo([1080, 320], pk: 'c0'),
        },
        {
          ..._video([1080, 480]),
        },
        {
          ..._photo([1080, 750, 640]),
        },
      ],
    };
    final c = _media.post(_n(node));
    expect(c.slides.map((s) => s.thumbnailUrl), [
      'https://zzfake.invalid/w320',
      'https://zzfake.invalid/w480',
      'https://zzfake.invalid/w640',
    ]);
    // The first child stands for the whole carousel.
    expect(c.thumbnailUrl, 'https://zzfake.invalid/w320');
  });

  test('the thumbnail URL never reaches toString', () {
    final c = _media.post(_n(_photo([480])));
    expect(c.toString(), isNot(contains('zzfake')));
    expect(c.slides.single.toString(), isNot(contains('zzfake')));
  });
}
