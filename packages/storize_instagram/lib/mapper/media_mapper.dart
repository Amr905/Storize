import 'package:storize_instagram/mapper/node.dart';
import 'package:storize_model/storize_model.dart';

/// `RemoteContent.extras` key listing slide indexes that have only a DASH
/// stream (no progressive MP4). Those slides are left out of `slides`; the
/// downloader records them as `FAILED(unsupported_stream)` (TECH_SPEC 4.1).
const String unsupportedStreamKey = 'unsupported_stream';

/// `RemoteContent.extras` key for link stickers (stories).
const String linkStickersKey = 'link_stickers';

/// Maps one Instagram media object to `RemoteContent`.
///
/// The same media dictionary appears in story reels, in the timeline and in
/// `media/<pk>/info/`, whatever transport fetched it, so this mapper does not
/// know about transports. Unknown keys are ignored.
final class MediaMapper {
  /// Creates the mapper.
  const MediaMapper();

  /// Audience values that mean "close friends" (sanitizer known values).
  static const Set<String> _closeFriendsAudiences = {
    'besties',
    'close_friends',
  };

  /// Whether a story item is a live broadcast (dropped, FR-28).
  ///
  /// Synthetic and unverified: the capture has no live item. Matches
  /// `product_type` live, `is_live`, or a `broadcast_id`.
  bool isLive(Node item) {
    final product = item['product_type'].stringOrNull?.toLowerCase();
    return product == 'live' ||
        item['is_live'].boolOrNull == true ||
        !item['broadcast_id'].isNull;
  }

  /// Maps a story item. Returns null for a live item.
  RemoteContent? story(Node item) {
    if (isLive(item)) return null;
    _mediaType(item, allowCarousel: false);
    final slide = _slide(item, 0);
    final extras = <String, Object?>{
      if (_linkStickers(item) case final stickers when stickers.isNotEmpty)
        linkStickersKey: stickers,
      if (slide.unsupported) unsupportedStreamKey: const [0],
    };
    return RemoteContent(
      remoteId: item['pk'].string,
      kind: ContentKind.story,
      postedAt: item['taken_at'].unixTime,
      expiresAt: item['expiring_at'].unixTime,
      locationName: _locationName(item),
      taggedUsernames: _taggedUsernames(item),
      closeFriends: _closeFriends(item),
      slides: [?slide.media],
      extras: extras,
    );
  }

  /// Maps an item of a highlight: a story-shaped item with kind highlight and
  /// the [HighlightExtras] keys. `expiring_at` is not read (highlights do not
  /// expire). Returns null for a live item.
  RemoteContent? highlight(
    Node item, {
    required String highlightId,
    required int order,
    String? title,
  }) {
    if (isLive(item)) return null;
    _mediaType(item, allowCarousel: false);
    final slide = _slide(item, 0);
    return RemoteContent(
      remoteId: item['pk'].string,
      kind: ContentKind.highlight,
      postedAt: item['taken_at'].unixTime,
      caption: _caption(item),
      locationName: _locationName(item),
      taggedUsernames: _taggedUsernames(item),
      closeFriends: _closeFriends(item),
      slides: [?slide.media],
      extras: {
        if (_linkStickers(item) case final stickers when stickers.isNotEmpty)
          linkStickersKey: stickers,
        if (slide.unsupported) unsupportedStreamKey: const [0],
        HighlightExtras.id: highlightId,
        HighlightExtras.title: ?title,
        HighlightExtras.order: order,
      },
    );
  }

  /// Maps a post (a timeline node or a `media/info` item).
  ///
  /// [pinned] and [collab] only set markers in `extras`. `pinned` means
  /// "pinned by any user" (a co-author counts), not necessarily the profile
  /// owner.
  RemoteContent post(Node node, {bool pinned = false, bool collab = false}) {
    final kind = _mediaType(node, allowCarousel: true);
    final postedAt = node['taken_at'].unixTime;
    final slides = <RemoteMedia>[];
    final unsupported = <int>[];
    var carouselChildren = const <Node>[];
    if (kind == _Kind.carousel) {
      final children = node['carousel_media'].list;
      carouselChildren = children;
      if (children.isEmpty) throw SchemaException(node['carousel_media'].path);
      for (var i = 0; i < children.length; i++) {
        final slide = _slide(children[i], i);
        if (slide.media != null) slides.add(slide.media!);
        if (slide.unsupported) unsupported.add(i);
      }
    } else {
      final slide = _slide(node, 0);
      if (slide.media != null) slides.add(slide.media!);
      if (slide.unsupported) unsupported.add(0);
    }
    final product = node['product_type'].stringOrNull;
    final postType = switch (kind) {
      _Kind.photo => PostType.photo,
      _Kind.carousel => PostType.carousel,
      _Kind.video => product == 'clips' ? PostType.reel : PostType.video,
    };
    return RemoteContent(
      remoteId: node['pk'].string,
      kind: ContentKind.post,
      shortcode: node['code'].string,
      postType: postType,
      postedAt: postedAt,
      caption: _caption(node),
      locationName: _locationName(node),
      taggedUsernames: _taggedUsernames(node, carouselChildren),
      slides: slides,
      extras: {
        if (pinned) 'pinned': true,
        if (collab) 'collab': true,
        if (unsupported.isNotEmpty) unsupportedStreamKey: unsupported,
      },
    );
  }

  /// The caption text. Tolerant: a missing or odd-typed field gives null.
  String? _caption(Node item) {
    final text = item['caption']['text'].value;
    return text is String && text.isNotEmpty ? text : null;
  }

  /// `location.name`. Tolerant: absent or odd types give null.
  String? _locationName(Node item) {
    final name = item['location']['name'].value;
    if (name is! String) return null;
    final trimmed = name.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Most tagged usernames kept per item.
  static const int _maxTags = 50;

  /// `usertags.in[].user.username` of [item] and of each carousel child,
  /// deduplicated in order and capped at [_maxTags]. Tolerant of any shape.
  List<String> _taggedUsernames(Node item, [List<Node> children = const []]) {
    final out = <String>[];
    final seen = <String>{};
    void collect(Node n) {
      final tags = n['usertags']['in'].value;
      if (tags is! List<Object?>) return;
      for (final tag in tags) {
        if (out.length >= _maxTags) return;
        if (tag is! Map<String, Object?>) continue;
        final user = tag['user'];
        if (user is! Map<String, Object?>) continue;
        final name = user['username'];
        if (name is! String) continue;
        final trimmed = name.trim();
        if (trimmed.isEmpty || !seen.add(trimmed.toLowerCase())) continue;
        out.add(trimmed);
      }
    }

    collect(item);
    children.forEach(collect);
    return out;
  }

  _Kind _mediaType(Node item, {required bool allowCarousel}) {
    return switch (item['media_type'].integer) {
      1 => _Kind.photo,
      2 => _Kind.video,
      8 when allowCarousel => _Kind.carousel,
      _ => throw SchemaException(item['media_type'].path),
    };
  }

  bool _closeFriends(Node item) {
    final audience = item['audience'].stringOrNull?.toLowerCase();
    return audience != null && _closeFriendsAudiences.contains(audience);
  }

  /// Link stickers. The shape is unverified: each entry is expected to hold
  /// `story_link.url` (and maybe `link_title`). Entries without a URL are
  /// skipped instead of failing the whole item.
  List<Map<String, Object?>> _linkStickers(Node item) {
    final raw = item['story_link_stickers'];
    final v = raw.value;
    if (v is! List<Object?>) return const [];
    final out = <Map<String, Object?>>[];
    for (final entry in raw.list) {
      final link = entry['story_link'];
      final url = link['url'].value;
      if (url is! String || url.isEmpty) continue;
      final title = link['link_title'].value;
      out.add({
        'url': url,
        if (title is String && title.isNotEmpty) 'title': title,
      });
    }
    return out;
  }

  /// The best rendition of a single image or video object (a story item, a
  /// post, or a carousel child).
  _Slide _slide(Node item, int index) {
    final isVideo = item['media_type'].integer == 2;
    final candidates = item['image_versions2']['candidates'];
    final cover = _bestImage(candidates);
    final thumb = _thumbnailImage(candidates);
    if (!isVideo) {
      if (cover == null) {
        throw SchemaException(item['image_versions2']['candidates'].path);
      }
      return _Slide(
        RemoteMedia(
          index: index,
          type: MediaType.photo,
          url: cover.url,
          width: cover.width,
          height: cover.height,
          thumbnailUrl: thumb?.url,
        ),
      );
    }
    final video = _bestVideo(item['video_versions']);
    final manifest = item['video_dash_manifest'].stringOrNull;
    if (video == null) {
      if (manifest != null && manifest.isNotEmpty) {
        return const _Slide(null, unsupported: true);
      }
      throw SchemaException(item['video_versions'].path);
    }
    final width =
        video.widthOrNull ??
        item['original_width'].intOrNull ??
        cover?.width ??
        0;
    final height =
        video.heightOrNull ??
        item['original_height'].intOrNull ??
        cover?.height ??
        0;
    final seconds = item['video_duration'].numOrNull;
    // A DASH representation taller than the progressive pick is kept only as
    // a flag: Storize does not mux DASH (FR-81).
    // Only a height the progressive rendition (or original_height) reports is
    // compared; the cover's height is a guess, so it does not count.
    final knownHeight = video.heightOrNull ?? item['original_height'].intOrNull;
    final dashHeight = manifest == null ? null : _dashMaxHeight(manifest);
    final higher =
        dashHeight != null && knownHeight != null && dashHeight > knownHeight;
    return _Slide(
      RemoteMedia(
        index: index,
        type: MediaType.video,
        url: video.url,
        width: width,
        height: height,
        duration: seconds == null
            ? null
            : Duration(milliseconds: (seconds * 1000).round()),
        thumbnailUrl: thumb?.url,
        higherQualityAvailable: higher,
      ),
    );
  }

  /// The tallest `Representation` height in a DASH manifest, or null when
  /// none is readable. A regex on purpose: the manifest is only inspected,
  /// never parsed as a document, and any odd shape gives null.
  static int? _dashMaxHeight(String manifest) {
    int? max;
    for (final tag in _representationTag.allMatches(manifest)) {
      final h = _heightAttr.firstMatch(tag.group(0)!)?.group(1);
      final value = h == null ? null : int.tryParse(h);
      if (value != null && (max == null || value > max)) max = value;
    }
    return max;
  }

  static final RegExp _representationTag = RegExp(r'<Representation\b[^>]*>');
  static final RegExp _heightAttr = RegExp(r'''\bheight=["'](\d{1,6})["']''');

  /// Largest `width * height`; the first one wins a tie. An entry without
  /// a size counts as area 0, so it is still picked when it is the only
  /// one. Entries without a URL are skipped.
  _Candidate? _bestImage(Node candidates) {
    _Candidate? best;
    for (final c in candidates.listOrEmpty) {
      final url = c['url'].value;
      if (url is! String || url.isEmpty) continue;
      final candidate = _Candidate(
        url,
        c['width'].intOrNull,
        c['height'].intOrNull,
      );
      if (best == null || candidate.area > best.area) best = candidate;
    }
    return best;
  }

  /// The width the display thumbnail should have at least.
  static const int _thumbMinWidth = 320;

  /// The smallest candidate that is at least [_thumbMinWidth] wide (about 320
  /// to 480 px on Instagram's usual ladder); when every candidate is smaller,
  /// the widest one. Entries without a URL or width are skipped; the first
  /// wins a tie.
  _Candidate? _thumbnailImage(Node candidates) {
    _Candidate? enough;
    _Candidate? widest;
    for (final c in candidates.listOrEmpty) {
      final url = c['url'].value;
      final w = c['width'].intOrNull;
      final h = c['height'].intOrNull;
      if (url is! String || url.isEmpty || w == null || h == null) continue;
      final candidate = _Candidate(url, w, h);
      if (w >= _thumbMinWidth) {
        if (enough == null || w < enough.width) enough = candidate;
      }
      if (widest == null || w > widest.width) widest = candidate;
    }
    return enough ?? widest;
  }

  /// Progressive MP4 only (`video_versions`). Largest area first; on a tie
  /// (including entries with no size) the higher `bandwidth`, then the
  /// higher `type` (101/102/103 rank renditions; the mapping to exact quality
  /// is unverified, INSTAGRAM_EXTRACTION.md). Still tied: the first entry
  /// wins. Entries without a URL are skipped.
  _Candidate? _bestVideo(Node versions) {
    _Candidate? best;
    for (final v in versions.listOrEmpty) {
      final url = v['url'].value;
      if (url is! String || url.isEmpty) continue;
      final candidate = _Candidate(
        url,
        v['width'].intOrNull,
        v['height'].intOrNull,
        bandwidth: v['bandwidth'].intOrNull,
        type: v['type'].intOrNull,
      );
      if (best == null || _beatsVideo(candidate, best)) best = candidate;
    }
    return best;
  }

  /// Whether [a] is a better video rendition than [b]: area, then bandwidth,
  /// then type. An absent bandwidth or type ranks as 0.
  static bool _beatsVideo(_Candidate a, _Candidate b) {
    if (a.area != b.area) return a.area > b.area;
    final bandwidth = (a.bandwidth ?? 0).compareTo(b.bandwidth ?? 0);
    if (bandwidth != 0) return bandwidth > 0;
    return (a.type ?? 0) > (b.type ?? 0);
  }
}

enum _Kind { photo, video, carousel }

final class _Candidate {
  const _Candidate(
    this.url,
    int? width,
    int? height, {
    this.bandwidth,
    this.type,
  }) : _width = width,
       _height = height;

  final String url;
  final int? _width;
  final int? _height;

  /// Video only: the rendition bitrate, when Instagram sends it.
  final int? bandwidth;

  /// Video only: the rendition type (101/102/103), when Instagram sends it.
  final int? type;

  int get width => _width ?? 0;
  int get height => _height ?? 0;

  /// Nullable views for video fallbacks.
  int? get widthOrNull => _width;
  int? get heightOrNull => _height;

  int get area => width * height;
}

final class _Slide {
  const _Slide(this.media, {this.unsupported = false});

  final RemoteMedia? media;
  final bool unsupported;
}

/// [content] with the `highlightOrder` extra set to [order].
RemoteContent withHighlightOrder(RemoteContent content, int order) =>
    RemoteContent(
      remoteId: content.remoteId,
      kind: content.kind,
      postedAt: content.postedAt,
      slides: content.slides,
      shortcode: content.shortcode,
      postType: content.postType,
      expiresAt: content.expiresAt,
      caption: content.caption,
      locationName: content.locationName,
      taggedUsernames: content.taggedUsernames,
      closeFriends: content.closeFriends,
      extras: {...content.extras, HighlightExtras.order: order},
    );
