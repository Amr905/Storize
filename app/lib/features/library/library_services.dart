import 'package:flutter/foundation.dart';
import 'package:storize_model/storize_model.dart';
import 'package:storize_platform_android/storize_platform_android.dart';

/// One saved file handed to the system share sheet.
@immutable
class ShareFile {
  /// Creates a file reference.
  const ShareFile({required this.contentUri, required this.mediaType});

  /// The saved file's reference: a MediaStore URI for a gallery file, or a
  /// `file://` path for a private file (FR-79).
  final String contentUri;

  /// Whether the file is in Storize's private storage. Another app cannot read
  /// it by path: the share seam must hand it over through the app's
  /// `FileProvider` ([privateShareAuthoritySuffix]) with a temporary read
  /// grant.
  bool get isPrivate => contentUri.startsWith('file://');

  /// The local path of a private file, or null for a gallery file.
  String? get privatePath =>
      isPrivate ? Uri.parse(contentUri).toFilePath() : null;

  /// The `FileProvider` authority is the application id plus this suffix
  /// (declared in `AndroidManifest.xml`, paths in `res/xml/file_paths.xml`).
  static const String privateShareAuthoritySuffix = '.storize.files';

  /// Photo or video (decides the MIME type).
  final MediaType mediaType;
}

/// Shares saved files with other apps. A seam for the platform share sheet
/// (T-027, T-028, T-029). The default does nothing.
// ignore: one_member_abstracts, a port that tests and main() replace.
abstract interface class ShareService {
  /// Opens the share sheet for [files].
  Future<void> share(List<ShareFile> files);
}

/// The default [ShareService]: does nothing until a share package is wired.
final class NoOpShareService implements ShareService {
  /// Creates the service.
  const NoOpShareService();

  @override
  Future<void> share(List<ShareFile> files) async {}
}

/// The production [ShareService]: an Android chooser through the native plugin
/// (`ACTION_SEND` / `ACTION_SEND_MULTIPLE`, FR-79). Gallery URIs go as they
/// are; private `file://` paths go through the app's FileProvider.
final class PlatformShareService implements ShareService {
  /// Creates the service over the native plugin.
  const PlatformShareService(this._plugin);

  final StorizePlatformAndroid _plugin;

  @override
  Future<void> share(List<ShareFile> files) {
    if (files.isEmpty) return Future<void>.value();
    return _plugin.shareFiles(
      uris: [for (final f in files) f.contentUri],
      mimes: [
        for (final f in files)
          if (f.mediaType == MediaType.video) 'video/*' else 'image/*',
      ],
    );
  }
}

/// Why a "check now" run did not finish cleanly.
enum CheckNowIssue {
  /// Another check (background or foreground) holds the run lease.
  busy,

  /// Instagram limited the requests; see [CheckNowResult.retryMinutes].
  rateLimited,

  /// The Instagram session needs a new login.
  sessionInvalid,

  /// No connection; the check was queued in the background.
  offline,
}

/// The result of a "check now" run.
@immutable
class CheckNowResult {
  /// Creates a result. [failed] is true when the check could not run.
  const CheckNowResult({
    this.newItems = 0,
    this.failed = false,
    this.issue,
    this.retryMinutes,
    this.failedAccounts = 0,
    this.queuedInBackground = false,
  });

  /// How many new items the check saved.
  final int newItems;

  /// The check could not run (no session, offline, rate limited).
  final bool failed;

  /// The reason for a friendly message, when there is one.
  final CheckNowIssue? issue;

  /// With [CheckNowIssue.rateLimited]: about how long to wait, in minutes.
  final int? retryMinutes;

  /// How many accounts could not be checked while the others were.
  final int failedAccounts;

  /// The check was handed to the background task (old behaviour).
  final bool queuedInBackground;

  @override
  bool operator ==(Object other) =>
      other is CheckNowResult &&
      other.newItems == newItems &&
      other.failed == failed &&
      other.issue == issue &&
      other.retryMinutes == retryMinutes &&
      other.failedAccounts == failedAccounts &&
      other.queuedInBackground == queuedInBackground;

  @override
  int get hashCode => Object.hash(
    newItems,
    failed,
    issue,
    retryMinutes,
    failedAccounts,
    queuedInBackground,
  );
}

/// Runs a check of all targets now (FR-21). T-017/T-021 wire the real
/// `RunCheck`; the default is a stub.
// ignore: one_member_abstracts, a port that tests and main() replace.
abstract interface class CheckNowAction {
  /// Runs the check and completes with its outcome. Never throws for expected
  /// failures; report them with [CheckNowResult.failed].
  ///
  /// With [targetId], only that target is checked (S-09); otherwise all active
  /// targets.
  Future<CheckNowResult> call({int? targetId});
}

/// The default [CheckNowAction]: completes at once with nothing new.
final class StubCheckNowAction implements CheckNowAction {
  /// Creates the stub.
  const StubCheckNowAction();

  @override
  Future<CheckNowResult> call({int? targetId}) async => const CheckNowResult();
}
