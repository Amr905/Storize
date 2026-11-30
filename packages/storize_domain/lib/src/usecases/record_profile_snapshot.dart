import 'package:meta/meta.dart';
import 'package:storize_domain/src/entities/profile_snapshot.dart';
import 'package:storize_domain/src/entities/target.dart';
import 'package:storize_domain/src/ports/clock.dart';
import 'package:storize_domain/src/ports/content_platform.dart';
import 'package:storize_domain/src/ports/diagnostic_log.dart';
import 'package:storize_domain/src/ports/profile_picture_store.dart';
import 'package:storize_domain/src/repos/profile_history_repo.dart';
import 'package:storize_model/storize_model.dart';

/// What [RecordProfileSnapshot] did.
enum ProfileRecordOutcome {
  /// The first version of the profile was saved.
  first,

  /// The profile changed and a new version was saved.
  changed,

  /// Nothing changed (the check time moved on).
  unchanged,

  /// The user came without the profile header (a post's author, for
  /// example), so nothing could be compared. Nothing was saved.
  noProfileData,

  /// The picture changed and could not be downloaded. Nothing was saved (the
  /// first version is saved without a picture); the next look tries again.
  pictureFailed,
}

/// Keeps a copy of a profile when it changes (FR-84).
///
/// Given a target and the [RemoteUser] of one profile read, it compares the
/// name, bio and link with the newest saved version, and the picture by its
/// identity (the URL path without the signed query, so a new signature of
/// the same picture is no change). When something changed, or when it is the
/// first read, it saves a new version and downloads the full-size picture by
/// a plain CDN GET into private storage ([ProfilePictureStore]), never the
/// gallery. A downloaded picture with the same content hash as the newest
/// version is not kept twice: the old file is reused.
///
/// It sends no Instagram request itself (the CDN GET is not an API call,
/// ADR-0009). It never throws for a failed download, and logs no name, bio,
/// link, URL or username.
final class RecordProfileSnapshot {
  /// Creates the use case. Without [_pictures] only the text is kept.
  RecordProfileSnapshot({
    required this._history,
    required this._platform,
    required this._clock,
    this._pictures,
    this._log,
  });

  /// How long a successful look holds the next one off.
  static const Duration interval = Duration(hours: 24);

  final ProfileHistoryRepo _history;
  final ContentPlatform _platform;
  final Clock _clock;
  final ProfilePictureStore? _pictures;
  final DiagnosticLog? _log;

  /// The identity of a picture URL: host-free path, no query. Null when
  /// [url] is null or has no path.
  @visibleForTesting
  static String? pictureKey(String? url) {
    if (url == null || url.isEmpty) return null;
    final path = Uri.tryParse(url)?.path;
    return path == null || path.isEmpty || path == '/' ? null : path;
  }

  /// Records [user] as the current profile of [target].
  Future<ProfileRecordOutcome> call(Target target, RemoteUser user) async {
    final bio = user.biography;
    if (bio == null || user.remoteUserId != target.remoteUserId) {
      return ProfileRecordOutcome.noProfileData;
    }
    final now = _clock.now();
    final latest = await _history.latest(target.id);
    final name = user.displayName;
    final link = user.externalUrl;
    final picUrl = user.hdProfilePicUrl ?? user.avatarUrl;
    final key = pictureKey(picUrl);

    final textChanged =
        latest == null ||
        latest.displayName != name ||
        latest.biography != bio ||
        latest.externalUrl != link;
    final pictureChanged =
        _pictures != null &&
        key != null &&
        (latest == null || latest.picKey != key);

    if (!textChanged && !pictureChanged) {
      await _history.setNextDue(target.id, now.add(interval));
      return ProfileRecordOutcome.unchanged;
    }

    var fileRef = latest?.picFileRef;
    var hash = latest?.picHash;
    var savedKey = latest?.picKey;
    var downloadFailed = false;
    var newFile = false;
    if (pictureChanged) {
      fileRef = null;
      hash = null;
      savedKey = null;
      final stored = await _download(target.username, picUrl!, now);
      if (stored == null) {
        downloadFailed = true;
      } else if (latest?.picHash == stored.hash) {
        // The same picture under a new URL: keep the old file.
        await _tryDelete(stored.fileRef);
        fileRef = latest?.picFileRef;
        hash = latest?.picHash;
        savedKey = key;
      } else {
        fileRef = stored.fileRef;
        hash = stored.hash;
        savedKey = key;
        newFile = true;
      }
    }

    if (downloadFailed && latest != null) {
      // Saving the text alone would pair it with the wrong picture: the
      // whole version waits for the next look.
      _log?.log(LogLevel.warn, 'profile', 'picture_failed');
      return ProfileRecordOutcome.pictureFailed;
    }
    if (!textChanged && !newFile) {
      // Only the URL changed; the picture is the one already kept.
      await _history.setPicKey(latest.id, savedKey);
      await _history.setNextDue(target.id, now.add(interval));
      return ProfileRecordOutcome.unchanged;
    }

    await _history.insert(
      ProfileSnapshot(
        id: ProfileSnapshot.unsavedId,
        targetId: target.id,
        takenAt: now,
        displayName: name,
        biography: bio,
        externalUrl: link,
        picFileRef: fileRef,
        picHash: hash,
        picKey: savedKey,
      ),
    );
    await _history.setNextDue(target.id, now.add(interval));
    final outcome = latest == null
        ? ProfileRecordOutcome.first
        : ProfileRecordOutcome.changed;
    _log?.log(
      LogLevel.info,
      'profile',
      'snapshot ${outcome.name} target=${target.id}'
          '${downloadFailed ? ' picture=failed' : ''}',
    );
    return outcome;
  }

  /// Downloads [url] into private storage. Null when there is no store or
  /// the download failed (logged by type only).
  Future<StoredProfilePicture?> _download(
    String username,
    String url,
    DateTime takenAt,
  ) async {
    final store = _pictures;
    if (store == null) return null;
    try {
      return await store.save(
        username: username,
        takenAt: takenAt,
        bytes: _platform.openMedia(url),
      );
    } on Object catch (e) {
      _log?.log(
        LogLevel.warn,
        'profile',
        'picture_download_failed type=${e.runtimeType}',
      );
      return null;
    }
  }

  Future<void> _tryDelete(String ref) async {
    try {
      await _pictures?.delete(ref);
    } on Object {
      // A stray private file is harmless.
    }
  }
}
