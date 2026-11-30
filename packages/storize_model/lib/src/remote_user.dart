import 'package:meta/meta.dart';

/// A user as Instagram reports it, before it is stored as a target.
@immutable
final class RemoteUser {
  /// Creates a remote user.
  const RemoteUser({
    required this.remoteUserId,
    required this.username,
    required this.followedByViewer,
    required this.blockedByViewer,
    this.displayName,
    this.isPrivate = false,
    this.avatarUrl,
    this.biography,
    this.externalUrl,
    this.hdProfilePicUrl,
  });

  /// The stable numeric user ID (`pk`). This is the identity key (FR-13).
  final String remoteUserId;

  /// The current username. It can change (EC-5).
  final String username;

  /// The full name, when the account has one.
  final String? displayName;

  /// Whether the account is private.
  final bool isPrivate;

  /// Whether the logged-in account follows this user (IG-1
  /// `followed_by_viewer`). With [isPrivate], this decides visibility (BR-2).
  final bool followedByViewer;

  /// Whether the logged-in account is blocked by this user (IG-1
  /// `blocked_by_viewer`). A blocked target is not visible (EC-4).
  final bool blockedByViewer;

  /// The profile picture URL. It is a signed CDN URL, so it is left out of
  /// [toString].
  final String? avatarUrl;

  /// The bio (FR-84). Null when the reply did not carry the profile header
  /// (a user read from a post, for example); an empty string is a real empty
  /// bio. Personal text, so it is left out of [toString].
  final String? biography;

  /// The external link of the profile (FR-84), or null. Left out of
  /// [toString].
  final String? externalUrl;

  /// The full-size profile picture URL (FR-84). A signed CDN URL, left out
  /// of [toString].
  final String? hdProfilePicUrl;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RemoteUser &&
          other.remoteUserId == remoteUserId &&
          other.username == username &&
          other.displayName == displayName &&
          other.isPrivate == isPrivate &&
          other.followedByViewer == followedByViewer &&
          other.blockedByViewer == blockedByViewer &&
          other.avatarUrl == avatarUrl &&
          other.biography == biography &&
          other.externalUrl == externalUrl &&
          other.hdProfilePicUrl == hdProfilePicUrl);

  @override
  int get hashCode => Object.hash(
    remoteUserId,
    username,
    displayName,
    isPrivate,
    followedByViewer,
    blockedByViewer,
    avatarUrl,
    biography,
    externalUrl,
    hdProfilePicUrl,
  );

  @override
  String toString() =>
      'RemoteUser(remoteUserId: $remoteUserId, username: $username, '
      'isPrivate: $isPrivate, followedByViewer: $followedByViewer, '
      'blockedByViewer: $blockedByViewer)';
}
