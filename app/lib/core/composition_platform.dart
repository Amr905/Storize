import 'dart:async';

import 'package:storize_domain/storize_domain.dart';
import 'package:storize_instagram/governor/governor.dart';
import 'package:storize_instagram/instagram_platform.dart';
import 'package:storize_model/storize_model.dart';

/// Builds the Instagram adapter for one login account.
typedef PlatformFactory = Future<InstagramPlatform> Function(int accountId);

/// The content platform of the logins (FR-88).
///
/// `InstagramPlatform.assemble` is bound to one account ID (the session, the
/// lease and the request budget are per account). This wrapper keeps one
/// adapter per account ID and picks the adapter of each call:
///
/// 1. the login bound with `LoginScope.run` (RunCheck binds one per batch,
///    the background router one per task), else
/// 2. the first usable login, which is the primary one when it is usable.
///
/// When a call uses another login than the one before, the in-page session of
/// the previous login is closed first: it holds the one app-wide WebView
/// (lease) and its cookies, which must never reach the next login's session.
///
/// With no usable login the primary (or account `0`) is used: it has no
/// working session, so every call fails with `SessionInvalid` (BR-7) and sends
/// nothing.
final class ActiveAccountPlatform
    implements ContentPlatform, ContentSignals, LinkedContentSource {
  /// Creates the wrapper.
  ActiveAccountPlatform({
    required this._accounts,
    required this._factory,
    this._fixedAccountId,
    this._interactiveMaxWait,
    this._priority,
  });

  /// The adapter of one fixed account id, whatever the active account is.
  /// The login flow uses it for the staging id `0` (S-02 verifies a session
  /// before it belongs to any account).
  ActiveAccountPlatform.fixed({
    required AccountRepo accounts,
    required PlatformFactory factory,
    required int accountId,
    Duration? interactiveMaxWait,
    RequestPriority? priority,
  }) : this(
         priority: priority,
         accounts: accounts,
         factory: factory,
         fixedAccountId: accountId,
         interactiveMaxWait: interactiveMaxWait,
       );

  final AccountRepo _accounts;
  final int? _fixedAccountId;
  final PlatformFactory _factory;

  /// When set, the interactive ops (`resolveUser`, `refreshUser`,
  /// `verifySession`) refuse to wait longer than this for the request budget
  /// and return `RateLimited` instead (TECH_SPEC 17.3). Null for background.
  final Duration? _interactiveMaxWait;

  /// The governor priority of every call (T-050): `background` in a
  /// background isolate, so scheduled work leaves tokens for adding a target.
  final RequestPriority? _priority;

  Future<T> _interactive<T>(Future<T> Function() op) {
    final maxWait = _interactiveMaxWait;
    final timed = maxWait == null
        ? op
        : () => RequestGovernor.withMaxWait(maxWait, op);
    return _prio(timed);
  }

  Future<T> _prio<T>(Future<T> Function() op) {
    final priority = _priority;
    return priority == null ? op() : RequestGovernor.withPriority(priority, op);
  }

  /// Closes the in-page sessions of every adapter (end of a run). Never
  /// throws.
  Future<void> closeInPage() async {
    for (final future in _cache.values.toList()) {
      try {
        await (await future).closeInPage();
      } on Object {
        // Clean-up only.
      }
    }
  }

  final Map<int, Future<InstagramPlatform>> _cache = {};
  InstagramPlatform? _last;

  int? _lastId;

  Future<int> _loginId() async {
    final fixed = _fixedAccountId;
    if (fixed != null) return fixed;
    final bound = LoginScope.current;
    if (bound != null) return bound;
    final usable = await _accounts.listUsable();
    if (usable.isNotEmpty) return usable.first.id;
    return (await _accounts.getPrimary())?.id ?? 0;
  }

  Future<InstagramPlatform> _current() async {
    final id = await _loginId();
    final previous = _lastId;
    if (previous != null && previous != id) {
      // One WebView at a time, and no cookie of login A in a session of B.
      final old = _cache[previous];
      if (old != null) {
        try {
          await (await old).closeInPage();
        } on Object {
          // Clean-up only.
        }
      }
    }
    _lastId = id;
    final platform = await _cache.putIfAbsent(id, () => _factory(id));
    return _last = platform;
  }

  @override
  PlatformId get id => PlatformId.instagram;

  /// The signals of the adapter used by the last call. RunCheck reads them
  /// right after a call, so this is that call's adapter.
  @override
  ContentSignalsSnapshot takeSignals() =>
      _last?.takeSignals() ?? const ContentSignalsSnapshot();

  @override
  Future<Result<RemoteUser>> resolveUser(String username) async =>
      _interactive(() async => (await _current()).resolveUser(username));

  @override
  Future<Result<RemoteUser>> refreshUser(
    String remoteUserId,
    String lastUsername,
  ) async => _interactive(
    () async => (await _current()).refreshUser(remoteUserId, lastUsername),
  );

  @override
  Future<Result<Map<String, List<RemoteContent>>>> fetchStories(
    List<String> userIds, {
    required ExtractionPolicy policy,
  }) async => _prio(
    () async => (await _current()).fetchStories(userIds, policy: policy),
  );

  @override
  Future<Result<List<RemoteContent>>> fetchNewPosts(
    String userId,
    DateTime watermark, {
    required ExtractionPolicy policy,
  }) async => _prio(
    () async => (await _current()).fetchNewPosts(
      userId,
      watermark,
      policy: policy,
    ),
  );

  @override
  Future<Result<PostPage>> fetchPostPage(
    String userId, {
    required ExtractionPolicy policy,
    String? cursor,
  }) async => _prio(
    () async => (await _current()).fetchPostPage(
      userId,
      cursor: cursor,
      policy: policy,
    ),
  );

  @override
  Future<Result<List<RemoteHighlight>>> fetchHighlights(
    String userId, {
    required ExtractionPolicy policy,
  }) async => _prio(
    () async => (await _current()).fetchHighlights(userId, policy: policy),
  );

  @override
  Future<Result<Map<String, List<RemoteContent>>>> fetchHighlightItems(
    List<String> highlightIds, {
    required ExtractionPolicy policy,
  }) async => _prio(
    () async =>
        (await _current()).fetchHighlightItems(highlightIds, policy: policy),
  );

  @override
  Future<Result<DateTime?>> latestPostTime(String userId) async =>
      _prio(() async => (await _current()).latestPostTime(userId));

  @override
  Future<Result<LinkedItems>> fetchPostByShortcode(
    String shortcode, {
    required ExtractionPolicy policy,
  }) async => _interactive(
    () async => (await _current()).fetchPostByShortcode(
      shortcode,
      policy: policy,
    ),
  );

  @override
  Future<Result<LinkedItems>> fetchHighlightWithOwner(
    String highlightId, {
    required ExtractionPolicy policy,
  }) async => _interactive(
    () async => (await _current()).fetchHighlightWithOwner(
      highlightId,
      policy: policy,
    ),
  );

  @override
  Future<Result<RemoteUser>> verifySession() async =>
      _interactive(() async => (await _current()).verifySession());

  @override
  Stream<List<int>> openMedia(String url, {int fromByte = 0}) async* {
    yield* (await _current()).openMedia(url, fromByte: fromByte);
  }
}
