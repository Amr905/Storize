import 'package:storize_app/router/deep_link.dart';
import 'package:storize_model/storize_model.dart';

/// Route names and typed location builders.
///
/// Navigation choices:
/// - S-05 (filters sheet) and S-10 (remove dialog) are shown imperatively
///   with `showModalBottomSheet` / `showDialog` by their screens; they have
///   no route, so system back dismisses them and they never survive a
///   process restart.
/// - S-09 (target detail) lives inside the Targets branch so the tab keeps
///   its own back stack (the bottom bar stays visible).
/// - Every other full-screen page is a top-level route above the tab shell.
abstract final class Routes {
  // Names.
  static const String welcome = 'welcome';
  static const String login = 'login';
  static const String setup = 'setup';
  static const String library = 'library';
  static const String storyViewer = 'story';
  static const String storyPlayer = 'play';
  static const String postViewer = 'post';
  static const String targets = 'targets';
  static const String addTarget = 'addTarget';
  static const String targetDetail = 'targetDetail';
  static const String activity = 'activity';
  static const String health = 'health';
  static const String settings = 'settings';
  static const String account = 'account';
  static const String logins = 'logins';
  static const String lock = 'lock';
  static const String saveFromLink = 'saveFromLink';

  // Paths.
  static const String welcomePath = '/welcome';
  static const String loginPath = '/login';
  static const String setupPath = '/setup';
  static const String libraryPath = '/library';
  static const String storyPlayerPath = '/play';
  static const String targetsPath = '/targets';
  static const String addTargetPath = '/targets/add';
  static const String activityPath = '/activity';
  static const String healthPath = '/activity/health';
  static const String settingsPath = '/settings';
  static const String accountPath = '/account';
  static const String loginsPath = '/settings/logins';
  static const String lockPath = '/lock';
  static const String saveFromLinkPath = '/link';

  /// S-04 with optional filters.
  static String libraryLocation({ContentKind? kind, int? targetId}) =>
      LibraryLink(kind: kind, targetId: targetId).location;

  /// S-06.
  static String storyLocation(int contentId) => StoryLink(contentId).location;

  /// The story player (FR-87): the saved stories of [targetIds] (all accounts
  /// when empty) posted from [from] (inclusive) to [to] (exclusive), both UTC.
  static String storyPlayLocation({
    Set<int> targetIds = const {},
    DateTime? from,
    DateTime? to,
  }) {
    final query = <String, String>{
      if (targetIds.isNotEmpty)
        'targets': (targetIds.toList()..sort()).join(','),
      if (from != null) 'from': '${from.toUtc().millisecondsSinceEpoch}',
      if (to != null) 'to': '${to.toUtc().millisecondsSinceEpoch}',
    };
    return Uri(
      path: storyPlayerPath,
      queryParameters: query.isEmpty ? null : query,
    ).toString();
  }

  /// S-15.
  static String postLocation(int contentId) => PostLink(contentId).location;

  /// S-09.
  static String targetDetailLocation(int targetId) =>
      TargetLink(targetId).location;

  /// Save from link (FR-80). With [text] (a shared or copied link) the
  /// screen looks it up at once.
  static String saveFromLinkLocation({String? text}) => text == null
      ? saveFromLinkPath
      : Uri(path: saveFromLinkPath, queryParameters: {'text': text}).toString();

  /// S-12, optionally scrolled to [section].
  static String settingsLocation({SettingsSection? section}) =>
      SettingsLink(section: section).location;
}
