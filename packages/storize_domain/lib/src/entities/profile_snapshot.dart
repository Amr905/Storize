import 'package:meta/meta.dart';

/// One saved version of a profile (FR-84): the name, bio, link and picture as
/// they were at [takenAt].
///
/// Personal text: [toString] shows only ids and the time.
@immutable
final class ProfileSnapshot {
  /// Creates a snapshot. Use [unsavedId] for [id] before it is stored.
  const ProfileSnapshot({
    required this.id,
    required this.targetId,
    required this.takenAt,
    this.displayName,
    this.biography,
    this.externalUrl,
    this.picFileRef,
    this.picHash,
    this.picKey,
  });

  /// The [id] of a snapshot that has not been stored yet.
  static const int unsavedId = 0;

  /// The database ID.
  final int id;

  /// The tracked account.
  final int targetId;

  /// When this version was first seen (UTC).
  final DateTime takenAt;

  /// The full name, or null when the account had none.
  final String? displayName;

  /// The bio (null: none).
  final String? biography;

  /// The external link (null: none).
  final String? externalUrl;

  /// Where the picture lives: a `file://` URI in Storize's private storage,
  /// or null when no picture was kept.
  final String? picFileRef;

  /// The sha256 (lower-case hex) of the picture file.
  final String? picHash;

  /// The picture's identity: its URL path without the signed query.
  final String? picKey;

  /// A copy with the given fields replaced.
  ProfileSnapshot copyWith({int? id, String? picKey}) => ProfileSnapshot(
    id: id ?? this.id,
    targetId: targetId,
    takenAt: takenAt,
    displayName: displayName,
    biography: biography,
    externalUrl: externalUrl,
    picFileRef: picFileRef,
    picHash: picHash,
    picKey: picKey ?? this.picKey,
  );

  @override
  bool operator ==(Object other) =>
      other is ProfileSnapshot &&
      other.id == id &&
      other.targetId == targetId &&
      other.takenAt == takenAt &&
      other.displayName == displayName &&
      other.biography == biography &&
      other.externalUrl == externalUrl &&
      other.picFileRef == picFileRef &&
      other.picHash == picHash &&
      other.picKey == picKey;

  @override
  int get hashCode => Object.hash(
    id,
    targetId,
    takenAt,
    displayName,
    biography,
    externalUrl,
    picFileRef,
    picHash,
    picKey,
  );

  @override
  String toString() =>
      'ProfileSnapshot(id: $id, targetId: $targetId, takenAt: $takenAt)';
}

/// Which parts of a [ProfileSnapshot] differ from the version before it.
@immutable
final class ProfileChange {
  /// Creates a change.
  const ProfileChange({
    this.name = false,
    this.bio = false,
    this.link = false,
    this.picture = false,
  });

  /// The change from [previous] to [current]. The picture counts as changed
  /// when its content hash differs (or, without hashes, its identity).
  factory ProfileChange.between(
    ProfileSnapshot current,
    ProfileSnapshot previous,
  ) => ProfileChange(
    name: current.displayName != previous.displayName,
    bio: current.biography != previous.biography,
    link: current.externalUrl != previous.externalUrl,
    picture: current.picHash != null && previous.picHash != null
        ? current.picHash != previous.picHash
        : current.picFileRef != previous.picFileRef ||
              current.picKey != previous.picKey,
  );

  /// The name changed.
  final bool name;

  /// The bio changed.
  final bool bio;

  /// The link changed.
  final bool link;

  /// The picture changed.
  final bool picture;

  /// Whether anything changed.
  bool get any => name || bio || link || picture;
}
