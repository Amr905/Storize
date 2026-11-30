import 'package:storize_domain/src/entities/content.dart';
import 'package:storize_domain/src/entities/content_filter.dart';
import 'package:storize_domain/src/entities/content_with_media.dart';
import 'package:storize_domain/src/entities/media_file.dart';
import 'package:storize_domain/src/exceptions.dart';
import 'package:storize_domain/src/repos/content_repo.dart';
import 'package:storize_domain/src/testing/change_feed.dart';
import 'package:storize_domain/src/testing/fake_target_repo.dart';
import 'package:storize_domain/src/usecases/story_cadence.dart';
import 'package:storize_model/storize_model.dart';

/// An in-memory [ContentRepo] with the UNIQUE `(targetId, kind, remoteId)`
/// rule, atomic inserts and cascading deletes.
final class FakeContentRepo implements ContentRepo, StoryActivityRepo {
  /// Creates the repo. When [targets] is given, deleting a target also deletes
  /// its content and media (the `ON DELETE CASCADE` of the real schema).
  FakeContentRepo({FakeTargetRepo? targets}) {
    targets?.onDelete(_deleteTarget);
  }

  final Map<int, Content> _contents = {};
  final Map<int, MediaFile> _media = {};
  final ChangeFeed _feed = ChangeFeed();
  int _nextContentId = 1;
  int _nextMediaId = 1;

  @override
  Future<Map<int, StoryActivity>> storyActivity(DateTime now) async {
    final utc = now.toUtc();
    final from7 = utc.subtract(const Duration(days: 7));
    final from30 = utc.subtract(const Duration(days: 30));
    final days = <int, Set<int>>{};
    final n7 = <int, int>{};
    final n30 = <int, int>{};
    for (final c in _contents.values) {
      if (c.kind != ContentKind.story || c.postedAt.isBefore(from30)) continue;
      n30[c.targetId] = (n30[c.targetId] ?? 0) + 1;
      if (c.postedAt.isBefore(from7)) continue;
      n7[c.targetId] = (n7[c.targetId] ?? 0) + 1;
      (days[c.targetId] ??= {}).add(
        c.postedAt.toUtc().millisecondsSinceEpoch ~/
            Duration.millisecondsPerDay,
      );
    }
    return {
      for (final id in n30.keys)
        id: StoryActivity(
          stories7d: n7[id] ?? 0,
          days7d: days[id]?.length ?? 0,
          stories30d: n30[id]!,
        ),
    };
  }

  void _deleteTarget(int targetId) {
    final ids = _contents.values
        .where((c) => c.targetId == targetId)
        .map((c) => c.id)
        .toList();
    if (_remove(ids)) _feed.notify();
  }

  bool _remove(Iterable<int> ids) {
    var changed = false;
    for (final id in ids.toList()) {
      if (_contents.remove(id) == null) continue;
      _media.removeWhere((_, m) => m.contentId == id);
      changed = true;
    }
    return changed;
  }

  List<MediaFile> _slides(int contentId) {
    final list = _media.values.where((m) => m.contentId == contentId).toList()
      ..sort((a, b) => a.slideIndex.compareTo(b.slideIndex));
    return list;
  }

  ContentWithMedia _join(Content c) => ContentWithMedia(c, _slides(c.id));

  /// Every media file, for fakes and tests that read the whole store.
  List<MediaFile> get allMedia => List.unmodifiable(_media.values);

  /// The content row with [id], or null.
  Content? contentRow(int id) => _contents[id];

  /// Notifies watchers after a sibling fake changed stored rows.
  void notifyChanged() => _feed.notify();

  /// Replaces a stored media file without validation (sibling fakes).
  void putMedia(MediaFile file) {
    if (_media.containsKey(file.id)) _media[file.id] = file;
  }

  int _newestFirst(Content a, Content b) {
    final byTime = b.postedAt.compareTo(a.postedAt);
    return byTime != 0 ? byTime : b.id.compareTo(a.id);
  }

  List<UnsavedStory> _unsaved() {
    const open = {
      MediaFileStatus.pending,
      MediaFileStatus.downloading,
      MediaFileStatus.failed,
    };
    return [
      for (final c in _contents.values)
        if (c.kind == ContentKind.story &&
            c.status != ContentStatus.removedBeforeDownload &&
            _slides(c.id).any((m) => open.contains(m.status)))
          UnsavedStory(
            contentId: c.id,
            targetId: c.targetId,
            postedAt: c.postedAt,
            expiresAt: c.expiresAt,
          ),
    ];
  }

  @override
  Future<List<UnsavedStory>> unsavedStories() async => _unsaved();

  @override
  Stream<List<UnsavedStory>> watchUnsavedStories() => _feed.watch(_unsaved);

  @override
  Stream<List<ContentWithMedia>> watchLibrary(ContentFilter filter) =>
      _feed.watch(() {
        final rows =
            _contents.values
                .where((c) => filter.matches(c, _slides(c.id)))
                .toList()
              ..sort(_newestFirst);
        return rows.map(_join).toList();
      });

  /// Matches caption and location name only. The fake has no account or
  /// highlight-title data; the drift query covers those.
  @override
  Stream<List<ContentWithMedia>> watchLibrarySearch(
    ContentFilter filter,
    String query,
  ) {
    final needle = query.toLowerCase();
    bool hit(String? s) => s != null && s.toLowerCase().contains(needle);
    return watchLibrary(filter).map(
      (rows) => [
        for (final r in rows)
          if (needle.isEmpty ||
              hit(r.content.caption) ||
              hit(r.content.locationName))
            r,
      ],
    );
  }

  @override
  Future<ContentWithMedia?> getById(int id) async {
    final c = _contents[id];
    return c == null ? null : _join(c);
  }

  @override
  Future<List<ContentWithMedia>> getByIds(Iterable<int> ids) async => [
    for (final id in ids)
      if (_contents[id] case final Content c) _join(c),
  ];

  @override
  Future<List<ContentWithMedia>> listByTarget(int targetId) async =>
      (_contents.values.where((c) => c.targetId == targetId).toList()
            ..sort(_newestFirst))
          .map(_join)
          .toList();

  @override
  Future<Set<String>> existingRemoteIds(
    int targetId,
    ContentKind kind,
    Iterable<String> remoteIds,
  ) async {
    final wanted = remoteIds.toSet();
    return {
      for (final c in _contents.values)
        if (c.targetId == targetId &&
            c.kind == kind &&
            wanted.contains(c.remoteId))
          c.remoteId,
    };
  }

  @override
  Future<ContentInsertResult> insertIfNew(
    Content content,
    List<MediaFile> media,
  ) async {
    final indexes = media.map((m) => m.slideIndex).toSet();
    if (indexes.length != media.length) {
      throw ArgumentError.value(media, 'media', 'slide indexes must be unique');
    }
    final existing = _contents.values
        .where(
          (c) =>
              c.targetId == content.targetId &&
              c.kind == content.kind &&
              c.remoteId == content.remoteId,
        )
        .firstOrNull;
    if (existing != null) {
      return ContentInsertResult(contentId: existing.id, isNew: false);
    }
    final stored = content.copyWith(id: _nextContentId++);
    _contents[stored.id] = stored;
    for (final m in media) {
      final file = m.copyWith(id: _nextMediaId++, contentId: stored.id);
      _media[file.id] = file;
    }
    _feed.notify();
    return ContentInsertResult(contentId: stored.id, isNew: true);
  }

  @override
  Future<List<PendingMedia>> pendingMedia({int? limit}) async {
    final items =
        [
          for (final m in _media.values)
            // A media file never outlives its content row (cascade), so the
            // lookup cannot be null.
            if (m.status == MediaFileStatus.pending)
              PendingMedia(m, _contents[m.contentId]!),
        ]..sort((a, b) {
          final kind = a.content.kind.index.compareTo(b.content.kind.index);
          if (kind != 0) return kind;
          final detected = a.content.detectedAt.compareTo(b.content.detectedAt);
          if (detected != 0) return detected;
          final content = a.content.id.compareTo(b.content.id);
          return content != 0
              ? content
              : a.file.slideIndex.compareTo(b.file.slideIndex);
        });
    return limit == null ? items : items.take(limit).toList();
  }

  @override
  Future<int> resetInterruptedDownloads() async {
    var count = 0;
    for (final m in _media.values.toList()) {
      if (m.status == MediaFileStatus.downloading) {
        _media[m.id] = m.copyWith(status: MediaFileStatus.pending);
        count++;
      }
    }
    if (count > 0) _feed.notify();
    return count;
  }

  @override
  Future<void> updateMediaFile(MediaFile file) async {
    if (!_media.containsKey(file.id)) {
      throw StateError('No media file with id ${file.id}');
    }
    _media[file.id] = file;
    _feed.notify();
  }

  @override
  Future<bool> updateMediaFileIfUri(
    MediaFile file, {
    required String? expectedContentUri,
  }) async {
    final current = _media[file.id];
    if (current == null || current.contentUri != expectedContentUri) {
      return false;
    }
    _media[file.id] = file;
    _feed.notify();
    return true;
  }

  @override
  Future<void> updateContent(Content content) async {
    if (!_contents.containsKey(content.id)) {
      throw StateError('No content with id ${content.id}');
    }
    final clash = _contents.values.any(
      (c) =>
          c.id != content.id &&
          c.targetId == content.targetId &&
          c.kind == content.kind &&
          c.remoteId == content.remoteId,
    );
    if (clash) {
      throw const DuplicateEntityException(
        'content',
        '(target_id, kind, remote_id)',
      );
    }
    _contents[content.id] = content;
    _feed.notify();
  }

  @override
  Future<void> markViewed(Iterable<int> contentIds) async {
    var changed = false;
    for (final id in contentIds) {
      final c = _contents[id];
      if (c != null && !c.viewed) {
        _contents[id] = c.copyWith(viewed: true);
        changed = true;
      }
    }
    if (changed) _feed.notify();
  }

  @override
  Future<void> deleteByIds(Iterable<int> ids) async {
    if (_remove(ids)) _feed.notify();
  }

  @override
  Future<void> deleteMediaFile(int mediaFileId) async {
    final file = _media.remove(mediaFileId);
    if (file == null) return;
    if (_slides(file.contentId).isEmpty) _contents.remove(file.contentId);
    _feed.notify();
  }

  @override
  Future<List<ContentWithMedia>> olderThan(DateTime cutoff) async =>
      (_contents.values.where((c) => c.postedAt.isBefore(cutoff)).toList()
            ..sort((a, b) => a.postedAt.compareTo(b.postedAt)))
          .map(_join)
          .toList();

  @override
  Future<SavedCounts> savedSince(DateTime since) async {
    final ids = <int, Set<int>>{
      for (final k in ContentKind.values) k.index: <int>{},
    };
    final accounts = <int>{};
    for (final m in _media.values) {
      final at = m.downloadedAt;
      if (m.status != MediaFileStatus.done || at == null) continue;
      if (at.isBefore(since)) continue;
      final c = _contents[m.contentId];
      if (c == null) continue;
      ids[c.kind.index]!.add(c.id);
      accounts.add(c.targetId);
    }
    return SavedCounts(
      stories: ids[ContentKind.story.index]!.length,
      posts: ids[ContentKind.post.index]!.length,
      highlights: ids[ContentKind.highlight.index]!.length,
      accounts: accounts.length,
    );
  }

  @override
  Future<Map<int, int>> storageBytesByTarget() async {
    final totals = <int, int>{};
    for (final m in _media.values) {
      final size = m.sizeBytes;
      if (m.status != MediaFileStatus.done || size == null) continue;
      final targetId = _contents[m.contentId]!.targetId;
      totals[targetId] = (totals[targetId] ?? 0) + size;
    }
    return totals;
  }
}
